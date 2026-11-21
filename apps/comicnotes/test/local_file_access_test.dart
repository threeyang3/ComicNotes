import 'dart:async';
import 'dart:io';

import 'package:comicnotes/platform/local_file_access.dart';
import 'package:comicnotes/features/settings/file_associations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/file-access');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'cold and warm file requests are serialized and release their own leases',
    () async {
      final events = <String>[];
      final first = Completer<void>();
      final finished = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') {
          return [
            {
              'paths': ['/books/one.cbz'],
              'lease': 'cold',
            },
          ];
        }
        if (call.method == 'release') {
          events.add('release:${call.arguments}');
          if (call.arguments == 'warm') finished.complete();
        }
        return null;
      });
      final access = LocalFileAccess();
      addTearDown(access.dispose);
      final started = access.start((selection) async {
        events.add('open:${selection.lease}');
        if (selection.lease == 'cold') await first.future;
        events.add('done:${selection.lease}');
        return null;
      });
      await started;
      // Registration must finish while the cold file's reader is still open,
      // allowing the application to register its other native link handlers.
      expect(events, ['open:cold']);
      final handled = Completer<void>();
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('open', {
            'paths': ['/books/two.cbz'],
            'lease': 'warm',
          }),
        ),
        (_) => handled.complete(),
      );
      await handled.future;
      expect(events, ['open:cold']);
      first.complete();
      await finished.future;
      expect(events, [
        'open:cold',
        'done:cold',
        'release:cold',
        'open:warm',
        'done:warm',
        'release:warm',
      ]);
    },
  );

  test(
    'directory selection retains its lease through coordinated listing and copy',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'pickFolder':
            return {
              'paths': ['/provider/Manga'],
              'lease': 'folder',
            };
          case 'listDirectory':
            return [
              {'path': '/provider/Manga/Series', 'directory': true},
              {'path': '/provider/Manga/Book.cbz', 'directory': false},
            ];
          case 'copyFile':
            expect(call.arguments, {
              'source': '/provider/Manga/Book.cbz',
              'target': '/managed/book.cbz',
            });
            return null;
          case 'release':
            expect(call.arguments, 'folder');
            return null;
        }
        return null;
      });
      final access = LocalFileAccess();
      final selected = (await access.pick(folder: true))!;
      final items = await access.listDirectory(selected.paths.single);
      expect(items.first, isA<Directory>());
      expect(items.last, isA<File>());
      await access.copyFile(items.last.path, '/managed/book.cbz');
      expect(calls, ['pickFolder', 'listDirectory', 'copyFile']);
      await access.release(selected);
      expect(calls.last, 'release');
    },
  );

  testWidgets('default handler changes only the format explicitly selected', (
    tester,
  ) async {
    final requested = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setDefault') requested.add(call.arguments as String);
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showFileAssociations(context),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设为默认').first);
    await tester.pumpAndSettle();
    expect(requested, ['cbz']);
    expect(find.text('已将 .cbz 文件的默认打开方式设为漫笺。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'Android selection aliases read bounded JSON through the native lease',
    () async {
      const alias = '/__manjian_android_saf__/opaque/folder/漫画.cbz';
      expect(LocalFileAccess.isAndroidSelection(alias), isTrue);
      expect(LocalFileAccess.displayLocation(alias), 'folder/漫画.cbz');
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        expect((call.arguments as Map)['path'], alias);
        if (call.method == 'readFile') expect(call.arguments['limit'], 8);
        return Uint8List.fromList([0x7b, 0x7d]);
      });
      final access = LocalFileAccess();
      expect(await access.readSmallFile(alias, 8), [0x7b, 0x7d]);
      expect(await access.readMangaTagSidecar(alias), '{}');
      expect(calls, ['readFile', 'readMangaTagSidecar']);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await access.readMangaTagSidecar(alias), isNull);
      await expectLater(
        access.readSmallFile(alias, 8),
        throwsA(isA<MissingPluginException>()),
      );
    },
  );
}
