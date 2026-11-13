import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _publication = PublicationId('publication');
const _series = SeriesId('series');

LibraryEntry _book(
  String id, {
  bool pending = false,
  PublicationId publication = _publication,
}) {
  final document = DocumentId(id);
  return LibraryEntry(
    series: Series(id: _series, title: '系列'),
    publication: Publication(
      id: publication,
      seriesId: _series,
      title: '原始卷名',
      number: 3,
      sortOrder: 4,
      releaseDate: DateTime.utc(2024, 3, 2),
      coverUri: Uri.parse('comicnotes-document:$id'),
    ),
    document: Document(
      id: document,
      format: DocumentFormat.cbz,
      title: 'source-$id.cbz',
      originalFilename: '原始文件-$id.cbz',
      pageCount: pending ? 0 : 10,
      fingerprint: pending ? null : 'a' * 64,
    ),
    replica: DocumentReplica(
      id: DocumentReplicaId('replica-$id'),
      documentId: document,
      sourceId: const SourceId('remote'),
      locator: SourceLocator('file:$id'),
      kind: DocumentReplicaKind.remote,
    ),
    progress: pending
        ? null
        : DocumentProgress(
            documentId: document,
            pageId: const PageId('page-2'),
            pageIndex: 2,
            updatedAt: DateTime.utc(2026, 3, 1),
          ),
    edition: '日版',
    editionIsManual: true,
    readOverride: true,
    originLocations: const ['/漫画/原始文件.cbz'],
  );
}

