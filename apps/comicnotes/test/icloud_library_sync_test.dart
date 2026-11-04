import 'dart:convert';

import 'package:comicnotes/features/sync/reading_progress_sync.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

// Version 1 also shipped with optional catalog records and permanent deletions.
// This fixture intentionally omits nullable fields from the library row.
const _legacyLibrary = '''
{
  "version": 1,
  "progress": [
    ["cbz", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
     5, 4, true, "2026-01-05T00:00:00.000Z"]
  ],
  "library": [
    {
      "series": {
        "id": "legacy-series", "title": "旧版书库",
        "createdAt": "2026-01-01T00:00:00.000Z",
        "updatedAt": "2026-01-01T00:00:00.000Z"
      },
      "publication": {
        "id": "legacy-volume", "title": "第 1 卷", "type": "volume", "sortOrder": 0
      },
      "document": {
        "id": "legacy-book", "format": "cbz", "pageCount": 5,
        "fingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "createdAt": "2026-01-01T00:00:00.000Z",
        "updatedAt": "2026-01-01T00:00:00.000Z"
      },
      "editionIsManual": false,
      "locations": ["/Users/legacy/漫画/第 1 卷.cbz"]
    }
  ],
  "libraryDeleted": ["legacy-deleted"]
}
''';

void main() {
  test(
    'catalog opt-in publishes locations and restores progress on a fresh Mac',
    () async {
      final files = <String, String>{};
      final a = _Mac('a', files);
      final b = _Mac('b', files);
      const path = '/Users/a/漫画/第一册.cbz';
      final first = _importBook(a.catalog, 'first', path, 'a' * 64);
      _read(a.catalog, first, 2);

      await a.controller.chooseFolder();
      final legacy = jsonDecode(files['a']!) as Map<String, Object?>;
      expect(legacy['version'], 1);
      expect(legacy['library'], isNull);
      expect(legacy['progress'], isNotEmpty);
      expect(files['a'], isNot(contains(path)));

      await b.controller.chooseFolder();
      await b.controller.setLibrarySyncEnabled(true);
      expect(b.catalog.entries, isEmpty);

      await b.controller.setLibrarySyncEnabled(false);
      await a.controller.setLibrarySyncEnabled(true);
      expect(files['a'], contains(path));
      expect(files['a'], isNot(contains('https://example.invalid')));
      await b.controller.syncNow();
      expect(b.catalog.entries, isEmpty);
      await b.controller.setLibrarySyncEnabled(true);
      final synced = b.catalog.entries.single;
      expect(synced.document.id, first);
      expect(synced.isSyncedOnly, isTrue);
      expect(synced.replica, isNull);
      expect(synced.originLocations, contains(path));
      expect(synced.progress?.pageIndex, 2);
      expect(b.controller.revision, 1);

      await b.controller.syncNow();
      expect(b.catalog.entries, hasLength(1));
      expect(b.controller.revision, 1);

      await a.controller.setLibrarySyncEnabled(false);
      const hiddenPath = '/Users/a/漫画/第二册.cbz';
      _importBook(a.catalog, 'second', hiddenPath, 'b' * 64);
      _read(a.catalog, first, 3);
      await a.controller.syncNow();
      await b.controller.syncNow();
      expect(files['a'], contains(path));
      expect(files['a'], isNot(contains(hiddenPath)));
      expect(b.catalog.entries.single.progress?.pageIndex, 3);
    },
  );

  test(
    'enabling the catalog for one folder does not enable it for another',
    () async {
      final mac = _Mac('a', {});
      await mac.controller.chooseFolder();
      await mac.controller.setLibrarySyncEnabled(true);
      expect(mac.controller.librarySyncEnabled, isTrue);
      await mac.controller.restore();
      expect(mac.controller.librarySyncEnabled, isTrue);
      await mac.controller.chooseFolder();
      expect(mac.controller.librarySyncEnabled, isFalse);
      await mac.controller.restore();
      expect(mac.controller.librarySyncEnabled, isFalse);
    },
  );

  test(
    'an uploaded copy arrives later without sharing the source ID',
    () async {
      final files = <String, String>{};
      final a = _Mac('a', files);
      final b = _Mac('b', files);
      final book = _importBook(
        a.catalog,
        'first',
        '/Users/a/first.cbz',
        'a' * 64,
      );
      for (final mac in [a, b]) {
        await mac.controller.chooseFolder();
        await mac.controller.setLibrarySyncEnabled(true);
      }
      expect(b.catalog.entries.single.baiduUpload, isNull);

      final link = BaiduUploadedReplica(accountKey: 'f' * 64, fsid: '12345678');
      expect(a.catalog.recordBaiduUpload(book, link), isTrue);
      a.catalog.reconcileBaiduUploads({
        link.accountKey: const SourceId('source-A-only'),
      });
      await a.controller.syncNow();
      expect(files['a'], isNot(contains('source-A-only')));
      expect(files['a'], isNot(contains('access_token')));
      await b.controller.syncNow();
      expect(b.catalog.entries.single.baiduUpload, link);
      expect(b.catalog.entries.single.replica, isNull);

      final accounts = {link.accountKey: const SourceId('source-B')};
      expect(b.catalog.reconcileBaiduUploads(accounts), 1);
      final synced = b.catalog.entries.single;
      expect(synced.document.id, book);
      expect(synced.isSyncedOnly, isFalse);
      expect(synced.replica?.sourceId, const SourceId('source-B'));
      expect(synced.replica?.locator.value, 'file:12345678');
    },
  );

  test('a permanent deletion wins over catalog and progress replay', () async {
    final files = <String, String>{};
    final a = _Mac('a', files);
    final b = _Mac('b', files);
    final book = _importBook(a.catalog, 'first', '/Users/a/第一册.cbz', 'a' * 64);
    _read(a.catalog, book, 2);
    for (final mac in [a, b]) {
      await mac.controller.chooseFolder();
      await mac.controller.setLibrarySyncEnabled(true);
    }
    expect(b.catalog.entries.single.document.id, book);
    final stale = files['a']!;

    b.catalog.permanentlyDeleteLibraryDocument(book);
    await b.controller.syncNow();
    final deletion = jsonDecode(files['b']!) as Map<String, Object?>;
    expect(deletion['libraryDeleted'], contains(book.value));
    expect(b.catalog.entries, isEmpty);
    expect(b.controller.error, isNull);
    await b.controller.setLibrarySyncEnabled(false);
    await b.controller.syncNow();
    expect(files['b'], contains('"libraryDeleted":["first"]'));

    files['late-peer'] = stale;
    await a.controller.syncNow();
    expect(a.catalog.entries, isEmpty);
    expect(a.controller.error, isNull);
    final fresh = _Mac('fresh', files);
    await fresh.controller.chooseFolder();
    await fresh.controller.setLibrarySyncEnabled(true);
    expect(fresh.catalog.entries, isEmpty);
    expect(fresh.controller.error, isNull);
  });

  test(
    'migrates a frozen catalog and deletions without writing to iCloud',
    () async {
      final files = {'peer': _legacyLibrary};
      final mac = _Mac('a', files);
      final deleted = _importBook(
        mac.catalog,
        'legacy-deleted',
        '/Users/a/deleted.cbz',
        'b' * 64,
      );
      mac.controller.setNutstoreActive(true);
      await mac.controller.chooseFolder();
      expect(mac.catalog.entries.single.document.id, deleted);

      await mac.controller.setLibrarySyncEnabled(true);
      final entry = mac.catalog.entries.single;
      expect(entry.document.id, const DocumentId('legacy-book'));
      expect(entry.document.title, '第 1 卷');
      expect(entry.series.author, isNull);
      expect(entry.publication.releaseDate, isNull);
      expect(entry.isSyncedOnly, isTrue);
      expect(entry.originLocations, ['/Users/legacy/漫画/第 1 卷.cbz']);
      expect(entry.progress?.pageIndex, 4);
      expect(entry.progress?.completed, isTrue);
      expect(mac.catalog.exportLibraryDeletions(), [deleted]);
      expect(files, {'peer': _legacyLibrary});
    },
  );

  test(
    'rejects a peer snapshot as a whole when any section is invalid',
    () async {
      final malformed = {
        'future version': _legacyLibrary.replaceFirst(
          '"version": 1',
          '"version": 2',
        ),
        'future section': _legacyLibrary.replaceFirst(
          '"version": 1',
          '"version": 1, "extra": []',
        ),
        'malformed tombstone after a valid one': _legacyLibrary.replaceFirst(
          '["legacy-deleted"]',
          '["legacy-deleted", 42]',
        ),
        'catalog entry conflicts with its tombstone': _legacyLibrary
            .replaceFirst(
              '["legacy-deleted"]',
              '["legacy-deleted", "legacy-book"]',
            ),
        'malformed catalog entry': _legacyLibrary.replaceFirst(
          '"pageCount": 5',
          '"pageCount": "5"',
        ),
        'unknown nested document field': _legacyLibrary.replaceFirst(
          '"id": "legacy-book"',
          '"id": "legacy-book", "futureDocumentField": true',
        ),
      };
      final files = <String, String>{};
      final mac = _Mac('a', files);
      final existing = _importBook(
        mac.catalog,
        'legacy-deleted',
        '/Users/a/local.cbz',
        'a' * 64,
      );
      _read(mac.catalog, existing, 1);
      mac.controller.setNutstoreActive(true);
      await mac.controller.chooseFolder();

      // A malformed catalog invalidates progress even while catalog sync is off.
      for (final enabled in [false, true]) {
        await mac.controller.setLibrarySyncEnabled(enabled);
        for (final invalid in malformed.entries) {
          files['peer'] = invalid.value;
          expect(
            () => decodeReadingSyncSnapshot(invalid.value),
            throwsFormatException,
            reason: invalid.key,
          );
          await mac.controller.syncNow();
          expect(mac.controller.error, contains('已跳过'), reason: invalid.key);
          final entry = mac.catalog.entries.single;
          expect(entry.document.id, existing, reason: invalid.key);
          expect(entry.progress?.pageIndex, 1, reason: invalid.key);
          expect(
            mac.catalog.exportLibraryDeletions(),
            isEmpty,
            reason: invalid.key,
          );
          expect(files['a'], isNull, reason: invalid.key);
        }
      }
    },
  );

  test('leaves an unreadable own snapshot byte for byte intact', () async {
    final files = <String, String>{};
    final mac = _Mac('a', files);
    final existing = _importBook(
      mac.catalog,
      'local',
      '/Users/a/local.cbz',
      'b' * 64,
    );
    await mac.controller.chooseFolder();
    _read(mac.catalog, existing, 1);
    final unreadable = [
      _legacyLibrary.replaceFirst('"version": 1', '"version": 2'),
      _legacyLibrary.replaceFirst('"version": 1', '"version": 1, "extra": []'),
      _legacyLibrary.replaceFirst(
        '"id": "legacy-book"',
        '"id": "legacy-book", "futureDocumentField": true',
      ),
      _legacyLibrary.replaceFirst(
        '["legacy-deleted"]',
        '["legacy-deleted", false]',
      ),
    ];
    for (final original in unreadable) {
      files['a'] = original;
      await mac.controller.syncNow();
      expect(mac.controller.error, contains('这台 Mac 的同步文件无法读取'));
      expect(files['a'], original);
      expect(mac.catalog.entries.single.document.id, existing);
      expect(mac.catalog.exportLibraryDeletions(), isEmpty);
    }
  });

  test(
    'preserves published optional sections while library sync is off',
    () async {
      final original = _legacyLibrary.replaceFirst(
        '["legacy-deleted"]',
        'null',
      );
      final files = {'a': original};
      final mac = _Mac('a', files);
      final book = _importBook(
        mac.catalog,
        'local',
        '/Users/a/local.cbz',
        'b' * 64,
      );
      _read(mac.catalog, book, 1);
      await mac.controller.chooseFolder();

      final before = jsonDecode(original) as Map<String, Object?>;
      final after = jsonDecode(files['a']!) as Map<String, Object?>;
      expect(after['library'], before['library']);
      expect(after.containsKey('libraryDeleted'), isTrue);
      expect(after['libraryDeleted'], isNull);
      expect(after['progress'], hasLength(2));
      expect(mac.controller.error, isNull);
    },
  );
  test('keeps its published catalog after a local database rebuild', () async {
    final files = {'a': _legacyLibrary};
    final mac = _Mac('a', files);
    await mac.controller.chooseFolder();
    await mac.controller.setLibrarySyncEnabled(true);

    final restored = mac.catalog.entries.single;
    expect(restored.isSyncedOnly, isTrue);
    expect(mac.catalog.exportLibraryEntries(), isEmpty);
    final snapshot = decodeReadingSyncSnapshot(files['a']!);
    expect(snapshot.library, hasLength(1));
    expect(files['a'], contains('/Users/legacy/漫画/第 1 卷.cbz'));
    expect(mac.controller.error, isNull);
  });

  test('does not republish own catalog history for a deleted alias', () async {
    final files = {'a': _legacyLibrary};
    final mac = _Mac('a', files);
    final local = _importBook(
      mac.catalog,
      'local',
      '/Users/a/local.cbz',
      'a' * 64,
    );
    await mac.controller.chooseFolder();
    await mac.controller.setLibrarySyncEnabled(true);
    expect(mac.catalog.entries.single.document.id, local);
    expect(files['a'], contains('legacy-book'));

    mac.catalog.permanentlyDeleteLibraryDocument(local);
    await mac.controller.syncNow();
    final snapshot = decodeReadingSyncSnapshot(files['a']!);
    expect(snapshot.library, isEmpty);
    expect(
      snapshot.libraryDeleted,
      containsAll([local, const DocumentId('legacy-book')]),
    );
    expect(mac.catalog.entries, isEmpty);
    expect(mac.controller.error, isNull);
  });
}

