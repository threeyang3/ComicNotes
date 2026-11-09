import 'dart:async';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'remote_fixture.dart';
import 'package:comicnotes/features/folders/folder_settings.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';

void main() {
  late RemoteFixture remote;
  late MemoryLibraryCatalog catalog;
  late SourcesController controller;
  final root = SourceLocator('opaque-root');
  SourceEntry file(String id, String name) => SourceEntry(
    locator: SourceLocator(id),
    name: name,
    kind: SourceEntryKind.file,
  );
  setUp(() async {
    remote = RemoteFixture(remoteArchive(count: 1));
    catalog = MemoryLibraryCatalog();
    controller = SourcesController(
      registry: SourceRegistry([remote]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      describeSources: () => [
        BrowseSourceInfo(
          remote.id,
          'Test',
          root,
          '',
          providerId: 'quark',
          accountId: 'account-a',
        ),
      ],
    );
    await controller.select(controller.sources.single);
  });
  tearDown(() => controller.dispose());

  test(
    'existing remote books acquire folder defaults without reimport or page reads',
    () async {
      await controller.enter(childDirectory);
      final imported = (await controller.add(
        candidate,
        title: 'Volume',
        newSeriesTitle: 'Series',
      ))!;
      final store = ReaderPreferencesStore();
      final before = remote.opens;
      store.saveFolder(
        controller.currentFolder!,
        const FolderSettings(
          reading: ReaderPreferences(direction: 'rightToLeft'),
        ),
      );
      controller.rememberExistingFolderSettings(store);
      expect(
        store
            .forSeries(
              imported.entry.series.id.value,
              documentId: imported.entry.document.id.value,
            )
            .direction,
        'rightToLeft',
      );
      expect(remote.opens, before);
      expect(catalog.entries.length, 1);
    },
  );

  test(
    'recursive folder import retains opaque ancestry and inherits settings',
    () async {
      final store = ReaderPreferencesStore();
      final rootFolder = controller.currentFolder!;
      store.saveFolder(
        rootFolder,
        const FolderSettings(reading: ReaderPreferences(layout: 'continuous')),
      );
      final collected = (await controller.collectFolder(controller.path.last))!;
      final results = await controller.addBatch(
        [for (final item in collected) item.$1],
        preferences: store,
        newSeriesTitle: 'Series',
      );
      final entry = results.single.result!.entry;
      final location = store.folderForDocument(entry.document.id.value)!;
      expect(location.locator, childDirectory.locator.value);
      expect(location.ancestors, [root.value]);
      expect(
        store
            .forSeries(
              entry.series.id.value,
              documentId: entry.document.id.value,
            )
            .layout,
        'continuous',
      );
      controller.leave();
      expect(
        store.folderForDocument(entry.document.id.value)!.key,
        location.key,
      );
    },
  );

  test(
    'batch shares one series, skips duplicates without remote reads, continues after failure',
    () async {
      final first = file('one', '我内心的糟糕念头 台版第一卷.cbz');
      final second = file('two', '我内心的糟糕念头 台版 02巻.cbz');
      final result = await controller.addBatch([
        first,
        file('unsupported', 'notes.txt'),
        second,
      ], newSeriesTitle: '我内心的糟糕念头');
      expect(result.map((r) => r.result?.created), [true, null, true]);
      expect(result[1].error, contains('CBZ'));
      expect(catalog.seriesSummaries, hasLength(1));
      expect(
        catalog.entries.map((e) => e.publication.title),
        containsAll(['台版 · 第 1 卷', '台版 · 第 2 卷']),
      );
      expect(catalog.entries.map((e) => e.publication.number), [1, 2]);
      expect(catalog.entries.map((e) => e.document.title), [
        '我内心的糟糕念头 台版第一卷',
        '我内心的糟糕念头 台版 02巻',
      ]);
      expect(
        catalog.entries.map((e) => volumeDisplayName(e, includeSeries: true)),
        ['我内心的糟糕念头 · 第 1 卷', '我内心的糟糕念头 · 第 2 卷'],
      );
      final before = catalog.entries.toList();
      final opens = remote.opens;
      final repeated = await controller.addBatch([
        first,
        second,
      ], newSeriesTitle: 'Wrong series');
      expect(repeated.every((r) => r.result?.created == false), isTrue);
      expect(remote.opens, opens);
      expect(catalog.entries.toList(), before);
      expect(catalog.seriesSummaries.single.series.title, '我内心的糟糕念头');
    },
  );

  test(
    'cancel retains completed books and never starts remaining files',
    () async {
      final gate = Completer<void>(), entered = Completer<void>();
      remote.beforeStat = () async {
        if (remote.stats == 3) {
          entered.complete();
          await gate.future;
        }
      };
      final pending = controller.addBatch([
        file('one', 'First.cbz'),
        file('two', 'Second.cbz'),
        file('three', 'Third.cbz'),
      ], newSeriesTitle: 'Series');
      await entered.future;
      controller.cancelAdd();
      gate.complete();
      final result = await pending;
      expect(result, hasLength(1));
      expect(catalog.entries, hasLength(1));
      expect(remote.stats, 3);
      expect(controller.adding, isFalse);
    },
  );

  test(
    'leaving during pending batch cannot commit or pollute a new directory',
    () async {
      final gate = Completer<void>(), entered = Completer<void>();
      remote.beforeStat = () async {
        entered.complete();
        await gate.future;
      };
      final pending = controller.addBatch([
        file('one', 'First.cbz'),
      ], newSeriesTitle: 'Series');
      await entered.future;
      controller.leave();
      await controller.select(controller.sources.single);
      gate.complete();
      expect(await pending, isEmpty);
      expect(catalog.entries, isEmpty);
      expect(controller.batchTotal, 0);
      expect(controller.error, isNull);
      expect(controller.state, DirectoryState.ready);
    },
  );
}
