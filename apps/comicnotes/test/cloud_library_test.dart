import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:comicnotes/features/notes/note_export_image.dart';
import 'package:comicnotes/features/sync/source_sync_configs.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'package:comicnotes/app/personal_data_stores.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_library.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_progress.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/opds_sync.dart';
import 'package:comicnotes/features/sync/organization_cover_assets.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'support/cloud_fixtures.dart';
import 'support/cloud_opds_fixture.dart';
import 'support/library_scale_fixture.dart';

class _Remote extends Fake implements CloudApi {
  final assets = <String, Uint8List>{};
  int writes = 0;
  String? coverError;
  int checks = 0;
  void Function()? onWrite;
  Map<String, dynamic> get snapshot =>
      jsonDecode(utf8.decode(gzip.decode(base64Decode(payload))))
          as Map<String, dynamic>;

  @override
  String get origin => 'https://example.invalid';

  @override
  Future<CloudSession> signIn(String username, String password) async => (
    accountId: '0dfb5072-7f30-436d-a886-b38c3780e5aa',
    username: username,
    token: 'a' * 64,
    expiresAt: DateTime.now()
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch,
  );

  @override
  Future<CloudSession> restore(String token) => signIn('reader', 'sample');

  @override
  void close() {}

  @override
  Future<({Set<String> stored, int used})> reconcileCovers(
    String token,
    int revision,
    Set<String> keep,
  ) async {
    expect(revision, this.revision);
    checks++;
    if (coverError case final code?) throw CloudApiException(code);
    assets.removeWhere((k, _) => !keep.contains(k));
    return (
      stored: assets.keys.toSet(),
      used: assets.values.fold<int>(0, (size, bytes) => size + bytes.length),
    );
  }

  @override
  Future<Uint8List?> exchangeCover(
    String token,
    int revision,
    String digest, {
    Uint8List? upload,
  }) async {
    expect(revision, this.revision);
    if (upload != null) {
      writes++;
      assets[digest] = upload;
      return null;
    }
    return assets[digest];
  }

  int revision = 0;
  String payload = '';
  @override
  Future<({int revision, String payload})> readLibrary(String token) async =>
      (revision: revision, payload: payload);
  @override
  Future<void> writeLibrary(String token, int expected, String next) async {
    expect(expected, revision);
    revision++;
    payload = next;
    onWrite?.call();
  }
}

class _Incremental extends _Remote implements IncrementalLibraryApi {
  final bases = <int?>[];
  final uploads = <int>[], downloads = <int>[];
  bool reject = false, legacy = false;
  String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

  @override
  Future<({int revision, String? payload, bool canPatch})> readLibrarySince(
    String token,
    int? knownRevision, {
    String? basePayload,
    int? prefixLength,
    String? prefixDigest,
  }) async {
    bases.add(knownRevision);
    if (legacy) return (revision: revision, payload: payload, canPatch: false);
    if (knownRevision == revision) {
      expect(basePayload, payload);
      return (revision: revision, payload: null, canPatch: true);
    }
    var sent = payload.length;
    if (prefixLength != null) {
      final prefix = basePayload!.substring(0, prefixLength);
      expect(prefixLength % 4, 0);
      expect(_digest(prefix), prefixDigest);
      if (payload.startsWith(prefix)) sent -= prefixLength;
    }
    downloads.add(sent);
    return (revision: revision, payload: payload, canPatch: true);
  }

  @override
  Future<void> writeLibraryPatch(
    String token,
    int revision, {
    required int start,
    required int end,
    required String replacement,
    required String digest,
  }) async {
    if (reject) throw const CloudApiException('libraryConflict');
    final next = payload.replaceRange(start, end, replacement);
    expect(_digest(next), digest);
    uploads.add(replacement.length);
    await writeLibrary(token, revision, next);
  }
}

class _Device {
  final root = Directory.systemTemp.createTempSync('manjian-library-test-');
  final bool persistent;
  late final db = persistent
      ? sqlite3.open('${root.path}/library.sqlite')
      : sqlite3.openInMemory();
  late final stores = PersonalDataStores.open(db);
  late final catalog = stores.catalog;
  final privacy = PrivateLibraryStore();
  final app = AppPreferencesStore();
  final reader = ReaderPreferencesStore();
  final novels = LightNovelStore();
  late final notes = SqliteAnnotationStore(
    db,
    isSeriesPublic: (id) =>
        !privacy.unavailable && !privacy.hiddenSeriesIds.contains(id),
  );
  late final cloud =
      CloudLibrary(
          catalog: catalog,
          accounts: SqliteSourceAccountStore(db),
          privacy: privacy,
          app: app,
          reader: reader,
          webPath: '${root.path}/web.sqlite',
          covers: OrganizationCoverAssets(root),
          notes: NotesSyncData(
            store: notes,
            attachments: NoteAttachments(root.path),
          ),
          personal: stores.syncData,
        )
        ..study = EpubStudySyncData(
          epub: reader.epub,
          lightNovels: novels,
          catalog: catalog,
        );
  _Device({this.persistent = false}) {
    addTearDown(() async {
      cloud.study?.dispose();
      reader.dispose();
      novels.dispose();
      app.dispose();
      privacy.dispose();
      stores.readingStatistics.dispose();
      stores.personalReviews.dispose();
      await stores.journal.dispose();
      catalog.close();
      root.deleteSync(recursive: true);
    });
  }
  void add(String id) => addCloudBook(
    CloudProgressStore(catalog: catalog, privacy: privacy),
    id,
    fingerprint: (id == 'a' ? 'a' : 'b') * 64,
    readAt: DateTime.utc(2026, 1, 1),
  );
  Future<void> sync(_Remote remote, {bool local = false, String? previous}) =>
      cloud.exchange(
        remote,
        'fake',
        useLocalSettings: local,
        previousSettings: previous,
        active: () => true,
      );
}

