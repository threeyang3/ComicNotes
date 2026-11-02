import 'package:comicnotes/features/library/series_cover.dart';
import 'dart:io';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

LibraryEntry entry() => LibraryEntry(
  series: Series(id: const SeriesId('series'), title: '旧系列'),
  publication: const Publication(
    id: PublicationId('volume'),
    seriesId: SeriesId('series'),
    title: '第1卷',
  ),
  document: Document(
    id: const DocumentId('book'),
    format: DocumentFormat.cbz,
    pageCount: 2,
  ),
);
void main() {
  test(
    'chosen cover persists and missing volume falls back without changing reading order',
    () {
      var db = sqlite3.openInMemory();
      addTearDown(() => db.dispose());
      final catalog = SqliteLibraryCatalog(db)..add(entry());
      catalog.add(
        LibraryEntry(
          series: entry().series,
          publication: const Publication(
            id: PublicationId('volume2'),
            seriesId: SeriesId('series'),
            title: '第2卷',
            sortOrder: 2,
          ),
          document: Document(
            id: const DocumentId('book2'),
            format: DocumentFormat.cbz,
            pageCount: 2,
          ),
        ),
      );
      catalog.saveSeries(
        Series(
          id: const SeriesId('series'),
          title: '旧系列',
          coverUri: seriesCoverUri('book2'),
        ),
      );
      final reopened = SqliteLibraryCatalog(db);
      final summary = reopened.seriesSummaries.single;
      expect(seriesCoverEntry(summary).document.id.value, 'book2');
      expect(firstSeriesEntry(summary).document.id.value, 'book');
      reopened.saveSeries(
        Series(
          id: const SeriesId('series'),
          title: '旧系列',
          coverUri: seriesCoverUri('missing'),
        ),
      );
      expect(
        seriesCoverEntry(reopened.seriesSummaries.single).document.id.value,
        'book',
      );
      reopened.saveSeries(Series(id: const SeriesId('series'), title: '旧系列'));
      expect(
        seriesCoverEntry(reopened.seriesSummaries.single).document.id.value,
        'book',
      );
    },
  );
  testWidgets(
    'user edits series metadata and cancel leaves saved data intact',
    (tester) async {
      final catalog = MemoryLibraryCatalog([entry()]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.tap(find.text('旧系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑系列'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '自定义系列');
      await tester.enterText(find.byType(TextFormField).at(1), '作者');
      await tester.enterText(find.byType(TextFormField).at(2), '我的简介');
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第1卷').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.series.title, '自定义系列');
      expect(
        seriesCoverDocumentId(catalog.entries.single.series.coverUri),
        'book',
      );
      expect(find.text('我的简介'), findsOneWidget);
      await tester.tap(find.byTooltip('编辑系列'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '不保存');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(catalog.entries.single.series.title, '自定义系列');
    },
  );
  test(
    'rename and move persist without changing document progress or notes',
    () async {
      final root = await Directory.systemTemp.createTemp('manjian-series-');
      addTearDown(() => root.delete(recursive: true));
      var db = sqlite3.open('${root.path}/library.sqlite');
      final catalog = SqliteLibraryCatalog(db)..add(entry());
      catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('book'),
          pageId: const PageId('page'),
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
      SqliteAnnotationStore(db).save(
        Annotation(
          id: 'note',
          documentId: const DocumentId('book'),
          pageId: const PageId('page'),
          publicationId: const PublicationId('volume'),
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          body: '保留笔记',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final tables = [
        'documents',
        'document_pages',
        'reading_progress',
        'annotations',
        'publication_documents',
        'document_replicas',
      ];
      final before = {
        for (final table in tables)
          table: [
            for (final row in db.select('select * from $table'))
              Map<String, Object?>.from(row),
          ],
      };
      catalog.saveSeries(
        Series(id: const SeriesId('series'), title: '重命名', author: '作者'),
      );
      catalog.movePublication(
        const PublicationId('volume'),
        Series(id: const SeriesId('target'), title: '目标系列'),
      );
      db.dispose();
      db = sqlite3.open('${root.path}/library.sqlite');
      final reopened = SqliteLibraryCatalog(db);
      expect(reopened.entries.single.series.title, '目标系列');
      for (final table in tables) {
        expect([
          for (final row in db.select('select * from $table'))
            Map<String, Object?>.from(row),
        ], before[table]);
      }
      expect(
        db.select('select title from series where id=?', [
          'series',
        ]).single['title'],
        '重命名',
      );
      db.dispose();
    },
  );
}
