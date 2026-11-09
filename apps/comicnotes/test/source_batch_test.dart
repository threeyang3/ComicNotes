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
    'listing an unconfigured folder binds previously imported books without rereading pages',
    () async {
      await controller.enter(childDirectory);
      final book = (await controller.add(
        candidate,
        title: 'Volume',
        newSeriesTitle: 'Series',
      ))!.entry;
      final store = ReaderPreferencesStore();
      addTearDown(store.dispose);
      expect(store.hasFolderSettings, isFalse);
      expect(store.folderForDocument(book.document.id.value), isNull);
      final before = remote.opens;
      controller.folderPreferences = store;

      await controller.refresh();

      expect(store.folderForEntry(book)!.key, controller.currentFolder!.key);
      // The detail screen can now edit this directory without first configuring
      // it in the source browser or importing the same book again.
      store.saveFolder(
        store.folderForEntry(book)!,
        const FolderSettings(reading: ReaderPreferences(layout: 'continuous')),
      );
      expect(
        store
            .forSeries(book.series.id.value, documentId: book.document.id.value)
            .layout,
        'continuous',
      );
      expect(remote.opens, before);
      expect(catalog.entries, hasLength(1));
    },
  );

  test(
    'moving a remote book into an unconfigured folder removes prior folder inheritance',
    () async {
      final store = ReaderPreferencesStore();
      addTearDown(store.dispose);
      store.setDefaults(const ReaderPreferences(direction: 'leftToRight'));
      controller.folderPreferences = store;
      await controller.enter(childDirectory);
      final oldFolder = controller.currentFolder!;
      store.saveFolder(
        oldFolder,
        const FolderSettings(
          reading: ReaderPreferences(direction: 'rightToLeft'),
          cover: FolderCoverPolicy.leftHalf,
        ),
      );
      final book = (await controller.add(
        candidate,
        title: 'Volume',
        newSeriesTitle: 'Series',
        preferences: store,
      ))!.entry;
      expect(store.folderForEntry(book)!.key, oldFolder.key);
      final before = remote.opens;
      final destination = SourceEntry(
        locator: SourceLocator('new-parent'),
        name: 'Unconfigured folder',
        kind: SourceEntryKind.directory,
      );
      // A cloud move keeps the file's opaque ID while changing its directory.
      remote.directories[childDirectory.locator] = [];
      remote.directories[root] = [childDirectory, destination];
      remote.directories[destination.locator] = [candidate];
      await controller.goTo(0);
      await controller.enter(destination);

      final folder = store.folderForEntry(book)!;
      expect(folder.key, controller.currentFolder!.key);
      expect(
        store.forSeries(book.series.id.value, folder: folder).direction,
        'leftToRight',
      );
      expect(store.inheritedFolderSettings(folder).cover, isNull);
      expect(
        store.settingsForFolder(oldFolder).cover,
        FolderCoverPolicy.leftHalf,
      );
      expect(remote.opens, before);
      expect(catalog.entries, hasLength(1));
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
