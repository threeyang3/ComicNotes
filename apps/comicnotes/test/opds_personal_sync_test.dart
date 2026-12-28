import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/opds_personal_sync.dart';
import 'package:comicnotes/features/sync/opds_sync.dart';
import 'package:comicnotes/features/sync/personal_data_sync_data.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

const _document = 'opds-retained';
const _page = 'page-1';
const _publication = 'external-view-$_document';
const _series = 'external-view-catalog';
final _time = DateTime.utc(2026, 11, 19);
final _target = ReviewTarget.publication(const PublicationId(_publication));
final _png = image.encodePng(image.Image(width: 4, height: 3));
typedef _Json = Map<String, dynamic>;

Annotation _note({
  String id = 'note',
  bool bookmark = false,
  String body = 'online note',
}) => Annotation(
  id: id,
  documentId: _document,
  pageId: _page,
  publicationId: _publication,
  pageIndex: 0,
  kind: bookmark ? AnnotationKind.bookmark : AnnotationKind.pageNote,
  body: body,
  tags: ['mine'],
  createdAt: _time,
  updatedAt: _time,
  source: const AnnotationSourceSnapshot(
    seriesTitle: 'Catalog',
    publicationTitle: 'Issue',
    seriesId: SeriesId(_series),
    format: 'cbz',
  ),
);

final class _Peer {
  _Peer(String path, {bool empty = false}) {
    catalog = SqliteLibraryCatalog(db);
    if (!empty) _register();
    notes = NotesSyncData(
      store: SqliteAnnotationStore(db, isSeriesPublic: (_) => !hidden),
      attachments: NoteAttachments(path),
    );
    journal = SqlitePersonalDataStore(db);
    reviews = PersonalReviewStore(db, personalData: journal);
    statistics = ReadingStatisticsStore(db, journal);
    vocabulary = SqliteVocabularyStore(db, personalData: journal);
    sync = OpdsPersonalSync(notes, PersonalDataSyncData(journal));
  }

  void _register() {
    final catalogs = catalog.onlineCatalogs;
    final connection = CatalogConnection(
      id: 'catalog',
      name: 'Catalog',
      uri: Uri.parse('https://example.invalid/opds'),
      accountScope: 'anonymous',
    );
    catalogs.saveConnection(connection);
    catalogs.registerDocument(
      connection,
      CatalogEntry(id: 'urn:opds:1', title: 'Issue', sourceUri: connection.uri),
      resourceKey: 'file:cbz',
      contentVersion: 'v1',
      document: Document(
        id: const DocumentId(_document),
        format: DocumentFormat.cbz,
        pageCount: 1,
      ),
      pages: [
        DocumentPage(
          id: const PageId(_page),
          pageIndex: 0,
          sourceName: '1.png',
          locator: SourcePageLocator(
            entryName: '1.png',
            entryOccurrence: 0,
            archiveOrder: 0,
            uncompressedSize: 44,
            crc32: 77,
          ),
        ),
      ],
    );
  }

  OpdsSync get full => OpdsSync(catalog, notes, PersonalDataSyncData(journal));

  late final SqliteLibraryCatalog catalog;
  bool hidden = false;
  final db = sqlite3.openInMemory();
  late final NotesSyncData notes;
  late final SqlitePersonalDataStore journal;
  late final PersonalReviewStore reviews;
  late final ReadingStatisticsStore statistics;
  late final SqliteVocabularyStore vocabulary;
  late final OpdsPersonalSync sync;

  Future<void> close() async {
    reviews.dispose();
    statistics.dispose();
    await journal.dispose();
    catalog.close();
  }

  Future<_Json> publish({Map<String, Uint8List>? assets}) async {
    final data = await sync.snapshot(
      account: assets == null,
      documents: hidden ? {} : {_document},
      publications: hidden ? {} : {_publication},
      series: hidden ? {} : {_series},
      uploadAsset: (digest, bytes) async => assets![digest] = bytes,
    );
    return jsonDecode(jsonEncode(data)) as _Json;
  }

  Future<NotesSyncMergeResult> receive(
    _Json data, {
    Map<String, Uint8List>? assets,
  }) => sync.merge(
    [data],
    account: assets == null,
    documents: hidden ? {} : {_document},
    publications: hidden ? {} : {_publication},
    series: hidden ? {} : {_series},
    fetchAsset: (digest) async => assets![digest],
  );
}

