import 'package:comicnotes/features/settings/remote_folder_picker.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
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
}