class _Mac {
  _Mac(String id, Map<String, String> files) {
    controller = ReadingProgressSyncController(
      catalog: catalog,
      transport: _Folder(id, files),
    );
    addTearDown(() {
      controller.dispose();
      catalog.close();
    });
  }

  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  late final ReadingProgressSyncController controller;
}

class _Folder implements ReadingProgressSyncTransport, LibrarySyncPreferences {
  _Folder(this.device, this.files);
  final String device;
  final Map<String, String> files;
  bool configured = false;
  bool libraryEnabled = false;

  @override
  bool get supported => true;

  @override
  Future<String?> folderName() async => configured ? '漫笺同步' : null;

  @override
  Future<String?> chooseFolder() async {
    configured = true;
    libraryEnabled = false;
    return folderName();
  }

  @override
  Future<void> disable() async {
    configured = false;
    libraryEnabled = false;
  }

  @override
  Future<ProgressSyncSnapshots> readSnapshots() async => ProgressSyncSnapshots(
    ownSnapshot: files[device],
    peers: [
      for (final entry in files.entries)
        if (entry.key != device) entry.value,
    ],
  );

  @override
  Future<void> writeSnapshot(String snapshot) async => files[device] = snapshot;

  @override
  Future<bool> readLibrarySyncEnabled() async => libraryEnabled;

  @override
  Future<void> writeLibrarySyncEnabled(bool enabled) async =>
      libraryEnabled = enabled;
}

DocumentId _importBook(
  SqliteLibraryCatalog catalog,
  String id,
  String path,
  String fingerprint,
) {
  final document = DocumentId(id);
  final series = Series(id: SeriesId('$id-series'), title: '测试漫画');
  catalog.add(
    LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId('$id-volume'),
        seriesId: series.id,
        title: '第 1 卷',
      ),
      document: Document(
        id: document,
        format: DocumentFormat.cbz,
        pageCount: 5,
        fingerprint: fingerprint,
      ),
      replica: DocumentReplica(
        id: DocumentReplicaId('$id-replica'),
        documentId: document,
        sourceId: const SourceId('local'),
        location: '/private/app-data/$id.cbz',
        kind: DocumentReplicaKind.managedLocal,
      ),
      originLocations: [
        path,
        'https://example.invalid/download?access_token=private',
      ],
    ),
  );
  return document;
}

void _read(SqliteLibraryCatalog catalog, DocumentId id, int page) {
  catalog.updateProgress(
    DocumentProgress(
      documentId: id,
      pageIndex: page,
      updatedAt: DateTime.utc(2026, 1, page),
    ),
  );
}
