import 'dart:async';

import 'package:comicnotes/features/folders/folder_settings.dart';
import 'package:comicnotes/features/library/directory_edition_backfill.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late ReaderPreferencesStore preferences;
  setUp(() {
    preferences = ReaderPreferencesStore();
    addTearDown(preferences.dispose);
  });

  test(
    'backfills selected originals and skips manual, cached and disputed paths',
    () async {
      final original = _book(
        'original',
        paths: [r'C:\漫画\[东立]\[电子版]\系列\卷册.cbz'],
        managed: '/cache/[集英社]/卷册.cbz',
      );
      final cleared = _book(
        'cleared',
        paths: ['/books/[港版]/卷册.cbz'],
        manual: true,
      );
      final manual = _book(
        'manual',
        paths: ['/books/[港版]/卷册.cbz'],
        manual: true,
        edition: '自定义',
      );
      final cached = _book(
        'cache',
        paths: ['/cache/[集英社]/卷册.cbz'],
        managed: '/cache/[集英社]/卷册.cbz',
      );
      final disputed = _book(
        'disputed',
        paths: ['/books/[东立]/[电子版]/卷册.cbz', '/books/[尖端]/卷册.cbz'],
        edition: '东立',
      );
      final unselected = _book('unselected', paths: ['/books/[港版]/卷册.cbz']);
      final selected = [original, cleared, manual, cached, disputed];
      final catalog = MemoryLibraryCatalog([...selected, unselected]);

      Future<DirectoryEditionBackfillResult> run() => backfillDirectoryEditions(
        catalog: catalog,
        documents: [
          ...selected.map((entry) => entry.document.id),
          original.document.id,
        ],
        preferences: preferences,
      );

      final first = await run();
      expect(
        (first.updated, first.unchanged, first.unable, first.failed),
        (1, 2, 2, 0),
      );
      expect(catalog.browseDocument(original.document.id)!.edition, '东立 · 电子版');
      expect(
        catalog.browseDocument(original.document.id)!.editionIsManual,
        isFalse,
      );
      expect(catalog.browseDocument(cleared.document.id)!.edition, isNull);
      expect(
        catalog.browseDocument(cleared.document.id)!.editionIsManual,
        isTrue,
      );
      expect(catalog.browseDocument(manual.document.id)!.edition, '自定义');
      expect(catalog.browseDocument(cached.document.id)!.edition, isNull);
      expect(catalog.browseDocument(disputed.document.id)!.edition, '东立');
      expect(catalog.browseDocument(unselected.document.id)!.edition, isNull);

      final repeat = await run();
      expect(
        (repeat.updated, repeat.unchanged, repeat.unable, repeat.failed),
        (0, 3, 2, 0),
      );
    },
  );

  test(
    'keeps original SQLite editorial metadata while filling the catalog edition',
    () async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final fingerprint = 'a' * 64;
      final entry = _book(
        'structured',
        fingerprint: fingerprint,
        paths: ['/library/[尖端][彩版]/[电子版]/卷册.cbz'],
      );
      catalog.add(entry);
      final id = entry.document.id;
      expect(
        catalog.fillSourceEditorial(
          id,
          {EditorialField.edition: '台版', EditorialField.publisher: '东立'},
          fingerprint: fingerprint,
          replaceInferredTitle: false,
        ),
        isTrue,
      );
      final revision = catalog.editorialState(id).revision;

      final result = await backfillDirectoryEditions(
        catalog: catalog,
        documents: [id],
        preferences: preferences,
      );

      expect((result.updated, result.unable, result.failed), (1, 0, 0));
      expect(catalog.browseDocument(id)!.edition, '台版 · 电子版');
      expect(catalog.browseDocument(id)!.editionIsManual, isFalse);
      expect(catalog.editorialState(id).revision, revision);
      expect(catalog.editorialContent(id)!.metadata, {
        EditorialField.edition: '台版',
        EditorialField.publisher: '东立',
      });
    },
  );

  test(
    'resolves remote files only from returned paths or verified breadcrumb names',
    () async {
      final statEntry = _book('stat', remote: 'file:123');
      final crumbEntry = _book('crumb', remote: 'file:456');
      const misleadingLocator = '/[尖端]/[彩版]/卷册.cbz';
      final unknown = _book(
        'unknown',
        remote: misleadingLocator,
        paths: [misleadingLocator],
      );
      final unavailable = _book('unavailable', remote: 'file:789');
      final catalog = MemoryLibraryCatalog([
        statEntry,
        crumbEntry,
        unknown,
        unavailable,
      ]);
      preferences.rememberDocumentFolder(
        crumbEntry.document.id.value,
        FolderLocation.remote(
          provider: 'test',
          accountId: 'account',
          locator: 'opaque-directory',
          ancestorLocators: ['opaque-root', 'opaque-ancestor'],
          displayPath: '[日版] / [东立] / 实际作品名',
        ),
      );
      final source = _StatSource(
        (locator) async => switch (locator.value) {
          'file:123' => _stat(locator, '/manga/[讲谈社]/卷册.cbz'),
          'file:789' => throw StateError('offline'),
          _ => _stat(locator),
        },
      );

      final result = await backfillDirectoryEditions(
        catalog: catalog,
        documents: catalog.entries.map((entry) => entry.document.id),
        preferences: preferences,
        registry: SourceRegistry([source]),
      );

      expect(source.lookups, [
        'file:123',
        'file:456',
        misleadingLocator,
        'file:789',
      ]);
      expect(
        (result.updated, result.unchanged, result.unable, result.failed),
        (2, 0, 1, 1),
      );
      expect(catalog.browseDocument(statEntry.document.id)!.edition, '讲谈社');
      expect(catalog.browseDocument(crumbEntry.document.id)!.edition, '东立');
      expect(catalog.browseDocument(unknown.document.id)!.edition, isNull);
    },
  );

  test(
    'a manual clear while a cloud lookup is pending supersedes inference',
    () async {
      final entry = _book('race', remote: 'file:123', edition: '电子版');
      final catalog = MemoryLibraryCatalog([entry]);
      final id = entry.document.id;
      final started = Completer<SourceLocator>();
      final reply = Completer<SourceStat>();
      final source = _StatSource((locator) {
        started.complete(locator);
        return reply.future;
      });

      final pending = backfillDirectoryEditions(
        catalog: catalog,
        documents: [id],
        preferences: preferences,
        registry: SourceRegistry([source]),
      );
      final locator = await started.future;
      catalog.saveDocumentEdition(id, null);
      reply.complete(_stat(locator, '/[东立]/卷册.cbz'));

      final result = await pending;
      expect((result.updated, result.unchanged), (0, 1));
      expect(catalog.browseDocument(id)!.edition, isNull);
      expect(catalog.browseDocument(id)!.editionIsManual, isTrue);
    },
  );
}