void main() {
  late Directory temp;
  late _Peer a, b;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('opds-personal-');
    a = _Peer('${temp.path}/a');
    b = _Peer('${temp.path}/b');
  });
  tearDown(() async {
    await b.close();
    await a.close();
    await temp.delete(recursive: true);
  });

  test(
    'removed membership retains notes without restoring or exposing the shelf',
    () async {
      const id = DocumentId(_document);
      final book = a.catalog.onlineCatalogs.promote(
        id,
        newSeriesTitle: 'Past shelf',
      );
      a.notes.store.save(
        Annotation.fromJson({
          ..._note().toJson(),
          'publicationId': book.publication.id.value,
          'source': {
            ..._note().source!.toJson(),
            'seriesId': book.series.id.value,
          },
        }),
      );
      a.catalog.permanentlyDeleteLibraryDocument(id);
      final hidden = a.catalog.onlineCatalogs.syncSnapshot(
        hidden: {book.series.id},
      );
      expect(hidden.resources, isEmpty);
      expect(hidden.entries, isEmpty);
      final wire = (await a.full.snapshot(account: true))!;
      expect(await b.full.merge(wire, account: true, guard: () {}), isTrue);
      expect(b.catalog.entries, isEmpty);
      expect(b.notes.store.forDocument(id).single.body, 'online note');
      expect(await b.full.merge(wire, account: true, guard: () {}), isFalse);
      a.notes.store.delete('note');
      final after = (await a.full.snapshot(account: true))!;
      await b.full.merge(after, account: true, guard: () {});
      expect(b.notes.store.forDocument(id), isEmpty);
      await b.full.merge(wire, account: true, guard: () {});
      expect(b.notes.store.forDocument(id), isEmpty);
    },
  );

  test(
    'a manifest cannot target another catalog using local knowledge',
    () async {
      a.notes.store.save(_note());
      final wire = (await a.full.snapshot(account: true))!;
      wire['catalog']['resources'] = [];
      await expectLater(
        b.full.merge(wire, account: true, guard: () {}),
        throwsFormatException,
      );
      expect(b.notes.store.forDocument(_document), isEmpty);
    },
  );

  test(
    'account transports only text; folder sync fills exact images and replays safely',
    () async {
      final note = _note();
      final bookmark = _note(id: 'bookmark', bookmark: true, body: '');
      var wakes = 0;
      a.notes.store.onCatalogChanged = () => wakes++;
      a.notes.store.saveAll([note, bookmark]);
      expect(wakes, 1);
      await a.notes.attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: _png,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      expect(a.notes.store.readAllForSync(), isEmpty);
      final text = await a.publish();
      expect(jsonEncode(text), isNot(contains('sha256')));
      expect((await b.receive(text)).changed, 2);
      expect(b.notes.store.forDocument(_document), hasLength(2));
      expect(await b.notes.attachments.read(note), isNull);
      final assets = <String, Uint8List>{};
      final folder = await a.publish(assets: assets);
      expect(assets.values.single, _png);
      expect(
        () => OpdsPersonalSync.validate(folder, account: true),
        throwsFormatException,
      );
      expect((await b.receive(folder, assets: assets)).changed, 1);
      expect((await b.notes.attachments.read(note))!.bytes, _png);
      expect((await b.receive(folder, assets: assets)).changed, 0);
      expect((await b.receive(text)).changed, 0);
      expect((await b.notes.attachments.read(note))!.bytes, _png);
      a.notes.store.delete(bookmark.id);
      expect(wakes, 2);
      expect(a.notes.store.permanentDeletions(), isEmpty);
      expect(
        (await b.receive(
          await a.publish(assets: assets),
          assets: assets,
        )).changed,
        1,
      );
      expect((await b.receive(text)).changed, 0);
      expect(b.notes.store.forDocument(_document).single.id, note.id);
    },
  );

  test(
    'fresh library restores notes before and after promotion and their deletion evidence',
    () async {
      final fresh = _Peer('${temp.path}/fresh', empty: true);
      try {
        a.notes.store.save(_note());
        final book = a.catalog.onlineCatalogs.promote(
          const DocumentId(_document),
          newSeriesTitle: 'Promoted',
        );
        final target = ReviewTarget.series(book.series.id);
        a.reviews.save(
          target,
          rating: 7,
          comment: 'managed',
          expectedRevision: 0,
        );
        a.notes.store.save(
          Annotation.fromJson({
            ..._note(id: 'published').toJson(),
            'publicationId': book.publication.id.value,
            'source': {
              ..._note().source!.toJson(),
              'seriesId': book.series.id.value,
            },
          }),
        );
        final full = (await a.full.snapshot(account: true))!;
        final wire = jsonDecode(jsonEncode(full)) as _Json;
        expect(
          await fresh.full.merge(wire, account: true, guard: () {}),
          isTrue,
        );
        expect(fresh.catalog.onlineCatalogs.isConnected('catalog'), isFalse);
        expect(fresh.notes.store.forDocument(_document), hasLength(2));
        expect(fresh.reviews.get(target)?.comment, 'managed');
        expect(fresh.journal.exportVersions(), isEmpty);
        expect(
          await fresh.full.merge(wire, account: true, guard: () {}),
          isFalse,
        );
        a.notes.store.delete('published');
        final remove = (await a.full.snapshot(account: true))!;
        await fresh.full.merge(remove, account: true, guard: () {});
        await fresh.full.merge(wire, account: true, guard: () {});
        expect(
          fresh.notes.store.forDocument(_document).single.id.value,
          'note',
        );
      } finally {
        await fresh.close();
      }
    },
  );

  test(
    'a scoped deletion arriving first prevents resurrection in either protocol',
    () async {
      final note = _note();
      a.notes.store.save(note);
      final wire = await a.publish();
      a.notes.store.delete(note.id);
      final deletion = await a.publish();
      expect((await b.receive(deletion)).changed, 1);
      expect(b.notes.store.permanentDeletions(), isEmpty);
      final images = <String, Uint8List>{};
      expect((await b.receive(wire, assets: images)).changed, 0);
      expect(b.notes.store.forDocument(_document), isEmpty);
      expect((await b.publish(assets: images))['notes'], deletion['notes']);
      deletion['notes']['version'] = 4;
      deletion['notes']['deleted'] = ['note'];
      expect(
        () => OpdsPersonalSync.validate(deletion, account: false),
        throwsFormatException,
      );
    },
  );

  test('scope and anchors stop unrelated edits and tombstones', () async {
    final original = _note();
    a.notes.store.save(original);
    final wire = await a.publish();
    ((wire['notes']['records'] as List).single as Map)['note']['pageId'] =
        'unknown';
    expect((await b.receive(wire)).changed, 0);
    b.hidden = true;
    expect((await b.receive(await a.publish())).changed, 0);
    b.hidden = false;
    final ordinary = Annotation.fromJson({
      ...original.toJson(),
      'documentId': 'ordinary',
    });
    b.notes.store.save(ordinary);
    expect((await b.receive(await a.publish())).changed, 0);
    a.notes.store.delete(original.id);
    expect((await b.receive(await a.publish())).changed, 0);
    expect(
      b.notes.store.noteForSync(original.id)?.documentId,
      ordinary.documentId,
    );
    a.notes.store.save(_note(id: 'hidden'));
    a.hidden = true;
    expect(jsonEncode(await a.publish()), isNot(contains('online note')));
    a.notes.store.delete('hidden');
    a.hidden = false;
    expect(jsonEncode(await a.publish()), isNot(contains('hidden')));
  });

  test(
    'ratings, reading time and vocabulary stay scoped, with causal deletions',
    () async {
      a.reviews.save(
        _target,
        rating: 9,
        comment: 'excellent',
        expectedRevision: 0,
      );
      a.statistics.save(
        ReadingTimeSession(
          id: 'session',
          localDay: '2026-11-19',
          target: const ReadingActivityTarget(
            documentId: _document,
            publicationId: _publication,
            seriesId: _series,
            documentTitle: 'Issue',
            seriesTitle: 'Catalog',
          ),
          startedAt: _time,
          updatedAt: _time.add(const Duration(seconds: 3)),
          elapsedMilliseconds: 3000,
        ),
      );
      final word = a.vocabulary.add(
        term: '日',
        documentId: _document,
        pageId: _page,
        pageIndex: 0,
      );
      expect(a.journal.exportVersions(), isEmpty);
      a.hidden = true;
      expect((await a.publish())['records'], isEmpty);
      a.hidden = false;
      final wire = await a.publish();
      expect((wire['records'] as List), hasLength(3));
      await b.receive(wire);
      expect(b.reviews.get(_target)!.comment, 'excellent');
      expect(b.vocabulary.get(word.id)!.term, '日');
      expect((await b.receive(wire)).changed, 0);
      expect(b.statistics.totalMilliseconds(), 3000);
      expect(b.journal.exportVersions(), isEmpty);
      a.vocabulary.delete(word.id);
      a.reviews.clear(_target, expectedRevision: 1);
      await b.receive(await a.publish());
      await b.receive(wire);
      expect(b.vocabulary.get(word.id), isNull);
      expect(b.reviews.get(_target)!.deleted, isTrue);
    },
  );

  test(
    'concurrent edits remain resolvable without leaking into ordinary notes',
    () async {
      a.notes.store.save(_note());
      await b.receive(await a.publish());
      a.notes.store.save(_note(body: 'a'));
      b.notes.store.save(_note(body: 'b'));
      expect((await b.receive(await a.publish())).conflicts, 1);
      expect(b.notes.store.conflictsForSync(), isEmpty);
      final conflict = b.notes.conflicts.single;
      final selected = conflict.contentVersions.firstWhere(
        (item) => item.note.body == 'a',
      );
      await b.notes.resolveConflict(
        conflict.id,
        contentSelection: selected.key,
        fetchAsset: (_) async => null,
      );
      expect(b.notes.conflicts, isEmpty);
      expect(b.notes.store.forDocument(_document).single.body, 'a');
      expect((await b.receive(await a.publish())).conflicts, 0);
    },
  );
}