Annotation _note(
  String book, {
  String id = 'shared',
  AnnotationSpreadCapture? spread,
  NormalizedPoint? point,
}) => Annotation(
  id: id,
  documentId: book,
  publicationId: 'volume-$book',
  pageId: '$book-page-1',
  pageIndex: 1,
  kind: spread == null ? AnnotationKind.pageNote : AnnotationKind.region,
  spread: spread,
  point: point,
  region: spread?.left.region,
  coordinateSpaceVersion: 2,
  title: 'sample',
  body: 'private-note-body',
  tags: ['tag'],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void _hide(_Device device, String book) {
  device.privacy
    ..saveCredentials(
      pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
      recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
    )
    ..setHidden(SeriesId('series-$book'), true);
}

// Absolute times vary with the host. The assertions cover section work,
// transfers and convergence, while the timer reports isolate scheduling gaps.
Future<void> _measureExchange(
  _Device device,
  _Remote remote,
  String label, {
  void Function()? readDuringSync,
}) async {
  final clock = Stopwatch()..start();
  var last = 0, longest = 0;
  var peak = ProcessInfo.currentRss;
  void recordGap() {
    final now = clock.elapsedMicroseconds;
    final rss = ProcessInfo.currentRss;
    if (rss > peak) peak = rss;
    if (now - last > longest) longest = now - last;
    last = now;
  }

  final timer = Timer.periodic(const Duration(milliseconds: 10), (timer) {
    recordGap();
    if (timer.tick % 5 == 0) readDuringSync?.call();
  });
  try {
    await device.sync(remote, previous: device.cloud.syncedSettings);
  } finally {
    timer.cancel();
    recordGap();
  }
  debugPrint(
    '10k library | account sync $label | ${clock.elapsedMilliseconds} ms | longest scheduling gap ${longest / 1000} ms | sampled RSS ${peak ~/ (1024 * 1024)} MiB',
  );
}

_Device _initialCatalog() {
  final device = _Device();
  device.add('a');
  device.db.execute('UPDATE series SET cover_uri=NULL');
  final work = Series(id: const SeriesId('staged'), title: '试读');
  device.catalog.mergeLibraryEntries([
    for (var i = 0; i < 260; i++)
      LibraryEntry(
        series: work,
        publication: Publication(
          id: PublicationId('vol$i'),
          seriesId: work.id,
          title: 'Volume $i',
        ),
        document: Document(
          id: DocumentId('doc$i'),
          format: DocumentFormat.cbz,
          pageCount: 10,
        ),
      ),
  ]);
  device.notes.save(_note('a'));
  device.catalog.saveRemark(LibraryRemarkTarget.series(work.id), 'memo');
  return device;
}

void main() {
  test('OPDS keeps one version when folder and account sync overlap', () async {
    final original = _Device(), bridge = _Device(), reader = _Device();
    final remote = _Incremental();
    OpdsSync folder(_Device device) => OpdsSync(
      device.catalog,
      NotesSyncData(
        store: device.notes,
        attachments: NoteAttachments(device.root.path),
      ),
      device.stores.syncData,
    );
    final resource = addOpdsEdition(
      original.catalog,
      pse: true,
      readAt: DateTime.utc(2026, 1, 1),
    );
    final id = resource.documentId;
    final initial = (await folder(original).snapshot(account: false))!;
    await folder(bridge).merge(initial, account: false, guard: () {});
    await bridge.sync(remote);
    await reader.sync(remote);
    expect(reader.catalog.onlineCatalogs.progressForDocument(id)?.pageIndex, 1);
    reader.catalog.updateProgress(
      DocumentProgress(
        documentId: id,
        pageIndex: 0,
        pageId: PageId('${id.value}-page-0'),
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );
    reader.catalog.onlineCatalogs.setFavorite(
      resource.connectionId,
      resource.entryId,
      false,
    );
    await reader.sync(remote);
    await bridge.sync(remote);
    await folder(bridge).merge(initial, account: false, guard: () {});
    final updated = (await folder(bridge).snapshot(account: false))!;
    await folder(original).merge(updated, account: false, guard: () {});
    for (final device in [original, bridge, reader]) {
      final books = device.catalog.onlineCatalogs;
      expect(
        books
            .resourcesForEntry(resource.connectionId, resource.entryId)
            .single
            .documentId,
        id,
      );
      expect(books.progressForDocument(id)?.pageIndex, 0);
      expect(books.savedEntries().single.favorite, isFalse);
      expect(books.isConnected(resource.connectionId), device == original);
    }
  });

  test('OPDS feed recovery cannot publish after a privacy change', () async {
    final a = _Device(), remote = _Incremental();
    addOpdsEdition(a.catalog);
    await a.sync(remote);
    final payload = remote.payload;
    a.catalog.onlineCatalogs.backfillSyncFeedUris = ({required guard}) async {
      _hide(a, 'unrelated');
      guard();
    };
    await expectLater(
      a.sync(remote),
      throwsA(
        isA<CloudApiException>().having((e) => e.code, 'code', 'privacy'),
      ),
    );
    expect(remote.payload, payload);
    expect(remote.bases, [null]);
  });

  test(
    'OPDS can be added to a shared V2 catalog, updated and removed from favorites',
    () async {
      final a = _Device(),
          b = _Device(persistent: true),
          remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      await b.sync(remote);
      expect(remote.snapshot, isNot(contains('opds')));
      final book = addOpdsEdition(
        a.catalog,
        scope: 'basic:${'a' * 64}',
        readAt: DateTime.utc(2026, 1, 2),
      );
      final id = book.documentId.value;
      final source = a.catalog.onlineCatalogs;
      source.saveLocalMetadata(
        book.connectionId,
        book.entryId,
        title: 'Custom title',
        summary: 'Personal summary',
        coverUri: Uri.file('/private/cover.jpg'),
      );
      for (final kind in [AnnotationKind.bookmark, AnnotationKind.pageNote]) {
        a.notes.save(
          Annotation(
            id: 'opds-${kind.name}',
            documentId: id,
            pageId: '$id-page-1',
            pageIndex: 1,
            kind: kind,
            coordinateSpaceVersion: 2,
            body: 'OPDS text',
            createdAt: DateTime.utc(2026, 1, 2),
            updatedAt: DateTime.utc(2026, 1, 2),
          ),
        );
      }
      await a.sync(remote);
      final frame = remote.snapshot;
      expect(frame['opds'], isA<Map>());
      expect(frame.keys, hasLength(13));
      expect(jsonEncode(frame), isNot(contains('temporary-secret')));
      expect(jsonEncode(frame), isNot(contains('/private/')));
      expect(jsonEncode(frame['notes']), isNot(contains('OPDS text')));
      expect(frame['books'], hasLength(1));
      await b.sync(remote);
      final other = b.catalog.onlineCatalogs;
      expect(other.connectionById(book.connectionId)!.name, 'My OPDS shelf');
      expect(other.isConnected(book.connectionId), isFalse);
      final entry = other.savedEntry(book.connectionId, book.entryId)!;
      expect(entry.favorite, isTrue);
      expect(entry.title, 'Custom title');
      expect(entry.summary, 'Personal summary');
      expect(other.isInCollection(book.documentId), isFalse);
      expect(other.progressForDocument(book.documentId)!.pageIndex, 1);
      expect(b.notes.forPage(id, '$id-page-1'), hasLength(2));
      other.setFavorite(book.connectionId, book.entryId, false);
      b.catalog.updateProgress(
        DocumentProgress(
          documentId: book.documentId,
          pageIndex: 3,
          pageId: PageId('$id-page-3'),
          updatedAt: DateTime.utc(2026, 1, 3),
        ),
      );
      b.notes.delete('opds-bookmark');
      await b.sync(remote);
      await a.sync(remote);
      expect(
        source.savedEntry(book.connectionId, book.entryId)!.favorite,
        isFalse,
      );
      expect(source.progressForDocument(book.documentId)!.pageIndex, 3);
      expect(a.notes.forPage(id, '$id-page-1').single.body, 'OPDS text');
      expect(
        a.notes.forPage(id, '$id-page-1').single.kind,
        AnnotationKind.pageNote,
      );
      final stable = remote.payload;
      await a.sync(remote);
      expect(a.cloud.lastEncodedSections, isEmpty);
      expect(remote.payload, stable);

      // A progress-only edit in an existing catalog must refresh the OPDS
      // section even when the ordinary book prefix can be reused.
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: book.documentId,
          pageIndex: 0,
          pageId: PageId('$id-page-0'),
          updatedAt: DateTime.utc(2026, 1, 4),
        ),
      );
      await a.sync(remote);
      expect(a.cloud.lastEncodedSections, {'opds', 'history'});
      await b.sync(remote);
      expect(other.progressForDocument(book.documentId)!.pageIndex, 0);
      final count = b.cloud.fullExchanges;
      b.app.setTheme(ThemeMode.dark);
      await b.sync(remote, local: true);
      expect(b.cloud.lastEncodedSections, {'settings'});
      expect(b.cloud.fullExchanges, count);
      // While the peer publishes only a settings delta, an older local
      // progress timestamp must not replace the newer OPDS position.
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: book.documentId,
          pageIndex: 2,
          pageId: PageId('$id-page-2'),
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      );
      expect(source.progressForDocument(book.documentId)!.pageIndex, 2);
      await a.sync(remote);
      expect(a.app.value.theme, ThemeMode.dark);
      expect(source.progressForDocument(book.documentId)!.pageIndex, 0);
    },
  );

  test(
    'OPDS collection membership, reviews and reading time travel together',
    () async {
      final a = _Device(), b = _Device(), remote = _Incremental();
      final resource = addOpdsEdition(a.catalog);
      final linked = a.catalog.onlineCatalogs.promote(
        resource.documentId,
        newSeriesTitle: 'Promoted',
      );
      final target = ReviewTarget.publication(linked.publication.id);
      a.stores.personalReviews.save(
        target,
        rating: 8,
        comment: 'A good read',
        expectedRevision: 0,
      );
      final start = DateTime.utc(2026, 1, 2, 12);
      a.stores.readingStatistics.save(
        ReadingTimeSession(
          id: 'reading-opds',
          localDay: '2026-01-02',
          target: ReadingActivityTarget(
            documentId: resource.documentId.value,
            publicationId: linked.publication.id.value,
            seriesId: linked.series.id.value,
            documentTitle: linked.publication.title,
            seriesTitle: linked.series.title,
          ),
          startedAt: start,
          updatedAt: start.add(const Duration(minutes: 1)),
          elapsedMilliseconds: 60000,
        ),
      );
      await a.sync(remote);
      expect(remote.snapshot['books'], isEmpty);
      await b.sync(remote);
      expect(
        b.catalog.onlineCatalogs.isInCollection(resource.documentId),
        isTrue,
      );
      expect(b.stores.personalReviews.get(target)?.comment, 'A good read');
      expect(b.stores.readingStatistics.totalMilliseconds(), 60000);
      await a.sync(remote);
      await b.sync(remote);
      expect(a.stores.readingStatistics.totalMilliseconds(), 60000);
      expect(b.stores.readingStatistics.totalMilliseconds(), 60000);
    },
  );

  test(
    'OPDS connections alone sync without transferring connection authority',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      final config = CatalogConnection(
        id: 'opds-config',
        name: 'Office',
        uri: Uri.parse('https://example.org/catalog'),
        accountScope: 'anonymous',
      );
      a.catalog.onlineCatalogs.saveConnection(config);
      await a.sync(remote);
      await b.sync(remote);
      final copy = b.catalog.onlineCatalogs.connectionById(config.id)!;
      expect(copy.name, config.name);
      expect(copy.uri, config.uri);
      expect(b.catalog.onlineCatalogs.isConnected(config.id), isFalse);
      expect(b.catalog.onlineCatalogs.savedEntries(), isEmpty);
    },
  );

  test(
    'OPDS private records never reach the account or ordinary sections',
    () async {
      final a = _Device(), remote = _Remote();
      final book = addOpdsEdition(a.catalog, readAt: DateTime.utc(2026));
      final linked = a.catalog.onlineCatalogs.promote(
        book.documentId,
        newSeriesTitle: 'private series',
      );
      a.privacy
        ..saveCredentials(
          pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
          recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
        )
        ..setHidden(linked.series.id, true);
      a.notes.save(
        Annotation(
          id: 'private-note',
          documentId: book.documentId.value,
          pageId: 'opds-book-page-1',
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          body: 'Private annotation',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      await a.sync(remote);
      final wire = jsonEncode(remote.snapshot);
      for (final value in [
        'A secret book',
        'private series',
        'Private annotation',
        book.entryId,
        book.documentId.value,
      ]) {
        expect(wire, isNot(contains(value)));
      }
    },
  );

  test(
    'unknown OPDS snapshot version stops before any merge or publication',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      await a.sync(remote);
      final bad = remote.snapshot..['opds'] = {'version': 999};
      final bytes = base64Encode(gzip.encode(utf8.encode(jsonEncode(bad))));
      remote.payload = bytes;
      await expectLater(b.sync(remote), throwsFormatException);
      expect(b.catalog.exportLibraryEntries(includeSynced: true), isEmpty);
      expect(remote.payload, bytes);
    },
  );

  test(
    '10k cold restore and two-way deltas reuse the exact catalog',
    () async {
      final a = _Device(),
          b = _Device(persistent: true),
          remote = _Incremental();
      a.catalog;
      seedScaleLibrary(a.db);
      await _measureExchange(a, remote, 'first upload');
      final size = remote.payload.length;
      // sqlite update hooks only observe their own connection. Large file
      // imports must never run the document inserts on the UI connection.
      var localWrites = 0;
      final listener = b.db.updatesSync.listen((e) {
        if (e.tableName == 'documents') localWrites++;
      });
      try {
        await _measureExchange(b, remote, 'cold restore');
      } finally {
        await listener.cancel();
      }
      expect(localWrites, 0);
      expect(b.cloud.stagedImports, 1);
      expect(
        b.db.select('SELECT count(*) AS n FROM documents').single['n'],
        10000,
      );
      expect(b.db.select('SELECT count(*) AS n FROM series').single['n'], 1000);
      expect(b.catalog.readDocumentProgress(), hasLength(1500));
      expect(remote.revision, 1);
      a.notes.save(
        Annotation(
          id: 'probe',
          documentId: '000-01',
          publicationId: '000-01',
          pageId: 'legacy-1',
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          body: 'Note',
          tags: [],
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      await _measureExchange(a, remote, 'upload note');
      expect(a.cloud.lastEncodedSections, {'notes'});
      expect(remote.uploads.single, lessThan(size ~/ 10));
      await _measureExchange(b, remote, 'receive note');
      expect(remote.downloads.last, lessThan(size ~/ 10));
      expect(b.notes.forDocument('000-01').single.id.value, 'probe');
      expect(b.cloud.lastEncodedSections, {'notes'});
      expect(remote.revision, 2);
      b.catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('000-02'),
          pageIndex: 8,
          updatedAt: DateTime.utc(2026),
        ),
      );
      await _measureExchange(b, remote, 'upload progress');
      expect(b.cloud.lastEncodedSections, {'history'});
      expect(remote.uploads.last, lessThan(size ~/ 10));
      await _measureExchange(a, remote, 'receive progress');
      expect(
        a.catalog
            .readDocumentProgress()
            .firstWhere((row) => row.progress.documentId.value == '000-02')
            .progress
            .pageIndex,
        8,
      );
      expect(remote.downloads.last, lessThan(size ~/ 10));
      expect(remote.revision, 3);
      expect(a.cloud.lastEncodedSections, {'history'});
      await a.sync(remote);
      expect(remote.downloads, hasLength(4));
      expect(remote.bases, [null, null, 1, 1, 2, 2, 3]);
      expect(a.cloud.fullExchanges, 1);
      expect(b.cloud.fullExchanges, 1);
      debugPrint(
        '10k account | base64 bytes $size | uploads ${remote.uploads} | downloads ${remote.downloads}',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    '10k existing libraries publish and receive bulk edits off the UI connection',
    () async {
      final a = _Device(persistent: true),
          b = _Device(persistent: true),
          remote = _Incremental();
      for (final device in [a, b]) {
        device.db.execute(
          'PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000; PRAGMA synchronous=NORMAL',
        );
      }
      a.catalog;
      seedScaleLibrary(a.db);
      await a.sync(remote);
      await b.sync(remote);
      expect(remote.revision, 1);
      a.db.execute('''
        BEGIN;
        UPDATE publications SET title='修订 '||id WHERE number<=8;
        UPDATE series SET title='书系 '||id WHERE id%2=0;
        COMMIT;
      ''');
      // A wall-clock threshold is noisy under load. Count writes to the
      // owner's connection, including the sender's local journal.
      final writes = <String>[];
      final listeners = [
        for (final device in [a, b])
          device.db.updatesSync.listen((event) {
            if (const {
              'publications',
              'series',
              'library_organization_sync',
            }.contains(event.tableName)) {
              writes.add(event.tableName);
            }
          }),
      ];
      var refreshes = 0;
      final observer = b.catalog.observeBrowseChanges(() => refreshes++);
      try {
        await _measureExchange(a, remote, 'local publish');
        expect(remote.revision, 2);
        final payload = remote.payload;
        final observed = <(String, String)>[];
        await _measureExchange(
          b,
          remote,
          'existing merge',
          readDuringSync: () {
            // Probe opposite ends of the write set in a single read transaction.
            final sample = b.db.select(
              "SELECT title FROM publications WHERE id IN ('000-01','999-08') ORDER BY id",
            );
            observed.add((
              sample.first['title'] as String,
              sample.last['title'] as String,
            ));
          },
        );
        expect(observed.length, greaterThan(1));
        expect(
          observed,
          everyElement(isIn([('第 1 卷', '第 8 卷'), ('修订 000-01', '修订 999-08')])),
        );
        expect(remote.payload, payload);
        expect(remote.revision, 2);
        expect(writes, isEmpty);
        expect(refreshes, 1);
        for (final device in [a, b]) {
          expect(device.cloud.stagedMerges, 1);
          int count(String from) =>
              device.db.select('SELECT count(*) FROM $from').single['count(*)']
                  as int;
          expect(count('documents'), 10000);
          expect(count('publications'), 10000);
          expect(count("publications WHERE title='修订 '||id"), 8000);
          expect(count("series WHERE title='书系 '||id"), 500);
          expect(count('reading_progress'), 1500);
          expect(count('shelf_series'), 100);
          expect(device.db.select('PRAGMA foreign_key_check'), isEmpty);
        }
      } finally {
        observer.dispose();
        for (final subscription in listeners) {
          await subscription.cancel();
        }
      }
      b.catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('000-01'),
          pageIndex: 9,
          updatedAt: DateTime.utc(2026, 3),
        ),
      );
      await b.sync(remote);
      await a.sync(remote);
      expect(remote.revision, 3);
      for (final device in [a, b]) {
        expect(device.cloud.lastEncodedSections, {'history'});
        expect(device.cloud.stagedMerges, 1);
        expect(
          device.db
              .select(
                "SELECT page_index FROM reading_progress WHERE document_id='000-01'",
              )
              .single['page_index'],
          9,
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'stale bulk merge preserves a local edit and the retry combines both devices',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      await b.sync(remote);
      a.db.execute("UPDATE publications SET title='Peer' WHERE id='vol1'");
      await a.sync(remote);
      b.cloud.beforeStagedImport = () {
        b.cloud.beforeStagedImport = null;
        b.db.execute("UPDATE publications SET title='Local' WHERE id='vol2'");
      };
      await expectLater(
        b.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'code',
            'libraryConflict',
          ),
        ),
      );
      List<Object?> titles(_Device device) => device.db
          .select(
            "SELECT title FROM publications WHERE id IN ('vol1','vol2') ORDER BY id",
          )
          .map((r) => r['title'])
          .toList();
      expect(titles(b), ['Volume 1', 'Local']);
      expect(remote.revision, 2);
      await b.sync(remote);
      expect(b.cloud.stagedMerges, 1);
      expect(titles(b), ['Peer', 'Local']);
      expect(remote.revision, 3);
      await a.sync(remote);
      expect(titles(a), titles(b));
      await b.sync(remote);
      expect(remote.revision, 3);
      expect(b.notes.forDocument('a').single.id.value, 'shared');
    },
  );

  test(
    'a privacy change cancels an existing merge before it touches the owner',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      await b.sync(remote);
      a.db.execute("UPDATE series SET title='Incoming' WHERE id='staged'");
      await a.sync(remote);
      final journal = b.db
          .select('SELECT revisions FROM library_organization_sync')
          .single['revisions'];
      b.cloud.beforeStagedImport = () => _hide(b, 'a');
      await expectLater(
        b.sync(remote),
        throwsA(
          isA<CloudApiException>().having((e) => e.code, 'code', 'privacy'),
        ),
      );
      b.cloud.beforeStagedImport = null;
      await expectLater(
        b.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'code',
            'libraryPrivate',
          ),
        ),
      );
      expect(
        b.db
            .select("SELECT title FROM series WHERE id='staged'")
            .single['title'],
        '试读',
      );
      expect(
        b.db
            .select('SELECT revisions FROM library_organization_sync')
            .single['revisions'],
        journal,
      );
      expect(b.cloud.stagedMerges, 0);
      expect(remote.revision, 2);
    },
  );

  test(
    'staged aliases still require valid page evidence on the owning database',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Remote();
      addCloudBook(
        CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        'alias',
      );
      b.catalog.mergeLibraryEntries(
        a.catalog
            .exportLibraryEntries(includeSynced: true)
            .where((e) => e.document.id.value != 'a'),
      );
      a.db.execute("UPDATE publications SET title='Changed' WHERE id='vol1'");
      await a.sync(remote);
      final original = remote.payload;
      final bad = remote.snapshot;
      bad['extras']['pages'].single[3] = '0' * 64;
      remote.payload = base64Encode(gzip.encode(utf8.encode(jsonEncode(bad))));
      await expectLater(
        b.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'code',
            'libraryConflict',
          ),
        ),
      );
      expect(b.notes.forDocument('alias'), isEmpty);
      expect(
        b.db
            .select("SELECT title FROM publications WHERE id='vol1'")
            .single['title'],
        'Volume 1',
      );
      expect(b.cloud.stagedMerges, 0);
      remote.payload = original;
      await b.sync(remote);
      expect(b.cloud.stagedMerges, 1);
      expect(b.notes.forPage('alias', 'alias-page-1'), hasLength(1));
      expect(b.db.select("SELECT id FROM documents WHERE id='a'"), isEmpty);
      expect(
        b.db.select('SELECT count(*) FROM document_pages').single['count(*)'],
        4,
      );
    },
  );

  test(
    'restart with an unchanged large catalog needs no write and can resume deltas',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      await b.sync(remote);
      b.cloud.clearCheckpoint();
      final version = b.catalog.librarySyncRevision!;
      await b.sync(remote);
      expect(b.cloud.stagedMerges, 1);
      expect(b.catalog.librarySyncRevision!.external, version.external);
      expect(remote.revision, 1);
      await b.sync(remote);
      expect(b.cloud.lastEncodedSections, isEmpty);
      expect(b.cloud.stagedMerges, 1);
    },
  );

  test(
    'mixed edits only retire unavailable mirrors and keep local replicas',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      await b.sync(remote);
      b.db.execute('''
      INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
      VALUES ('r','doc2','local','file:///example.cbz','local','available','2026-01-02T00:00:00Z')
    ''');
      a.catalog.mergeLibraryDeletions(const [
        DocumentId('doc1'),
        DocumentId('doc2'),
      ]);
      a.add('b');
      a.db.execute("UPDATE series SET cover_uri=NULL");
      a.catalog.saveRemark(
        LibraryRemarkTarget.series(const SeriesId('staged')),
        'Updated',
      );
      await a.sync(remote);
      await b.sync(remote);
      expect(b.cloud.stagedMerges, 1);
      final linked = b.db
          .select('SELECT document_id FROM publication_documents')
          .map((r) => r['document_id'])
          .toSet();
      expect(linked, containsAll(['b', 'doc2', 'doc3']));
      expect(linked, isNot(contains('doc1')));
      expect(b.db.select('SELECT id FROM document_replicas').single['id'], 'r');
      expect(
        b.catalog.remarkFor(
          LibraryRemarkTarget.series(const SeriesId('staged')),
        ),
        'Updated',
      );
      expect(b.db.select('PRAGMA foreign_key_check'), isEmpty);
      final revision = remote.revision;
      await b.sync(remote);
      expect(remote.revision, revision);
    },
  );

  test(
    'cold WAL import preserves notes, page proofs and metadata without a full echo',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      b.db.execute('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000');
      var refreshes = 0;
      final listener = b.catalog.observeBrowseChanges(() => refreshes++);
      try {
        expect(b.catalog.exportLibraryEntries(includeSynced: true), isEmpty);
        await b.sync(remote);
        expect(b.cloud.stagedImports, 1);
        expect(refreshes, 1);
        expect(
          b.catalog.exportLibraryEntries(includeSynced: true),
          hasLength(261),
        );
        expect(
          b.catalog.remarkFor(
            LibraryRemarkTarget.series(const SeriesId('staged')),
          ),
          'memo',
        );
        expect(b.notes.forDocument('a').single.id.value, 'shared');
        expect(remote.revision, 1);
        expect(b.db.select('PRAGMA foreign_key_check'), isEmpty);
        await b.sync(remote);
        expect(b.cloud.lastEncodedSections, isEmpty);
        expect(b.cloud.fullExchanges, 1);
        expect(remote.revision, 1);
      } finally {
        listener.dispose();
      }
    },
  );

  test(
    'a stale staged import cannot overwrite a local book or private series',
    () async {
      final a = _initialCatalog(), remote = _Incremental();
      await a.sync(remote);
      for (final private in [false, true]) {
        final b = _Device(persistent: true);
        b.cloud.beforeStagedImport = () {
          if (private) {
            _hide(b, 'a');
          } else {
            b.add('b');
          }
        };
        await expectLater(
          b.sync(remote),
          throwsA(
            isA<CloudApiException>().having(
              (e) => e.code,
              'code',
              private ? 'privacy' : 'libraryConflict',
            ),
          ),
        );
        expect(b.cloud.stagedImports, 0);
        expect(b.notes.forDocument('a'), isEmpty);
        expect(
          b.db.select('SELECT id FROM documents').rows,
          private
              ? []
              : [
                  ['b'],
                ],
        );
        expect(remote.revision, 1);
      }
    },
  );

  for (final keepWriting in [false, true]) {
    test(
      'external revision at commit rebuilds once without publishing stale rows, continuous=$keepWriting',
      () async {
        final a = _initialCatalog(),
            b = _Device(persistent: true),
            remote = _Incremental();
        b.db.execute('PRAGMA journal_mode=WAL');
        await a.sync(remote);
        final other = sqlite3.open(b.catalog.librarySyncFile!);
        addTearDown(other.dispose);
        var changes = 0;
        b.catalog.onLocalLibraryChanged = () {
          // Observe the worker's commit first, then advance the external
          // file version again before the outbound projection can be used.
          b.catalog.librarySyncRevision;
          changes++;
          other.execute("UPDATE publications SET title=? WHERE id='vol7'", [
            'External $changes',
          ]);
          if (!keepWriting) b.catalog.onLocalLibraryChanged = null;
        };
        if (keepWriting) {
          await expectLater(
            b.sync(remote),
            throwsA(
              isA<CloudApiException>().having(
                (e) => e.code,
                'code',
                'libraryConflict',
              ),
            ),
          );
          expect(changes, 2);
          expect(remote.revision, 1);
          b.catalog.onLocalLibraryChanged = null;
        }
        await b.sync(remote);
        expect(changes, keepWriting ? 2 : 1);
        expect(remote.revision, 2);
        expect(
          remote.snapshot['books'].firstWhere(
            (e) => e['publication']['id'] == 'vol7',
          )['publication']['title'],
          'External $changes',
        );
        expect(b.db.select('PRAGMA foreign_key_check'), isEmpty);
        await b.sync(remote);
        expect(remote.revision, 2);
      },
    );
  }

  test(
    'a local organization edit at commit invalidates the prepared upload',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      b.catalog.onLocalLibraryChanged = () {
        b.catalog.onLocalLibraryChanged = null;
        b.db.execute("UPDATE series SET title='Edited' WHERE id='staged'");
      };
      await b.sync(remote);
      expect(b.cloud.stagedImports, 1);
      expect(remote.revision, 2);
      expect(
        remote.snapshot['books'].firstWhere(
          (e) => e['series']['id'] == 'staged',
        )['series']['title'],
        'Edited',
      );
      await b.sync(remote);
      expect(remote.revision, 2);
    },
  );

  test(
    'a rejected preference never commits a staged book or journal',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Remote();
      await a.sync(remote);
      final original = remote.payload;
      final bad = remote.snapshot;
      bad['settings']['app']['unrecognized'] = true;
      remote.payload = base64Encode(gzip.encode(utf8.encode(jsonEncode(bad))));
      await expectLater(b.sync(remote), throwsFormatException);
      expect(StagedLibrary.canApply(b.catalog), isTrue);
      expect(b.cloud.stagedImports, 0);
      remote.payload = original;
      await b.sync(remote);
      expect(b.cloud.stagedImports, 1);
    },
  );

  test(
    'a device with an existing shelf uses normal merge and keeps its shelf',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Incremental();
      await a.sync(remote);
      b.catalog;
      b.db.execute(
        "INSERT INTO shelves VALUES ('local','Local',0,'2026-01-02T00:00:00.000Z')",
      );
      await b.sync(remote);
      expect(b.cloud.stagedImports, 0);
      expect(b.catalog.shelves.single.title, 'Local');
      expect(b.db.select('SELECT id FROM documents'), hasLength(261));
    },
  );

  test(
    'both devices edit different notes before pulling a new revision',
    () async {
      final a = _Device(), b = _Device(), remote = _Incremental();
      a.add('a');
      // Avoid introducing a new explicit null cover on the empty mirror.
      a.db.execute('UPDATE series SET cover_uri=NULL');
      await a.sync(remote);
      await b.sync(remote);
      a.notes.save(_note('a', id: 'one'));
      b.notes.save(_note('a', id: 'two'));
      await a.sync(remote);
      await b.sync(remote);
      await a.sync(remote);
      for (final device in [a, b]) {
        expect(
          device.notes.forDocument('a').map((n) => n.id.value),
          unorderedEquals(['one', 'two']),
        );
        expect(device.cloud.fullExchanges, 1);
      }
      expect(remote.revision, 3);
    },
  );

  test(
    'a rejected splice loses its checkpoint and retries from a complete read',
    () async {
      final a = _Device(), remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      remote.reject = true;
      a.notes.save(_note('a'));
      await expectLater(
        a.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'code',
            'libraryConflict',
          ),
        ),
      );
      expect(remote.revision, 1);
      remote.reject = false;
      await a.sync(remote);
      expect(remote.bases, [null, 1, null]);
      expect(remote.snapshot['notes']['records'], hasLength(1));
      expect(remote.revision, 2);
    },
  );

  test(
    'a legacy service can keep a single-member V2 snapshot and accepts full writes',
    () async {
      final a = _Device(),
          b = _Device(),
          remote = _Incremental()..legacy = true;
      a.add('a');
      // Avoid introducing a new explicit null cover on the empty mirror.
      a.db.execute('UPDATE series SET cover_uri=NULL');
      await a.sync(remote);
      final raw = remote.snapshot;
      remote.payload = base64Encode(
        gzip.encode(
          utf8.encode(
            jsonEncode({'version': 2, 'extras': raw['extras'], ...raw}),
          ),
        ),
      );
      final original = remote.payload;
      await b.sync(remote);
      expect(remote.payload, original);
      b.catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('a'),
          pageIndex: 3,
          updatedAt: DateTime.utc(2025),
        ),
      );
      await b.sync(remote);
      expect(remote.payload, original);
      expect(remote.revision, 1);
      b.notes.save(_note('a'));
      await b.sync(remote);
      expect(remote.uploads, isEmpty);
      expect(remote.revision, 2);
      await a.sync(remote);
      expect(a.notes.forDocument('a'), hasLength(1));
    },
  );

  test(
    'equal-time progress converges across devices by completion then page',
    () async {
      final a = _Device(), b = _Device(), remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      await b.sync(remote);
      final at = DateTime.utc(2026, 2);
      void edit(_Device device, int page, {bool completed = false}) {
        device.catalog.updateProgress(
          DocumentProgress(
            documentId: const DocumentId('a'),
            pageIndex: page,
            completed: completed,
            updatedAt: at,
          ),
        );
      }

      DocumentProgress read(_Device device) =>
          device.catalog.readDocumentProgress().single.progress;
      edit(a, 2);
      edit(b, 1);
      await a.sync(remote);
      await b.sync(remote);
      expect(read(b).pageIndex, 2);
      edit(b, 0, completed: true);
      await b.sync(remote);
      await a.sync(remote);
      expect(read(a).completed, isTrue);
      expect(read(a).pageIndex, 0);
      final stable = remote.revision;
      await b.sync(remote);
      await a.sync(remote);
      expect(remote.revision, stable);
    },
  );

  test(
    'a local older progress update cannot overwrite the cached newer value',
    () async {
      final a = _Device(), remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('a'),
          pageIndex: 7,
          updatedAt: DateTime.utc(2025),
        ),
      );
      await a.sync(remote);
      expect(remote.revision, 1);
      expect(a.catalog.readDocumentProgress().single.progress.pageIndex, 1);
    },
  );

  test(
    'a transaction in progress prevents even the first remote merge',
    () async {
      final a = _Device(), b = _Device(), remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      b.cloud;
      b.db.execute('SAVEPOINT pending');
      try {
        await expectLater(
          b.sync(remote),
          throwsA(
            isA<CloudApiException>().having(
              (e) => e.code,
              'code',
              'libraryUnavailable',
            ),
          ),
        );
        expect(b.db.select('SELECT id FROM documents'), isEmpty);
        expect(remote.revision, 1);
      } finally {
        b.db.execute('ROLLBACK TO pending; RELEASE pending');
      }
      await b.sync(remote);
      expect(b.db.select('SELECT id FROM documents'), hasLength(1));
    },
  );

  test('a rollback during publication forces one full verification', () async {
    final a = _Device(), remote = _Incremental();
    a.add('a');
    a.notes.save(_note('a'));
    remote.onWrite = () {
      a.db.execute(
        'SAVEPOINT edit; DELETE FROM reading_progress; ROLLBACK TO edit; RELEASE edit',
      );
    };
    await a.sync(remote);
    remote.onWrite = null;
    await a.sync(remote);
    expect(a.cloud.fullExchanges, 2);
    await a.sync(remote);
    expect(a.cloud.fullExchanges, 2);
    expect(remote.revision, 1);
    expect(remote.snapshot['history'], hasLength(1));
  });

  test(
    'an in-flight privacy change cancels a warm publish and forgets its basis',
    () async {
      final a = _Device(), remote = _Incremental();
      a.add('a');
      await a.sync(remote);
      a.notes.save(_note('a'));
      final pending = a.sync(remote);
      _hide(a, 'a');
      await expectLater(
        pending,
        throwsA(
          isA<CloudApiException>().having((e) => e.code, 'code', 'privacy'),
        ),
      );
      expect(remote.revision, 1);
      expect(remote.snapshot['notes']['records'], isEmpty);
      await expectLater(
        a.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'code',
            'libraryPrivate',
          ),
        ),
      );
      expect(remote.bases, [null, 1, null]);
    },
  );

  test(
    'a changed tail cannot replace previously checked catalog fields',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      await a.sync(remote);
      final good = remote.payload, bytes = base64Decode(good);
      final pages = gzip.encode(utf8.encode('}'));
      var offset = -1;
      for (var i = 0; i + pages.length <= bytes.length; i++) {
        if (bytes[i] == pages.first &&
            listEquals(bytes.sublist(i, i + pages.length), pages)) {
          offset = i;
          break;
        }
      }
      expect(offset, greaterThan(0));
      remote.revision++;
      remote.payload = base64Encode([
        ...bytes.take(offset),
        ...gzip.encode(utf8.encode('},"books":[]')),
        ...bytes.skip(offset + pages.length),
      ]);
      await expectLater(a.sync(remote), throwsFormatException);
      expect(a.catalog.exportLibraryEntries().single.document.id.value, 'a');
      expect(remote.revision, 2);
      remote.payload = good;
      await a.sync(remote);
      expect(remote.revision, 2);
    },
  );

  test(
    'shared documents stay excluded from membership and the disk upload',
    () async {
      final a = _Device(persistent: true), remote = _Incremental();
      a.add('a');
      a.add('b');
      a.db.execute(
        "INSERT INTO publication_documents(publication_id,document_id,sort_order) VALUES('volume-b','a',1)",
      );
      a.notes.save(_note('a'));
      _hide(a, 'b');
      final members = a.catalog.accountMembership(
        a.privacy.hiddenSeriesIds,
        const {},
      );
      expect(members.documents, isEmpty);
      expect(members.publications, isEmpty);
      await a.sync(remote);
      expect(remote.snapshot['books'], isEmpty);
      expect(remote.snapshot['history'], isEmpty);
      expect(remote.snapshot['notes']['records'], isEmpty);
    },
  );

  test('a checkpoint cannot cross sessions, services, or a sign-out', () async {
    final a = _Device(), remote = _Incremental(), other = _Incremental();
    a.add('a');
    await a.sync(remote);
    await a.cloud.exchange(
      remote,
      'other token',
      useLocalSettings: true,
      active: () => true,
    );
    expect(remote.bases, [null, null]);
    await a.sync(other);
    await a.sync(other);
    a.cloud.clearCheckpoint();
    await a.sync(other);
    expect(other.bases, [null, 1, null]);
  });

  test(
    'the disk projection refuses an unrelated writer and leaves the file usable',
    () async {
      final a = _Device(persistent: true);
      a.add('a');
      final path = a.catalog.librarySyncFile!;
      expect(AccountLibraryRows.readFile(path, 'different writer'), isNull);
      expect(
        AccountLibraryRows.readFile(
          path,
          a.cloud.personal.store.writerId,
        )!.books.single.document.id.value,
        'a',
      );
      await a.sync(_Remote());
    },
  );

  test(
    'adopting remote preferences replays the local checkpoint without a write',
    () async {
      final a = _Device(), remote = _Incremental();
      a.add('a');
      a.app.setTheme(ThemeMode.dark);
      await a.sync(remote);
      a.app.setTheme(ThemeMode.light);
      await a.sync(remote);
      expect(a.app.value.theme, ThemeMode.dark);
      expect(a.cloud.lastEncodedSections, {'settings'});
      expect(remote.revision, 1);
      expect(remote.downloads, [0]);
    },
  );

  test(
    '10k unchanged exchanges only verify inputs and reconcile covers',
    () async {
      final a = _Device(), remote = _Remote();
      a.catalog;
      seedScaleLibrary(a.db);
      for (var i = 0; i < 4; i++) {
        await _measureExchange(a, remote, i == 0 ? 'first' : 'unchanged');
        expect(remote.revision, 1);
        expect(a.cloud.fullExchanges, 1);
      }
      expect(remote.checks, 3);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'changed data, an external writer, web history and privacy invalidate an idle exchange',
    () async {
      final a = _Device(persistent: true), remote = _Remote();
      a.add('a');
      remote.onWrite = () => a.notes.save(_note('a'));
      await a.sync(remote);
      remote.onWrite = null;
      expect(remote.snapshot['notes']['records'], isEmpty);
      await a.sync(remote);
      expect(remote.snapshot['notes']['records'], hasLength(1));
      final other = sqlite3.open('${a.root.path}/library.sqlite');
      try {
        other.execute(
          'UPDATE reading_progress SET page_index=2, updated_at=? WHERE document_id=?',
          [DateTime.now().toUtc().toIso8601String(), 'a'],
        );
      } finally {
        other.dispose();
      }
      await a.sync(remote);
      expect(remote.snapshot['history'].single[1], 2);
      final online = WebComicStore(a.cloud.webPath);
      try {
        online.remember('test', 'work', 'e', 'label', 'episode', '1', 3);
      } finally {
        online.close();
      }
      await a.sync(remote);
      expect(remote.snapshot['web'], hasLength(1));
      final full = a.cloud.fullExchanges;
      await a.sync(remote);
      expect(a.cloud.fullExchanges, full);
      _hide(a, 'a');
      await expectLater(
        a.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'reason',
            'libraryPrivate',
          ),
        ),
      );
    },
  );

  test(
    'an interrupted cover queue retries independently of the snapshot',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      final file = File('${a.root.path}/metadata-covers/probe.png')
        ..createSync(recursive: true);
      file.writeAsBytesSync(img.encodePng(img.Image(width: 4, height: 4)));
      a.catalog.savePublicationCover(const PublicationId('volume-a'), file.uri);
      remote.coverError = 'unavailable';
      await expectLater(a.sync(remote), throwsA(isA<CloudApiException>()));
      expect(remote.assets, isEmpty);
      remote.coverError = null;
      await a.sync(remote);
      expect(a.cloud.fullExchanges, 1);
      expect(remote.writes, 1);
      expect(remote.revision, 1);
      await a.sync(remote);
      expect(remote.writes, 1);
      file.writeAsBytesSync(img.encodePng(img.Image(width: 5, height: 5)));
      await a.sync(remote);
      expect(remote.writes, 2);
      expect(remote.revision, 2);
    },
  );

  test('a single local note only re-encodes the notes section once', () async {
    final a = _Device(), remote = _Remote();
    a.add('a');
    await a.sync(remote);
    a.notes.save(_note('a'));
    await a.sync(remote);
    expect(a.cloud.lastEncodedSections, {'notes'});
    await a.sync(remote);
    expect(remote.snapshot['notes']['records'], hasLength(1));
    expect(remote.revision, 2);
    expect(a.cloud.fullExchanges, 1);
    expect(a.cloud.incrementalExchanges, 1);
  });

  test(
    'an edit during the first upload is newer than the committed settings',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      a.app.setTheme(ThemeMode.dark);
      remote.onWrite = () => a.app.setTheme(ThemeMode.light);
      await a.sync(remote);
      final baseline = a.cloud.syncedSettings;
      remote.onWrite = null;
      await a.sync(remote, previous: baseline);
      expect(a.app.value.theme, ThemeMode.light);
      expect(remote.revision, 2);
      expect(a.cloud.syncedSettings, isNot(baseline));
    },
  );

  test(
    'unavailable and incomplete page tables never generate guessed page proofs',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      a.notes.save(_note('a'));
      await a.sync(remote);
      addCloudBook(
        CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        'alias',
      );
      b.db.execute(
        "DELETE FROM document_pages WHERE document_id='alias' AND page_index=3",
      );
      await expectLater(
        b.sync(remote),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.code,
            'reason',
            'libraryConflict',
          ),
        ),
      );
      expect(b.notes.forDocument('alias'), isEmpty);
      b.db.execute("DELETE FROM document_pages WHERE document_id='alias'");
      await b.sync(remote);
      expect(b.notes.forPage('alias', 'alias-page-1'), isEmpty);
      expect(b.notes.forPage('alias', 'a-page-1'), hasLength(1));
      expect(remote.snapshot['extras']['pages'].single[1], 'a-page-1');
    },
  );

  test('account deletion excludes hidden notes on both devices', () async {
    final a = _Device(), b = _Device(), remote = _Remote();
    for (final device in [a, b]) {
      device.add('a');
      device.add('hidden');
      device.notes.save(_note('hidden'));
      device.notes.save(_note('a', id: 'public'));
      _hide(device, 'hidden');
    }
    a.notes.delete('shared');
    a.notes.delete('public');
    await a.sync(remote);
    final payload = jsonEncode(remote.snapshot);
    expect(payload, isNot(contains('shared')));
    expect(payload, isNot(contains('private-note-body')));
    await b.sync(remote);
    expect(b.notes.forDocument('hidden').single.id.value, 'shared');
    expect(b.notes.forDocument('a'), isEmpty);
    await a.sync(remote);
    expect(remote.snapshot['notes']['deleted'].single['id'], 'public');
  });

  test(
    'cover failure cannot erase the durable automatic settings baseline',
    () async {
      final a = _Device(),
          b = _Device(),
          remote = _Remote(),
          credentials = MemoryLogin();
      a.add('a');
      a.app.setTheme(ThemeMode.dark);
      final file = File('${a.root.path}/metadata-covers/test.png')
        ..createSync(recursive: true);
      file.writeAsBytesSync(img.encodePng(img.Image(width: 8, height: 8)));
      a.catalog.savePublicationCover(const PublicationId('volume-a'), file.uri);
      await a.sync(remote);
      remote.coverError = 'coverCapacity';
      final account = CloudAccount(
        api: remote,
        progress: CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        credentials: credentials,
      )..library = b.cloud;
      try {
        await account.signIn('reader', 'sample');
        await account.setAutoLibrary(true);
        expect(b.app.value.theme, ThemeMode.dark);
        expect(account.error, contains('封面'));
        expect(account.lastLibrarySync, isNotNull);
      } finally {
        account.dispose();
      }
      final baseline =
          jsonDecode(credentials.entries.values.single)['settingsDigest']
              as String;
      expect(baseline, b.cloud.syncedSettings);
      b.app.setTheme(ThemeMode.light);
      remote.coverError = null;
      final restored = CloudAccount(
        api: remote,
        progress: CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        credentials: credentials,
      )..library = b.cloud;
      try {
        await restored.restore();
        expect(restored.autoLibrary, isTrue);
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while ((restored.lastLibrarySync == null || restored.busy) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(restored.lastLibrarySync, isNotNull);
        expect(restored.error, isNull);
      } finally {
        restored.dispose();
      }
      expect(b.app.value.theme, ThemeMode.light);
      expect(b.cloud.covers.read(remote.assets.keys.single), isNotNull);
      await a.sync(remote);
      expect(a.app.value.theme, ThemeMode.light);
    },
  );

  test(
    'verified page bindings survive spreads, corrections, a mirror and a third import',
    () async {
      final a = _Device(),
          b = _Device(),
          c = _Device(),
          mirror = _Device(),
          remote = _Remote();
      a.add('a');
      for (final (device, id) in [(b, 'alias'), (c, 'third')]) {
        addCloudBook(
          CloudProgressStore(catalog: device.catalog, privacy: device.privacy),
          id,
        );
      }
      final region = NormalizedRect(.1, .2, .6, .7);
      a.notes.save(
        _note(
          'a',
          spread: AnnotationSpreadCapture(
            left: AnnotationSpreadPage(
              pageId: const PageId('a-page-1'),
              pageIndex: 1,
              region: region,
            ),
            right: AnnotationSpreadPage(
              pageId: const PageId('a-page-2'),
              pageIndex: 2,
              region: region,
            ),
          ),
        ),
      );
      final word = a.catalog.vocabulary.add(
        term: '花',
        documentId: 'a',
        pageId: 'a-page-1',
        pageIndex: 1,
      );
      TranslationOcrKey key(String doc) => TranslationOcrKey(
        documentId: DocumentId(doc),
        pageId: PageId('$doc-page-3'),
        pageDigest: 'c' * 64,
        region: NormalizedRect(0, 0, 1, 1),
        engineVersion: 'engine',
      );
      a.catalog.translations.saveOcr(key('a'), [
        TranslationBlock(id: 'box', text: '花', region: region, confidence: .95),
      ]);
      a.catalog.translations.editSource(key('a'), 'box', '花火');
      await a.sync(remote);
      await mirror.sync(remote);
      await b.sync(remote);
      final first = b.notes.forPage('alias', 'alias-page-1').single;
      expect(first.spread!.right.pageId.value, 'alias-page-2');
      expect(b.notes.forPage('alias', 'alias-page-2').single.id, first.id);
      expect(b.catalog.vocabulary.get(word.id)?.pageId, 'alias-page-1');
      expect(
        b.catalog.translations
            .savedCorrections(
              key('alias'),
              engine: const TranslationEngine(
                id: 'system',
                model: 'local',
                promptVersion: 'demo',
              ),
            )
            .single
            .effectiveSource,
        '花火',
      );
      b.notes.save(
        _note('alias', id: 'second', point: const NormalizedPoint(.3, .6)),
      );
      await b.sync(remote);
      await a.sync(remote);
      expect(a.notes.forPage('a', 'a-page-1'), hasLength(2));
      await c.sync(remote);
      expect(c.notes.forPage('third', 'third-page-1'), hasLength(2));
      expect(
        c.notes
            .forPage('third', 'third-page-2')
            .single
            .spread!
            .left
            .pageId
            .value,
        'third-page-1',
      );
      expect(
        c.notes
            .forPage('third', 'third-page-1')
            .where((n) => n.point != null)
            .single
            .point,
        const NormalizedPoint(.3, .6),
      );
      expect(c.cloud.notes.conflicts, isEmpty);
      final rev = remote.revision;
      for (final device in [b, c, a]) {
        await device.sync(remote);
      }
      expect(remote.revision, rev);
      b.notes.delete('second');
      await b.sync(remote);
      expect(remote.snapshot['notes']['deleted'].single['documentId'], 'a');
      await c.sync(remote);
      expect(c.notes.forPage('third', 'third-page-1'), hasLength(1));
    },
  );

  test('a mismatched page proof fails before merging', () async {
    final a = _Device(), b = _Device(), remote = _Remote();
    a.add('a');
    addCloudBook(
      CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
      'alias',
    );
    a.notes.save(_note('a'));
    await a.sync(remote);
    final bad = remote.snapshot;
    bad['extras']['pages'].single[3] = '0' * 64;
    remote.payload = base64Encode(gzip.encode(utf8.encode(jsonEncode(bad))));
    await expectLater(
      b.sync(remote),
      throwsA(
        isA<CloudApiException>().having(
          (e) => e.code,
          'code',
          'libraryConflict',
        ),
      ),
    );
    expect(b.notes.forDocument('alias'), isEmpty);
    expect(remote.revision, 1);
  });

  test(
    'a verified peer repairs legacy foreign page IDs without detaching images',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      addCloudBook(
        CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        'alias',
      );
      for (final id in ['text', 'attached']) {
        a.notes.save(_note('a', id: id));
        final old = Annotation.fromJson(
          _note('alias', id: id).toJson()..['pageId'] = 'a-page-1',
        );
        final state = a.notes.readForSync(old.id)!;
        expect(
          b.notes.saveFromSync(
            AnnotationSyncState(
              old,
              content: state.content,
              trash: state.trash,
            ),
            expected: null,
            expectedConflict: null,
          ),
          isTrue,
        );
        if (id == 'attached') {
          Directory(
            b.cloud.notes.attachments.managedPath(old),
          ).createSync(recursive: true);
        }
      }
      await a.sync(remote);
      await b.sync(remote);
      expect(b.notes.forPage('alias', 'alias-page-1').single.id.value, 'text');
      expect(b.notes.forPage('alias', 'a-page-1').single.id.value, 'attached');
      expect(b.notes.conflictForSync(_note('alias', id: 'text').id), isNull);
      expect(
        b.notes.conflictForSync(_note('alias', id: 'attached').id),
        isNotNull,
      );
    },
  );

  test(
    'independent CBZ imports can recrop a received selection from the local original',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      final bytes = ZipEncoder().encode(
        Archive()
          ..addFile(
            ArchiveFile.bytes(
              '001.png',
              img.encodePng(img.Image(width: 12, height: 12)),
            ),
          )
          ..addFile(
            ArchiveFile.bytes(
              '002.png',
              img.encodePng(img.Image(width: 40, height: 60)),
            ),
          ),
      );
      Future<LibraryEntry> importBook(_Device d) async {
        final file = File('${d.root.path}/sample.cbz')..writeAsBytesSync(bytes);
        final importer = LocalComicImporter(
          catalog: d.catalog,
          directory: '${d.root.path}/books',
        );
        return (await importer.importFile(file.path)).entry;
      }

      final first = await importBook(a), second = await importBook(b);
      final sourcePage = a.catalog.pagesForDocument(first.document.id)[1];
      final localPages = b.catalog.pagesForDocument(second.document.id);
      expect(sourcePage.id, isNot(localPages[1].id));
      expect(first.document.id, isNot(second.document.id));
      final note = Annotation(
        id: 'real-crop',
        documentId: first.document.id,
        publicationId: first.publication.id,
        pageId: sourcePage.id,
        pageIndex: 1,
        kind: AnnotationKind.region,
        region: NormalizedRect(.25, .25, .75, .75),
        coordinateSpaceVersion: 2,
        body: 'crop',
        tags: [],
        title: 'sample',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        source: AnnotationSourceSnapshot(
          seriesTitle: first.series.title,
          seriesId: first.series.id,
          publicationTitle: first.publication.title,
          fingerprint: first.document.fingerprint,
          format: 'cbz',
        ),
      );
      a.notes.save(note);
      await a.sync(remote);
      await b.sync(remote);
      final copy = b.notes.forPage(second.document.id, localPages[1].id).single;
      expect(copy.source?.seriesId, second.series.id);
      final attachments = b.cloud.notes.attachments;
      final previews = NoteThumbnails(
        (id) => CbzDocument.open(
          second.replica!.location,
          id: id,
          pageMap: localPages,
          expectedFingerprint: second.document.fingerprint,
        ),
        attachments: attachments,
      );
      try {
        await previews.repair(NoteGalleryItem(second, copy));
        final image = img.decodePng((await attachments.read(copy))!.bytes)!;
        expect((image.width, image.height), (20, 30));
      } finally {
        previews.dispose();
      }
      final rev = remote.revision;
      await a.sync(remote);
      await b.sync(remote);
      expect(remote.revision, rev);
    },
  );

  test('reversed local ordering does not cause new revisions', () async {
    final a = _Device(), b = _Device(), remote = _Remote();
    a.add('a');
    a.add('b');
    final store = CloudProgressStore(catalog: b.catalog, privacy: b.privacy);
    addCloudBook(store, 'z');
    addCloudBook(store, 'c', fingerprint: 'b' * 64);
    await a.sync(remote);
    await b.sync(remote);
    final rev = remote.revision;
    for (final device in [a, b, a, b]) {
      // Exercise the actual mapping on every turn even on an unchanged peer.
      device.catalog.updateProgress(
        device.catalog.readDocumentProgress().first.progress,
      );
      await device.sync(remote);
      expect(remote.revision, rev);
    }
  });

  test(
    'ambiguous fingerprints do not attach a note to either local copy',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      a.notes.save(_note('a'));
      final store = CloudProgressStore(catalog: b.catalog, privacy: b.privacy);
      addCloudBook(store, 'one');
      addCloudBook(store, 'two');
      await a.sync(remote);
      await b.sync(remote);
      expect(b.notes.forDocument('one'), isEmpty);
      expect(b.notes.forDocument('two'), isEmpty);
      expect(b.notes.forDocument('a'), hasLength(1));
    },
  );

  test('the 41st cover resumes without a second main snapshot', () async {
    final a = _Device(), remote = _Remote();
    for (var i = 1; i <= 41; i++) {
      a.add('book$i');
      final file = File('${a.root.path}/metadata-covers/$i.png')
        ..createSync(recursive: true);
      file.writeAsBytesSync(img.encodePng(img.Image(width: i, height: 4)));
      a.catalog.savePublicationCover(PublicationId('volume-book$i'), file.uri);
    }
    await expectLater(
      a.sync(remote),
      throwsA(
        isA<CloudApiException>().having(
          (e) => e.code,
          'reason',
          'coverCapacity',
        ),
      ),
    );
    expect(remote.writes, 40);
    await a.sync(remote);
    await a.sync(remote);
    expect(remote.writes, 41);
    expect(remote.assets, hasLength(41));
    expect(remote.revision, 1);
    expect(a.cloud.fullExchanges, 1);
  });

  test('independent imports converge even after alternating writers', () async {
    final a = _Device(), b = _Device(), remote = _Remote();
    a.add('a');
    addCloudBook(
      CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
      'alias',
    );
    await a.sync(remote);
    await b.sync(remote);
    final rev = remote.revision;
    for (final device in [a, b, a, b]) {
      await device.sync(remote);
      expect(remote.snapshot['books'].single['document']['id'], 'a');
      expect(remote.revision, rev);
    }
  });

  test(
    'official sync restores chapters, safe links, vocabulary, edits and disconnected accounts',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      final word = a.catalog.vocabulary.add(
        term: '花',
        documentId: 'a',
        pageId: 'a-page-1',
        pageIndex: 1,
      );
      final key = TranslationOcrKey(
        documentId: const DocumentId('a'),
        pageId: const PageId('a-page-1'),
        pageDigest: 'c' * 64,
        region: NormalizedRect(0, 0, 1, 1),
        engineVersion: 'private-engine',
      );
      a.catalog.translations.saveOcr(key, [
        TranslationBlock(
          id: 'box',
          text: '花',
          region: NormalizedRect(.1, .1, .5, .5),
          confidence: .9,
        ),
      ]);
      a.catalog.translations.editSource(key, 'box', '花火');
      a.catalog.translations.editTranslation(key, 'box', '烟花');
      a.catalog.mergeChapterDirectories([
        LibraryChapterDirectory(
          documentId: const DocumentId('a'),
          format: DocumentFormat.cbz,
          fingerprint: 'a' * 64,
          pageCount: 4,
          updatedAt: DateTime.utc(2026),
          chapters: [(title: 'Opening', pageIndex: 0)],
        ),
      ]);
      for (final url in [
        'https://example.org/book',
        'https://example.org/?token=private-token',
      ]) {
        a.db.execute('INSERT INTO series_related_links VALUES(?,?,?,?,?)', [
          'series-a',
          url.contains('?') ? 'private' : 'link',
          url,
          'bookmark',
          0,
        ]);
      }
      mergeSourceSyncConfigs(a.cloud.accounts!, [
        {
          'provider': 'baidu',
          'accountId': '1234',
          'authProfileId': 'development:fixture',
          'displayName': 'Drive',
        },
      ]);
      a.catalog.mergeRemoteReferences([
        const LibraryRemoteReference(
          documentId: 'a',
          provider: 'baidu',
          accountId: '1234',
          fileId: '789',
        ),
      ]);
      await a.sync(remote);
      final wire = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(wire, isNot(contains('private-token')));
      expect(wire, isNot(contains('private-engine')));
      expect(wire, isNot(contains('credentialRef')));
      await b.sync(remote);
      expect(b.catalog.vocabulary.get(word.id)?.term, '花');
      final correction = b.catalog.translations
          .savedCorrections(
            key,
            engine: const TranslationEngine(
              id: 'system',
              model: 'local',
              promptVersion: 'demo',
            ),
          )
          .single;
      expect(correction.effectiveSource, '花火');
      expect(correction.effectiveTranslation, '烟花');
      expect(
        b.catalog.exportChapterDirectories().single.chapters.single.title,
        'Opening',
      );
      expect(
        b.db.select('SELECT url FROM series_related_links').single['url'],
        'https://example.org/book',
      );
      expect(b.cloud.accounts!.all().single.accountId, '1234');
      expect(b.catalog.exportRemoteReferences().single.fileId, '789');
    },
  );

  test(
    'cover bytes travel separately while note attachments stay local and crop anchors survive',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      final file = File('${a.root.path}/metadata-covers/test.png')
        ..createSync(recursive: true);
      final png = img.encodePng(img.Image(width: 8, height: 8));
      file.writeAsBytesSync(png);
      a.catalog.savePublicationCover(const PublicationId('volume-a'), file.uri);
      final note = Annotation(
        id: 'selection',
        documentId: 'a',
        publicationId: 'volume-a',
        pageId: 'a-page-1',
        pageIndex: 1,
        kind: AnnotationKind.region,
        region: NormalizedRect(.1, .2, .6, .7),
        coordinateSpaceVersion: 2,
        title: 'crop',
        body: 'sample',
        tags: [],
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      a.notes.save(note);
      await a.cloud.notes.attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: img.encodePng(img.Image(width: 4, height: 4)),
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      await a.sync(remote);
      expect(remote.assets.values.single, png);
      final snapshot = jsonDecode(
        utf8.decode(gzip.decode(base64Decode(remote.payload))),
      );
      expect(
        NotesSyncManifest.fromJson(snapshot['notes']).assetDigests,
        isEmpty,
      );
      await b.sync(remote);
      expect(b.cloud.covers.read(remote.assets.keys.single), png);
      final copy = b.notes.readAllForSync().single.note;
      expect(copy.region, note.region);
      expect(await b.cloud.notes.attachments.read(copy), isNull);
      expect(await a.cloud.notes.attachments.read(note), isNotNull);
      final rendered = await cropAnnotationImage(
        copy,
        ResolvedAnnotationImage(
          quality: AnnotationImageQuality.original,
          bytes: png,
        ),
      );
      expect(img.decodePng(rendered)!.width, lessThan(8));
      expect(remote.writes, 1);
      a.catalog.savePublicationCover(const PublicationId('volume-a'), null);
      await a.sync(remote);
      expect(remote.assets, isEmpty);
    },
  );

  test(
    'automatic settings follow remote updates and publish new local edits',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      a.app.setTheme(ThemeMode.dark);
      await a.sync(remote);
      await b.sync(remote);
      expect(b.app.value.theme, ThemeMode.dark);
      a.app.setTheme(ThemeMode.light);
      await a.sync(remote, previous: a.cloud.syncedSettings);
      await b.sync(remote, previous: b.cloud.syncedSettings);
      expect(b.app.value.theme, ThemeMode.light);
      b.app.setTheme(ThemeMode.dark);
      await b.sync(remote, previous: b.cloud.syncedSettings);
      await a.sync(remote, previous: a.cloud.syncedSettings);
      expect(a.app.value.theme, ThemeMode.dark);
    },
  );
  test(
    'large V2 catalogs split safely, retry a corrupt tail and accept reordered peers',
    () async {
      final a = _initialCatalog(),
          b = _Device(persistent: true),
          remote = _Remote();
      const tricky = r'绘本🎐 ],"removed":[ ],"organization":[ 反斜线\';
      final title = tricky * 12;
      a.db.execute("UPDATE publications SET title=? WHERE id LIKE 'vol%'", [
        title,
      ]);
      await a.sync(remote);
      final original = remote.payload;
      final text = utf8.decode(gzip.decode(base64Decode(original)));
      expect(text.length, greaterThan(256 * 1024));
      String pack(String json) => base64Encode(gzip.encode(utf8.encode(json)));
      remote.payload = pack(text.replaceFirst('],"remarks":', ',],"remarks":'));
      await expectLater(b.sync(remote), throwsFormatException);
      expect(b.db.select('SELECT 1 FROM documents'), isEmpty);
      expect(b.cloud.stagedImports, 0);
      remote.payload = original;
      await b.sync(remote);
      expect(
        b.db
            .select("SELECT title FROM publications WHERE id='vol259'")
            .single['title'],
        title,
      );
      expect(remote.payload, original);
      final map = remote.snapshot;
      for (final after in ['books', 'organization']) {
        final peer = _Device(persistent: true);
        final reordered = pack(
          jsonEncode({
            for (final entry in map.entries)
              if (entry.key != 'history') ...{
                entry.key: entry.value,
                if (entry.key == after) 'history': map['history'],
              },
          }),
        );
        remote.payload = reordered;
        await peer.sync(remote);
        expect(remote.payload, reordered);
        expect(
          peer.db
              .select("SELECT title FROM publications WHERE id='vol259'")
              .single['title'],
          title,
        );
        expect(peer.db.select('PRAGMA foreign_key_check'), isEmpty);
      }
    },
  );

  test('oversized decompressed data cannot replace either copy', () async {
    final a = _Device(), remote = _Remote();
    a.add('a');
    remote.payload = base64Encode(gzip.encode(List<int>.filled(16777217, 32)));
    await expectLater(a.sync(remote), throwsA(isA<CloudApiException>()));
    expect(remote.revision, 0);
    expect(a.catalog.readDocumentProgress(), hasLength(1));
  });
  test(
    'a peer removal retires a mirror without deleting a local import',
    () async {
      final a = _Device(), b = _Device(), c = _Device(), remote = _Remote();
      a.add('a');
      c.add('a');
      await a.sync(remote);
      await b.sync(remote);
      a.catalog.permanentlyDeleteLibraryDocument(const DocumentId('a'));
      await a.sync(remote);
      await b.sync(remote);
      expect(b.catalog.exportLibraryEntries(includeSynced: true), isEmpty);
      await c.sync(remote);
      expect(c.catalog.exportLibraryEntries(includeSynced: true), hasLength(1));
    },
  );
  test(
    'a separately imported identical edition keeps both progress and text',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      addCloudBook(
        CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        'alias',
      );
      a.notes.save(
        Annotation(
          id: 'note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          documentId: 'a',
          publicationId: 'volume-a',
          pageId: 'a-page-1',
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          coordinateSpaceVersion: 2,
          title: 'title',
          body: 'keep-me',
          tags: ['tag'],
        ),
      );
      await a.sync(remote);
      await b.sync(remote);
      expect(b.catalog.readDocumentProgress().single.progress.pageIndex, 1);
      expect(b.notes.forPage('alias', 'alias-page-1').single.body, 'keep-me');
      expect(
        remote.snapshot['notes']['records'].single['note']['pageId'],
        'a-page-1',
      );
    },
  );
  test(
    'local book removal does not resurrect the book or block other books',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      await a.sync(remote);
      a.catalog.permanentlyDeleteLibraryDocument(const DocumentId('a'));
      a.add('other');
      await a.sync(remote);
      expect(
        a.catalog
            .exportLibraryEntries(includeSynced: true)
            .single
            .document
            .id
            .value,
        'other',
      );
    },
  );
  test(
    'two empty devices exchange metadata, text, reading sessions, favorites and preferences without assets',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      const id = SeriesId('series-a');
      final target = ReviewTarget.series(id);
      final memo = LibraryRemarkTarget.series(id);
      a.catalog
        ..saveShelf(
          Shelf(id: const ShelfId('s'), title: 'Shelf'),
          initialSeries: id,
        )
        ..setWantToRead(id, true)
        ..saveRemark(memo, 'remark');
      a.stores.personalReviews.save(
        target,
        rating: 7,
        comment: 'review',
        expectedRevision: 0,
      );
      final now = DateTime.utc(2026, 1, 1, 12);
      a.stores.readingStatistics.save(
        ReadingTimeSession(
          id: 'reading',
          localDay: '2026-01-01',
          target: const ReadingActivityTarget(
            documentId: 'a',
            publicationId: 'volume-a',
            seriesId: 'series-a',
            documentTitle: 'volume',
            seriesTitle: 'series',
          ),
          startedAt: now,
          updatedAt: now.add(const Duration(minutes: 1)),
          elapsedMilliseconds: 60000,
        ),
      );
      for (final kind in [AnnotationKind.bookmark, AnnotationKind.pageNote]) {
        a.notes.save(
          Annotation(
            id: kind.name,
            documentId: 'a',
            publicationId: 'volume-a',
            pageId: 'page',
            pageIndex: 1,
            kind: kind,
            coordinateSpaceVersion: 2,
            title: 'title',
            body: 'text',
            tags: ['tag'],
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      a.reader.save(id.value, const ReaderPreferences(brightness: .8));
      a.app.setTheme(ThemeMode.dark);
      final online = WebComicStore(a.cloud.webPath);
      const work = WebFavorite(
        source: 'test',
        sourceName: 'source',
        comic: 'work',
        title: 'online',
      );
      try {
        online.favorites.save(work);
        online.remember(
          'test',
          'work',
          'episode',
          'title',
          'chapter',
          '1',
          5,
          chapterUrl: Uri.parse('https://example.invalid/?secret=123'),
        );
      } finally {
        online.close();
      }
      await a.sync(remote);
      final snapshot = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(snapshot, isNot(contains('/private/')));
      expect(snapshot, isNot(contains('secret=123')));
      await b.sync(remote);
      expect(
        b.reader.accountOverrides({id.value}),
        a.reader.accountOverrides({id.value}),
      );
      expect(b.catalog.shelves.single.title, 'Shelf');
      expect(b.catalog.wantToReadSeriesIds, contains(id));
      expect(b.catalog.remarkFor(memo), 'remark');
      expect(b.catalog.readDocumentProgress().single.progress.pageIndex, 1);
      expect(b.stores.personalReviews.get(target)?.comment, 'review');
      expect(b.stores.readingStatistics.totalMilliseconds(), 60000);
      expect(
        b.notes.readAllForSync().map((s) => s.note.tags),
        everyElement(['tag']),
      );
      expect(b.notes.readAllForSync(), hasLength(2));
      expect(b.app.value.theme, ThemeMode.dark);
      final mirror = WebComicStore(b.cloud.webPath);
      try {
        expect(mirror.favorites.contains(work), isTrue);
        expect(mirror.history().single.page, 5);
        mirror.favorites.remove(work);
      } finally {
        mirror.close();
      }
      b.app.setTheme(ThemeMode.light);
      await b.sync(remote, local: true);
      await a.sync(remote);
      expect(a.app.value.theme, ThemeMode.light);
      final other = WebComicStore(a.cloud.webPath);
      try {
        expect(other.favorites.contains(work), isFalse);
      } finally {
        other.close();
      }
      final revision = remote.revision;
      await a.sync(remote);
      expect(remote.revision, revision);
      expect(a.stores.readingStatistics.totalMilliseconds(), 60000);
    },
  );
  test(
    'private books, remarks, ratings and unrelated records are excluded',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      a.add('hidden');
      const id = SeriesId('series-hidden');
      a.catalog.saveRemark(LibraryRemarkTarget.series(id), 'invisible');
      a.stores.personalReviews.save(
        ReviewTarget.series(id),
        rating: 8,
        comment: 'invisible',
        expectedRevision: 0,
      );
      a.privacy
        ..saveCredentials(
          pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
          recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
        )
        ..setHidden(id, true);
      await a.sync(remote);
      final snapshot = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(snapshot, isNot(contains('hidden')));
      expect(snapshot, isNot(contains('invisible')));
      expect(snapshot, contains('series-a'));
      remote.payload = base64Encode(gzip.encode(utf8.encode('{}')));
      await expectLater(a.sync(remote), throwsFormatException);
      expect(remote.revision, 1);
    },
  );
}
