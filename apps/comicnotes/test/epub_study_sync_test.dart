import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/reading_progress_sync.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _document = 'original-epub';
final _fingerprint = 'epub-text-v1:${'a' * 64}';
final _otherFingerprint = 'epub-text-v1:${'b' * 64}';
const _location = EpubReaderLocation(
  cfi: 'epubcfi(/6/2[first]!/4/2/1:24)',
  href: 'OPS/first.xhtml',
  spineIndex: 0,
  page: 2,
  pageCount: 8,
);
final _when = DateTime.utc(2026, 11, 19);

void main() {
  EpubStudySyncData device({
    EpubReaderStateStore? epub,
    LightNovelStore? notes,
  }) {
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    final lightNovels = notes ?? LightNovelStore(clock: () => _when);
    final result = EpubStudySyncData(
      epub: epub ?? EpubReaderStateStore(clock: () => _when),
      lightNovels: lightNovels,
      catalog: catalog,
    );
    addTearDown(() {
      result.dispose();
      lightNovels.dispose();
      catalog.close();
    });
    return result;
  }

  LightNovelTextNote note(EpubStudySyncData data) {
    data.lightNovels.install();
    return data.lightNovels.addNote(
      seriesId: const SeriesId('series'),
      publicationId: const PublicationId('volume'),
      anchor: LightNovelTextAnchor(
        documentId: const DocumentId(_document),
        fingerprint: _fingerprint,
        cfi: _location.cfi,
        href: _location.href,
        quote: '原文摘录',
        chapterTitle: '第一章',
      ),
      kind: LightNovelNoteKind.excerpt,
      body: '本机批注',
    );
  }

  void exchange(EpubStudySyncData from, EpubStudySyncData into) =>
      into.merge(EpubStudySyncData.decode(from.encode()));

  test(
    'round-trips exact CFI, bookmarks and text notes without settings or module activation',
    () {
      final a = device();
      final b = device();
      a.epub.saveSettings(
        a.epub.settings.copyWith(fontSize: 32, theme: 'dark'),
      );
      a.epub.saveLocation(_document, _fingerprint, _location);
      final bookmark = a.epub.addBookmark(
        _document,
        _fingerprint,
        location: _location,
        title: '伏笔',
      );
      final textNote = note(a);
      exchange(a, b);
      expect(b.epub.locationFor(_document, _fingerprint), _location);
      expect(
        b.epub.bookmarksFor(_document, _fingerprint).single.id,
        bookmark.id,
      );
      expect(b.lightNovels.noteFor(textNote.id)!.body, '本机批注');
      expect(b.lightNovels.installed, isFalse);
      expect(b.epub.settings, const EpubReaderSettings());
      expect(b.lightNovels.seriesIds, isEmpty);
      expect(a.encode(), b.encode());
      expect(b.merge(EpubStudySyncData.decode(a.encode())), isFalse);
      final wire = jsonDecode(a.encode()) as Map;
      expect(wire.keys.toSet(), {'format', 'version', 'records'});
      expect(a.encode(), isNot(contains('deviceId')));
      expect(jsonDecode(encodeReadingSyncSnapshot({})), {
        'version': 1,
        'progress': [],
      });
      expect(
        decodeReadingSyncSnapshot(encodeReadingSyncSnapshot({})).progress,
        isEmpty,
      );
    },
  );

  test(
    'missing books retain pending data and neither titles nor wrong revisions restore it',
    () {
      final a = device();
      final b = device();
      a.epub.saveLocation(_document, _fingerprint, _location);
      a.epub.addBookmark(_document, _fingerprint, location: _location);
      exchange(a, b);
      expect(b.catalog.entries, isEmpty);
      expect(
        b.epub.locationFor('same-title-different-file', _fingerprint),
        isNull,
      );
      expect(b.epub.locationFor(_document, _otherFingerprint), isNull);
      expect(b.epub.bookmarksFor(_document, _otherFingerprint), isEmpty);
      final restarted = device(
        epub: EpubReaderStateStore(json: b.epub.toJson()),
      );
      expect(restarted.epub.locationFor(_document, _fingerprint), _location);
      expect(restarted.epub.bookmarksFor(_document, _fingerprint).length, 1);
    },
  );

  test(
    'old sidecars cannot resurrect deleted bookmarks or notes after restart',
    () {
      final a = device();
      final b = device();
      final bookmark = a.epub.addBookmark(
        _document,
        _fingerprint,
        location: _location,
      );
      final textNote = note(a);
      final stale = a.encode();
      exchange(a, b);
      a.epub.removeBookmark(_document, _fingerprint, bookmark.id);
      a.lightNovels.removeNote(textNote.id);
      exchange(a, b);
      final restored = device(
        epub: EpubReaderStateStore(json: b.epub.toJson()),
        notes: LightNovelStore(json: b.lightNovels.toJson()),
      );
      restored.merge(EpubStudySyncData.decode(stale));
      expect(restored.epub.bookmarksFor(_document, _fingerprint), isEmpty);
      expect(restored.lightNovels.notes(), isEmpty);
      expect(restored.conflicts, isEmpty);
      expect(restored.encode(), a.encode());
    },
  );

  test(
    'concurrent note edits survive and explicit resolution dominates stale peers',
    () {
      final a = device();
      final b = device();
      final textNote = note(a);
      exchange(a, b);
      b.lightNovels.install();
      a.lightNovels.updateNote(textNote.id, body: 'Mac 批注');
      b.lightNovels.updateNote(textNote.id, body: 'iPad 批注');
      final aOffline = a.encode(), bOffline = b.encode();
      a.merge(EpubStudySyncData.decode(bOffline));
      b.merge(EpubStudySyncData.decode(aOffline));
      expect(a.encode(), b.encode());
      expect(a.conflicts.single.map((row) => row.value!['body']).toSet(), {
        'Mac 批注',
        'iPad 批注',
      });
      final selected = a.conflicts.single.firstWhere(
        (row) => row.value!['body'] == 'Mac 批注',
      );
      a.resolve(selected);
      exchange(a, b);
      expect(b.conflicts, isEmpty);
      expect(b.lightNovels.noteFor(textNote.id)!.body, 'Mac 批注');
      b.merge(EpubStudySyncData.decode(bOffline));
      expect(b.conflicts, isEmpty);
      expect(b.lightNovels.noteFor(textNote.id)!.body, 'Mac 批注');
    },
  );

  test(
    'concurrent delete and edit keeps deletion visible until deliberate recovery',
    () {
      final a = device();
      final b = device();
      final textNote = note(a);
      exchange(a, b);
      b.lightNovels.install();
      a.lightNovels.removeNote(textNote.id);
      b.lightNovels.updateNote(textNote.id, body: '离线编辑仍应保留');
      exchange(b, a);
      exchange(a, b);
      expect(a.lightNovels.noteFor(textNote.id), isNull);
      expect(b.lightNovels.noteFor(textNote.id), isNull);
      expect(a.conflicts.single.length, 2);
      a.resolve(a.conflicts.single.firstWhere((row) => !row.deleted));
      exchange(a, b);
      expect(b.lightNovels.noteFor(textNote.id)!.body, '离线编辑仍应保留');
      expect(b.conflicts, isEmpty);
    },
  );

  test(
    'concurrent bookmark rename keeps both titles and can choose either',
    () {
      final a = device();
      final b = device();
      final mark = a.epub.addBookmark(
        _document,
        _fingerprint,
        location: _location,
        title: '最初',
      );
      exchange(a, b);
      a.epub.renameBookmark(_document, _fingerprint, mark.id, '本机标题');
      b.epub.renameBookmark(_document, _fingerprint, mark.id, '另一设备标题');
      exchange(b, a);
      expect(a.conflicts.single.length, 2);
      a.resolve(
        a.conflicts.single.firstWhere((row) => row.value!['title'] == '本机标题'),
      );
      exchange(a, b);
      expect(b.epub.bookmarksFor(_document, _fingerprint).single.title, '本机标题');
      expect(b.conflicts, isEmpty);
    },
  );

  test(
    'corrupt or newer local revision metadata blocks uploads and ordinary writes',
    () {
      final initial = EpubReaderStateStore()
        ..saveLocation(_document, _fingerprint, _location);
      final badEpub = EpubReaderStateStore(
        json: {
          ...initial.toJson(),
          'readingSync': {'version': 2},
        },
      );
      final a = device(epub: badEpub);
      expect(a.epub.locationFor(_document, _fingerprint), _location);
      expect(a.encode, throwsStateError);
      expect(
        () => badEpub.addBookmark(_document, _fingerprint, location: _location),
        throwsStateError,
      );
      expect(badEpub.toJson()['readingSync'], {'version': 2});
      final b = device();
      note(b);
      final badNotes = LightNovelStore(
        json: {
          ...b.lightNovels.toJson(),
          'readingSync': {'version': 99},
        },
      );
      final c = device(notes: badNotes);
      expect(c.lightNovels.notes(), hasLength(1));
      expect(c.encode, throwsStateError);
      expect(
        () => c.lightNovels.removeNote(c.lightNovels.notes().single.id),
        throwsStateError,
      );
    },
  );

  test('invalid remote data is rejected before importing any record', () {
    final a = device();
    final b = device();
    note(a);
    a.epub.saveLocation(_document, _fingerprint, _location);
    final json = jsonDecode(a.encode()) as Map<String, dynamic>;
    expect(
      () => EpubStudySyncData.decode(jsonEncode({...json, 'version': 2})),
      throwsFormatException,
    );
    final rows = json['records'] as List;
    final invalid = Map<String, dynamic>.from(rows.last as Map);
    invalid['clock'] = {'not-a-device': 1};
    expect(
      () => b.merge(
        EpubStudySyncData.decode(
          jsonEncode({
            ...json,
            'records': [...rows, invalid],
          }),
        ),
      ),
      throwsFormatException,
    );
    expect(b.epub.locationFor(_document, _fingerprint), isNull);
    expect(b.lightNovels.notes(), isEmpty);
  });

  test(
    'OPDS-only local records never leave the device or accept peer replacements',
    () {
      final a = device();
      final b = device();
      final connection = CatalogConnection(
        id: 'opds',
        name: 'External catalog',
        uri: Uri.parse('https://example.invalid/opds'),
        accountScope: 'local',
      );
      final entry = CatalogEntry(
        id: 'entry',
        title: 'Uncurated title',
        sourceUri: connection.uri,
      );
      void register(EpubStudySyncData data) {
        data.catalog.onlineCatalogs.saveConnection(connection);
        data.catalog.onlineCatalogs.registerDocument(
          connection,
          entry,
          resourceKey: 'epub:0',
          contentVersion: 'fixture-version',
          document: Document(
            id: const DocumentId(_document),
            format: DocumentFormat.epub,
            pageCount: 0,
            fingerprint: _fingerprint,
          ),
          pages: const [],
        );
      }

      a.epub.saveLocation(_document, _fingerprint, _location);
      note(a);
      final unfiltered = a.encode();
      register(a);
      register(b);
      expect(EpubStudySyncData.decode(a.encode()), isEmpty);
      b.merge(EpubStudySyncData.decode(unfiltered));
      expect(b.epub.locationFor(_document, _fingerprint), isNull);
      expect(b.lightNovels.notes(), isEmpty);
      expect(a.lightNovels.notes(), hasLength(1));
    },
  );

  test(
    'failed local persistence leaves both visible EPUB values and revisions unchanged',
    () {
      var reject = false;
      final epub = EpubReaderStateStore(
        onPersist: (_) {
          if (reject) throw const FileSystemException('fixture failure');
        },
      );
      final a = device();
      final b = device(epub: epub);
      a.epub.addBookmark(_document, _fingerprint, location: _location);
      final before = jsonEncode(epub.toJson());
      reject = true;
      expect(() => exchange(a, b), throwsA(isA<FileSystemException>()));
      expect(jsonEncode(epub.toJson()), before);
      reject = false;
      exchange(a, b);
      expect(epub.bookmarksFor(_document, _fingerprint).length, 1);
    },
  );

  test(
    'verified aliases expose local reading views while wire identities and tombstones stay stable',
    () {
      final peer = device(), local = device();
      LibraryEntry book(String id) => LibraryEntry(
        series: Series(id: SeriesId('series-$id'), title: 'Same source'),
        publication: Publication(
          id: PublicationId('publication-$id'),
          seriesId: SeriesId('series-$id'),
          title: 'Volume',
        ),
        document: Document(
          id: DocumentId(id),
          format: DocumentFormat.epub,
          pageCount: 0,
          fingerprint: _fingerprint,
        ),
      );
      final entries = [book('local-book'), book(_document)];
      local.catalog.mergeLibraryEntries(
        entries,
        portableReferences: {
          for (final entry in entries)
            entry.document.id: [
              LibraryRemoteReference(
                documentId: entry.document.id.value,
                provider: 'baidu',
                accountId: 'same-account',
                fileId: '42',
                size: 4096,
                revision: 'same-version',
              ),
            ],
        },
      );
      expect(local.catalog.organizationDocumentAliases(), {
        _document: 'local-book',
      });
      peer.epub.saveLocation(_document, _fingerprint, _location);
      final bookmark = peer.epub.addBookmark(
        _document,
        _fingerprint,
        location: _location,
      );
      final textNote = note(peer);
      exchange(peer, local);
      expect(local.epub.locationFor('local-book', _fingerprint), _location);
      expect(local.epub.locationFor('local-book', _otherFingerprint), isNull);
      expect(
        local.epub.bookmarksFor('local-book', _fingerprint).single.id,
        bookmark.id,
      );
      final view = local.lightNovels.noteFor(textNote.id)!;
      expect(view.documentId, const DocumentId('local-book'));
      expect(view.seriesId, const SeriesId('series-local-book'));
      expect(view.publicationId, const PublicationId('publication-local-book'));
      expect(
        local.lightNovels
            .notes(documentId: const DocumentId('local-book'))
            .single
            .id,
        textNote.id,
      );
      expect(local.encode(), peer.encode());

      local.lightNovels.install();
      local.lightNovels.updateNote(
        textNote.id,
        anchor: view.anchor,
        body: 'alias edit',
      );
      local.epub.renameBookmark(
        'local-book',
        _fingerprint,
        bookmark.id,
        'alias bookmark',
      );
      const later = EpubReaderLocation(
        cfi: 'epubcfi(/6/2[first]!/4/2/1:100)',
        href: 'OPS/first.xhtml',
        spineIndex: 0,
        page: 5,
        pageCount: 8,
      );
      local.epub.saveLocation('local-book', _fingerprint, later);
      exchange(local, peer);
      exchange(peer, local);
      expect(
        peer.lightNovels.noteFor(textNote.id)!.documentId,
        const DocumentId(_document),
      );
      expect(peer.lightNovels.noteFor(textNote.id)!.body, 'alias edit');
      expect(peer.epub.locationFor(_document, _fingerprint), later);
      expect(
        peer.epub.bookmarksFor(_document, _fingerprint).single.title,
        'alias bookmark',
      );
      expect(local.encode(), peer.encode());
      expect(
        EpubStudySyncData.decode(
          local.encode(),
        ).every((row) => row.identity.documentId == _document),
        isTrue,
      );
      final stale = peer.encode();
      local.lightNovels.removeNote(textNote.id);
      local.epub.removeBookmark('local-book', _fingerprint, bookmark.id);
      exchange(local, peer);
      exchange(peer, local);
      local.merge(EpubStudySyncData.decode(stale));
      expect(local.lightNovels.notes(), isEmpty);
      expect(local.epub.bookmarksFor('local-book', _fingerprint), isEmpty);
      expect(local.conflicts, isEmpty);
      expect(local.encode(), peer.encode());
    },
  );

  test(
    'preflight of conflicting local clocks prevents partial EPUB import',
    () {
      final a = device(), b = device();
      note(b);
      a.epub.saveLocation(_document, _fingerprint, _location);
      final original = b.lightNovels.syncVersions.single;
      final forged = ReadingDataVersion(
        identity: original.identity,
        clock: original.clock,
        updatedAt: original.updatedAt,
        value: {
          ...original.value!,
          'body': 'different content at the same counter',
        },
      );
      final beforeEpub = jsonEncode(b.epub.toJson());
      final beforeNotes = jsonEncode(b.lightNovels.toJson());
      expect(
        () => b.merge([...a.epub.syncVersions, forged]),
        throwsFormatException,
      );
      expect(jsonEncode(b.epub.toJson()), beforeEpub);
      expect(jsonEncode(b.lightNovels.toJson()), beforeNotes);
    },
  );

  test(
    'explicit note restore rotates writer and retains edits beyond published counters',
    () {
      final a = device();
      final created = note(a);
      final backup = a.lightNovels.toJson();
      for (var index = 0; index < 8; index++) {
        a.lightNovels.updateNote(created.id, body: 'published $index');
      }
      final published = a.lightNovels.syncVersions.toList();
      final oldWriter = (backup['readingSync'] as Map)['deviceId'];
      a.lightNovels.replaceFromJson(backup);
      expect(
        (a.lightNovels.toJson()['readingSync'] as Map)['deviceId'],
        isNot(oldWriter),
      );
      for (var index = 0; index < 3; index++) {
        a.lightNovels.updateNote(created.id, body: 'restored edit $index');
      }
      a.lightNovels.mergeSyncVersions(published);
      expect(
        a.lightNovels.syncConflicts.single
            .map((row) => row.value!['body'])
            .toSet(),
        {'published 7', 'restored edit 2'},
      );
    },
  );

  test(
    'atomic preference restart retains precise position and sync tombstones',
    () async {
      final temp = Directory.systemTemp.createTempSync(
        'epub-sync-preferences-',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final preferences = ReaderPreferencesStore(
        file: File('${temp.path}/reader-preferences.json'),
      );
      addTearDown(preferences.dispose);
      preferences.epub.saveLocation(_document, _fingerprint, _location);
      final mark = preferences.epub.addBookmark(
        _document,
        _fingerprint,
        location: _location,
      );
      final stale = preferences.epub.syncVersions.toList();
      preferences.epub.removeBookmark(_document, _fingerprint, mark.id);
      await preferences.flush();
      final reopened = ReaderPreferencesStore(file: preferences.file);
      addTearDown(reopened.dispose);
      reopened.epub.mergeSyncVersions(stale);
      expect(reopened.epub.locationFor(_document, _fingerprint), _location);
      expect(reopened.epub.bookmarksFor(_document, _fingerprint), isEmpty);
      await reopened.flush();
      expect(temp.listSync().length, 1);
    },
  );
  test(
    'local display settings and module toggles do not schedule reading data sync',
    () {
      final data = device();
      var changes = 0;
      data.addListener(() => changes++);
      data.epub.saveSettings(data.epub.settings.copyWith(fontSize: 30));
      data.lightNovels.install();
      data.lightNovels.disable();
      expect(changes, 0);
      data.epub.saveLocation(_document, _fingerprint, _location);
      expect(changes, 1);
      data.epub.saveLocation(_document, _fingerprint, _location);
      expect(changes, 1);
    },
  );
}
