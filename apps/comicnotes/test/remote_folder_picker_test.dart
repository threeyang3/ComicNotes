import 'dart:io';

import 'package:comicnotes/features/settings/remote_folder_picker.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';

void main() {
  testWidgets('settings picks a folder without changing the media browser', (
    tester,
  ) async {
    final media = RemoteFixture(remoteArchive(count: 1));
    final sync = RemoteFixture(media.bytes, id: const SourceId('sync'));
    final registry = SourceRegistry([media, sync]);
    final catalog = MemoryLibraryCatalog();
    final root = SourceLocator('opaque-root');
    sync.directories[root] = [childDirectory, candidate];
    final sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      describeSources: () => [
        BrowseSourceInfo(media.id, '漫画账号', root, ''),
        BrowseSourceInfo(sync.id, '同步账号', root, ''),
      ],
    );
    addTearDown(sources.dispose);
    await sources.select(sources.sources.first);
    await sources.enter(childDirectory);
    final mediaPath = sources.path;

    RemoteFolder? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await chooseRemoteFolder(
                  context,
                  sources: sources,
                  title: '选择同步目录',
                  provider: '坚果云',
                  accepts: (id) => id == sync.id,
                );
              },
              child: const Text('打开选择器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开选择器'));
    await tester.pumpAndSettle();
    expect(find.text('漫画账号'), findsNothing);
    await tester.tap(find.text('同步账号'));
    await tester.pumpAndSettle();
    expect(find.text(candidate.name), findsNothing);
    await tester.tap(find.text(childDirectory.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回账号列表'));
    await tester.pumpAndSettle();
    expect(find.text('选择坚果云账号'), findsOneWidget);
    await tester.tap(find.text('同步账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(childDirectory.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用此文件夹'));
    await tester.pumpAndSettle();

    expect(selected?.binding.source, same(sync));
    expect(selected?.folder.locator, childDirectory.locator);
    expect(sources.selected, media.id);
    expect(sources.path, same(mediaPath));
    expect(media.opens + sync.opens, 0);
  });

  testWidgets('creates a folder and keeps confirmation in the picker', (
    tester,
  ) async {
    final requests = <String>[];
    final source = (await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final response = request.response;
        final path = request.uri.path;
        if (request.method == 'PROPFIND') {
          response
            ..statusCode = 207
            ..headers.contentType = ContentType(
              'application',
              'xml',
              charset: 'utf-8',
            )
            ..write(
              '''<multistatus xmlns="DAV:"><response><href>${Uri(path: Uri.decodeComponent(path))}</href>
<propstat><prop><resourcetype><collection/></resourcetype></prop>
<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>''',
            );
        } else if (request.method == 'MKCOL') {
          requests.add(Uri.decodeComponent(path));
          response.statusCode = path.endsWith('/existing/')
              ? HttpStatus.methodNotAllowed
              : HttpStatus.created;
        } else {
          response.statusCode = HttpStatus.methodNotAllowed;
        }
        await response.close();
      });
      return HttpOverrides.runWithHttpOverrides(
        () => WebDavStorageSource(
          id: const SourceId('sync-fixture'),
          displayName: '同步测试账号',
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/dav/'),
          username: 'fixture',
          password: 'fixture',
          allowInsecureLoopback: true,
        ),
        _FixtureHttpOverrides(),
      );
    }))!;
    addTearDown(source.dispose);
    final catalog = MemoryLibraryCatalog();
    final sources = SourcesController(
      registry: SourceRegistry([source]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      describeSources: () => [
        BrowseSourceInfo(
          source.id,
          source.displayName,
          WebDavStorageSource.root,
          '',
        ),
      ],
    );
    addTearDown(sources.dispose);
    RemoteFolder? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await chooseRemoteFolder(
                  context,
                  sources: sources,
                  title: '选择同步目录',
                  provider: '坚果云',
                  accepts: (id) => id == source.id,
                  allowCreate: true,
                );
              },
              child: const Text('打开选择器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开选择器'));
    await tester.pumpAndSettle();
    expect(find.text('新建文件夹…'), findsNothing);
    await tester.runAsync(() => tester.tap(find.text(source.displayName)));
    await _waitFor(tester, find.text('此处没有子文件夹。'));

    await tester.runAsync(() => tester.tap(find.text('新建文件夹…')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('请输入文件夹名称。'), findsOneWidget);
    expect(requests, isEmpty);

    await tester.enterText(find.byType(TextFormField), 'existing');
    await tester.runAsync(() => tester.tap(find.text('创建')));
    await _waitFor(tester, find.text('此处已有同名文件或文件夹。'));
    expect(selected, isNull);

    await tester.enterText(find.byType(TextFormField), '阅读同步');
    await tester.runAsync(() => tester.tap(find.text('创建')));
    await _waitFor(tester, find.text('同步测试账号 / 阅读同步'));
    await _waitFor(tester, find.text('此处没有子文件夹。'));
    expect(selected, isNull);
    await tester.tap(find.text('使用此文件夹'));
    await tester.pumpAndSettle();
    expect(selected?.folder.name, '阅读同步');
    expect(requests, ['/dav/existing/', '/dav/阅读同步/']);
    expect(sources.path, isEmpty);
  });
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) break;
  }
  expect(
    finder,
    findsOneWidget,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .join(' | '),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

class _FixtureHttpOverrides extends HttpOverrides {}