void main() {
  for (final memory in [true, false]) {
    test(
      '${memory ? 'memory' : 'SQLite'} rename preserves copies and imported metadata',
      () {
        final LibraryCatalog catalog = memory
            ? MemoryLibraryCatalog()
            : SqliteLibraryCatalog(sqlite3.openInMemory());
        if (catalog is SqliteLibraryCatalog) addTearDown(catalog.close);
        final first = _book('first');
        final second = _book('second');
        catalog.add(first);
        catalog.add(second);
        catalog.savePublicationTitle(_publication, '  风之谷 · 王虫的森林  ');
        for (final entry in catalog.browseEntries) {
          expect(entry.publication.title, '风之谷 · 王虫的森林');
          expect(entry.publication.id, _publication);
          expect(entry.publication.number, 3);
          expect(entry.publication.sortOrder, 4);
          expect(entry.publication.releaseDate, DateTime.utc(2024, 3, 2));
          expect(entry.publication.coverUri, isNotNull);
          expect(entry.document.title, 'source-${entry.document.id.value}.cbz');
          expect(
            entry.replica!.locator,
            SourceLocator('file:${entry.document.id.value}'),
          );
          expect(entry.progress!.pageIndex, 2);
          expect(entry.progress!.pageId, const PageId('page-2'));
          expect(entry.edition, '日版');
          expect(entry.editionIsManual, isTrue);
          expect(entry.readOverride, isTrue);
        }
        expect(
          () => catalog.savePublicationTitle(_publication, '  '),
          throwsArgumentError,
        );
        expect(
          () => catalog.savePublicationTitle(
            const PublicationId('missing'),
            '名称',
          ),
          throwsStateError,
        );

        // Re-registering an old edition or appending a new edition is not a title edit.
        catalog.add(first);
        catalog.add(_book('third'));
        expect(
          catalog.browseEntries.map((entry) => entry.publication.title),
          everyElement('风之谷 · 王虫的森林'),
        );
      },
    );

    test(
      '${memory ? 'memory' : 'SQLite'} batch titles are atomic and preserve editions',
      () {
        final LibraryCatalog catalog = memory
            ? MemoryLibraryCatalog()
            : SqliteLibraryCatalog(sqlite3.openInMemory());
        if (catalog is SqliteLibraryCatalog) addTearDown(catalog.close);
        const other = PublicationId('other-publication');
        catalog.add(_book('first'));
        catalog.add(_book('same-volume'));
        catalog.add(_book('other', publication: other));
        catalog.savePublicationTitles({
          _publication: (title: ' 新卷名 ', expectedTitle: '原始卷名'),
          other: (title: '另一卷', expectedTitle: '原始卷名'),
        });
        for (final entry in catalog.browseEntries) {
          expect(
            entry.publication.title,
            entry.publication.id == _publication ? '新卷名' : '另一卷',
          );
          expect(entry.publication.number, 3);
          expect(entry.publication.sortOrder, 4);
          expect(entry.document.title, 'source-${entry.document.id.value}.cbz');
          expect(entry.progress!.pageIndex, 2);
          expect(entry.edition, '日版');
          expect(entry.publication.coverUri, isNotNull);
        }

        catalog.savePublicationTitle(other, '另一处的修改');
        expect(
          () => catalog.savePublicationTitles({
            _publication: (title: '不应提交', expectedTitle: '新卷名'),
            other: (title: '不能覆盖', expectedTitle: '另一卷'),
          }),
          throwsStateError,
        );
        expect(
          catalog.browseEntries.map((entry) => entry.publication.title),
          containsAll(['新卷名', '新卷名', '另一处的修改']),
        );
        expect(
          () => catalog.savePublicationTitles({
            _publication: (title: '不应提交', expectedTitle: '新卷名'),
            other: (title: '  ', expectedTitle: '另一处的修改'),
          }),
          throwsArgumentError,
        );
        expect(
          catalog.browseEntries
              .where((entry) => entry.publication.id == _publication)
              .every((entry) => entry.publication.title == '新卷名'),
          isTrue,
        );
      },
    );
  }

  test(
    'renamed pending remote book survives preparation and duplicate registration',
    () {
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final entry = _book('pending', pending: true);
      catalog.add(entry);
      catalog.savePublicationTitle(_publication, '手动卷名');
      final pages = [
        const DocumentPage(
          id: PageId('prepared-page'),
          pageIndex: 0,
          sourceName: '1.png',
          locator: SourcePageLocator(
            entryName: '1.png',
            entryOccurrence: 0,
            archiveOrder: 0,
            uncompressedSize: 100,
            crc32: 1,
          ),
        ),
      ];
      catalog.completePreparation(
        Document(
          id: entry.document.id,
          format: DocumentFormat.cbz,
          pageCount: 1,
          title: '解析出来的文件名',
          fingerprint: 'a' * 64,
        ),
        pages,
      );
      final result = catalog.importRemote(
        RemoteImport(
          document: entry.document,
          replica: entry.replica!,
          pages: const [],
          title: '再次扫描的旧卷名',
          deferred: true,
          seriesId: _series,
        ),
        beforeCommit: () {},
      );
      expect(result.created, isFalse);
      expect(result.entry.publication.title, '手动卷名');
      expect(result.entry.document.title, entry.document.title);
      expect(result.entry.document.pageCount, 1);
    },
  );

  test(
    'names survive reopening and organization sync rejects an older display title',
    () {
      final directory = Directory.systemTemp.createTempSync(
        'publication-title-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/library.sqlite';
      final original = SqliteLibraryCatalog(sqlite3.open(path));
      var originalClosed = false;
      addTearDown(() {
        if (!originalClosed) original.close();
      });
      final book = _book('shared');
      original.add(book);
      final old = original.organization.capture(
        '00000000-0000-4000-8000-000000000001',
        encodeCover: (value) => value,
      );
      original.savePublicationTitles(
        {_publication: (title: '保存后的卷名', expectedTitle: '原始卷名')},
        fullTitles: {_publication: (title: '  自定义全名  ', expectedTitle: null)},
      );
      original.close();
      originalClosed = true;
      final source = SqliteLibraryCatalog(sqlite3.open(path));
      addTearDown(source.close);
      expect(
        source.summaryForDocument(book.document.id)!.publication.title,
        '保存后的卷名',
      );
      expect(source.entries.single.publication.fullTitle, '自定义全名');
      expect(
        source.entries.single.document.originalFilename,
        '原始文件-shared.cbz',
      );
      expect(
        () => source.savePublicationTitles(
          {_publication: (title: '不应提交', expectedTitle: '保存后的卷名')},
          fullTitles: {_publication: (title: null, expectedTitle: '已变化')},
        ),
        throwsStateError,
      );
      expect(source.entries.single.publication.title, '保存后的卷名');
      source.savePublicationTitles(
        {},
        fullTitles: {_publication: (title: null, expectedTitle: '自定义全名')},
      );
      expect(source.entries.single.publication.fullTitle, isNull);
      final changed = source.organization.capture(
        '00000000-0000-4000-8000-000000000001',
        encodeCover: (value) => value,
      );
      final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(peer.close);
      peer.add(book);
      peer.organization.merge(
        [changed],
        encodeCover: (value) => value,
        decodeCover: (value) => value,
      );
      peer.organization.merge(
        [old],
        encodeCover: (value) => value,
        decodeCover: (value) => value,
      );
      expect(peer.entries.single.publication.title, '保存后的卷名');
      expect(peer.entries.single.progress!.pageIndex, 2);
      expect(peer.entries.single.document.title, book.document.title);
    },
  );
}
