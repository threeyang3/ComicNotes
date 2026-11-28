import 'dart:async';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'remote_fixture.dart';

void main() {
  testWidgets('in-app open reads an original only for the session', (
    tester,
  ) async {
    final fixture = await _mount(tester);
    await tester.tap(find.byTooltip('导入漫画'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开本地漫画…'));
    await _tapWhenReady(tester, '仅打开阅读');
    await _waitFor(tester, () => _reader(tester) != null);
    expect(fixture.released, isEmpty);
    expect(fixture.copies, isEmpty);
    expect(fixture.catalog.browseEntries, isEmpty);
    expect(fixture.preferences.lastReadDocumentId, 'previous');

    // A second Finder request can be cancelled without closing the reader or
    // releasing its selection.
    await fixture.send(fixture.renamed, 'cancelled');
    final cancel = find.descendant(
      of: find.byKey(const ValueKey('local-open-mode')),
      matching: find.text('取消'),
    );
    await _waitFor(tester, () => cancel.evaluate().isNotEmpty);
    await tester.tap(cancel);
    await _waitFor(tester, () => fixture.released.contains('cancelled'));
    expect(fixture.released, ['cancelled']);
    expect(_reader(tester), isNotNull);

    await tester.pageBack();
    await _waitFor(tester, () => fixture.released.contains('picker'));
    expect(fixture.catalog.browseEntries, isEmpty);
    expect(fixture.preferences.lastReadDocumentId, 'previous');
    expect(fixture.managed.existsSync(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Android read-only selection removes its staged copy on exit',
    (tester) async {
      final fixture = await _mount(tester, androidSelection: true);
      await tester.tap(find.byTooltip('导入漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开本地漫画…'));
      await _tapWhenReady(tester, '仅打开阅读');
      await _waitFor(tester, () => _reader(tester) != null);
      expect(fixture.copies, [_androidAlias]);
      expect(
        fixture.cache.listSync(recursive: true).whereType<File>(),
        hasLength(1),
      );
      expect(fixture.released, isEmpty);
      expect(fixture.catalog.browseEntries, isEmpty);
      expect(fixture.preferences.lastReadDocumentId, 'previous');

      await tester.pageBack();
      await _waitFor(tester, () => fixture.released.contains('picker'));
      expect(fixture.cache.listSync(), isEmpty);
      expect(fixture.managed.existsSync(), isFalse);
      expect(fixture.catalog.browseEntries, isEmpty);
      expect(fixture.preferences.lastReadDocumentId, 'previous');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('import and read reuses a byte-identical renamed file', (
    tester,
  ) async {
    final fixture = await _mount(tester);
    await fixture.send(fixture.original, 'first');
    await _tapWhenReady(tester, '加入书库并阅读');
    await _waitFor(tester, () => _reader(tester) != null);
    final entry = fixture.catalog.browseEntries.single;
    expect(_reader(tester)!.document.id, entry.document.id);
    await _waitFor(
      tester,
      () => fixture.preferences.lastReadDocumentId == entry.document.id.value,
    );

    await fixture.send(fixture.renamed, 'duplicate');
    await _tapWhenReady(tester, '加入书库并阅读');
    await _tapWhenReady(tester, '阅读书库文件');
    await _waitFor(tester, () => fixture.released.contains('duplicate'));
    expect(fixture.catalog.browseEntries, hasLength(1));
    expect(_reader(tester)!.document.id, entry.document.id);
    expect(
      fixture.managed.listSync(recursive: true).whereType<File>(),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'suspected duplicate can be added as an edition of the same work',
    (tester) async {
      final fixture = await _mount(tester);
      await fixture.send(fixture.original, 'first');
      await _tapWhenReady(tester, '加入书库并阅读');
      await _waitFor(tester, () => _reader(tester) != null);
      final existing = fixture.catalog.browseEntries.single;

      await fixture.send(fixture.variant, 'variant');
      await _tapWhenReady(tester, '加入书库并阅读');
      await _tapWhenReady(tester, '加入此系列');
      await _waitFor(tester, () => fixture.released.contains('variant'));
      final entry = fixture.catalog.browseEntries.singleWhere(
        (entry) => entry.document.id != existing.document.id,
      );
      expect(entry.series.id, existing.series.id);
      expect(entry.series.title, '風之谷');
      expect(_reader(tester)!.document.id, entry.document.id);
      expect(tester.takeException(), isNull);
    },
  );
}

const _channel = MethodChannel('comicnotes/file-access');
const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');
const _androidAlias = '/__manjian_android_saf__/provider/風之谷 第1卷.cbz';

Future<_Fixture> _mount(
  WidgetTester tester, {
  bool androidSelection = false,
}) async {
  tester.view.physicalSize = const Size(1200, 920);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final root = Directory.systemTemp.createTempSync('manjian-local-open-test-');
  addTearDown(() => root.deleteSync(recursive: true));
  final fixture = _Fixture(tester, root);
  addTearDown(fixture.preferences.dispose);
  await tester.runAsync(() async {
    final bytes = remoteArchive(
      count: 3,
      comicInfo:
          '<ComicInfo><Series>風之谷</Series><Number>1</Number></ComicInfo>',
    );
    await fixture.original.writeAsBytes(bytes);
    await fixture.renamed.writeAsBytes(bytes);
    await fixture.variant.writeAsBytes(
      remoteArchive(
        count: 3,
        comicInfo:
            '<ComicInfo><Series>風の谷</Series><Number>1</Number></ComicInfo>',
      ),
    );
  });
  final messenger = tester.binding.defaultBinaryMessenger;
  if (androidSelection) {
    fixture.cache.createSync();
    messenger.setMockMethodCallHandler(_pathProvider, (call) async {
      expect(call.method, 'getTemporaryDirectory');
      return fixture.cache.path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_pathProvider, null));
  }
  messenger.setMockMethodCallHandler(_channel, (call) async {
    switch (call.method) {
      case 'ready':
        return [];
      case 'pickComicToRead':
        return androidSelection
            ? {
                'paths': [_androidAlias],
                'lease': 'picker',
              }
            : fixture.selection(fixture.original, 'picker');
      case 'release':
        fixture.released.add(call.arguments as String);
      case 'copyFile':
        final source = call.arguments['source'] as String;
        fixture.copies.add(source);
        final original = source == _androidAlias
            ? fixture.original
            : File(source);
        await original.copy(call.arguments['target'] as String);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  addTearDown(() async {
    final documents = tester
        .widgetList<ComicReaderScreen>(
          find.byType(ComicReaderScreen, skipOffstage: false),
        )
        .map((reader) => reader.document)
        .toSet();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    var closed = false;
    final cleanup = Future.wait(fixture.opened).then((opened) async {
      documents.addAll(opened);
      for (final document in documents) {
        await document.close();
      }
    });
    unawaited(
      cleanup.then<void>(
        (_) => closed = true,
        onError: (_) {
          closed = true;
        },
      ),
    );
    await _waitFor(tester, () => closed);
    await cleanup;
  });
  await tester.pumpWidget(
    ComicNotesApp(
      catalog: fixture.catalog,
      documentsDirectory: fixture.managed.path,
      openDocument: fixture.open,
      readerPreferences: fixture.preferences,
      androidTablet: androidSelection,
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

class _Fixture {
  _Fixture(this.tester, Directory root)
    : original = File(p.join(root.path, '風之谷 第1卷.cbz')),
      renamed = File(p.join(root.path, '另一份漫画.cbz')),
      variant = File(p.join(root.path, '風の谷 1.cbz')),
      cache = Directory(p.join(root.path, 'cache')),
      managed = Directory(p.join(root.path, 'managed'));

  final WidgetTester tester;
  final File original, renamed, variant;
  final Directory cache, managed;
  final catalog = MemoryLibraryCatalog();
  final preferences = ReaderPreferencesStore()
    ..rememberLastRead('previous')
    ..setDefaults(const ReaderPreferences(doublePage: false));
  final released = <String>[];
  final copies = <String>[];
  final opened = <Future<CbzDocument>>[];

  Future<CbzDocument> open(DocumentId id) {
    final entry = catalog.browseDocument(id)!;
    final document = CbzDocument.open(
      entry.replica!.location,
      id: id,
      pageMap: entry.documentPages,
      expectedFingerprint: entry.document.fingerprint,
    );
    opened.add(document);
    return document;
  }

  Map<String, Object> selection(File file, String lease) => {
    'paths': [file.path],
    'lease': lease,
  };

  Future<void> send(File file, String lease) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(
          MethodCall('open', selection(file, lease)),
        ),
        (_) {},
      );
}

ComicReaderScreen? _reader(WidgetTester tester) {
  final readers = find.byType(ComicReaderScreen);
  return readers.evaluate().length == 1 ? tester.widget(readers) : null;
}

Future<void> _tapWhenReady(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await _waitFor(tester, () => finder.evaluate().isNotEmpty);
  await tester.tap(finder);
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 150; attempt++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 350));
      return;
    }
  }
  fail('Expected local open state did not appear');
}