const _sourceId = SourceId('test-source');
const _seriesId = SeriesId('test-series');

LibraryEntry _book(
  String name, {
  String? fingerprint,
  String? edition,
  List<String> paths = const [],
  String? managed,
  String? remote,
  bool manual = false,
}) {
  final id = DocumentId(name);
  return LibraryEntry(
    series: Series(id: _seriesId, title: '测试作品'),
    publication: Publication(
      id: PublicationId('publication-$name'),
      seriesId: _seriesId,
      title: '测试卷',
    ),
    document: Document(
      id: id,
      format: DocumentFormat.cbz,
      originalFilename: '卷册.cbz',
      pageCount: 1,
      fingerprint: fingerprint,
    ),
    edition: edition,
    editionIsManual: manual,
    originLocations: paths,
    replica: managed == null && remote == null
        ? null
        : DocumentReplica(
            id: DocumentReplicaId('replica-$name'),
            documentId: id,
            sourceId: _sourceId,
            kind: remote == null
                ? DocumentReplicaKind.managedLocal
                : DocumentReplicaKind.remote,
            location: remote ?? managed!,
          ),
  );
}

SourceStat _stat(SourceLocator locator, [String? path]) => SourceStat(
  locator: locator,
  kind: SourceEntryKind.file,
  name: '卷册.cbz',
  path: path,
);

final class _StatSource implements StorageSource {
  _StatSource(this.readMetadata);
  final Future<SourceStat> Function(SourceLocator locator) readMetadata;
  final lookups = <String>[];

  @override
  SourceId get id => _sourceId;
  @override
  String get displayName => '测试云盘';
  @override
  SourceCapabilities get capabilities => const SourceCapabilities(stat: true);

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) {
    lookups.add(locator.value);
    return readMetadata(locator);
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnsupportedError('The backfill must not scan directories');

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnsupportedError('The backfill must not read archive bytes');
}
