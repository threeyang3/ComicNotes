import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'single-book and series menus rename the volume and show its original file path',
    (tester) async {
      tester.view.physicalSize = const Size(1240, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync('library-file-actions-');
      addTearDown(() => root.deleteSync(recursive: true));
      final source = File('${root.path}/原始文件.cbr')
        ..writeAsStringSync('File details must not open this archive.');
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      const documentId = DocumentId('book');
      catalog.add(
        LibraryEntry(
          series: Series(id: const SeriesId('series'), title: '风之谷'),
          publication: const Publication(
            id: PublicationId('volume'),
            seriesId: SeriesId('series'),
            title: '第 3 卷',
            number: 3,
          ),
          document: Document(
            id: documentId,
            format: DocumentFormat.cbr,
            pageCount: 10,
            title: '原始文件.cbr',
          ),
          replica: DocumentReplica(
            id: const DocumentReplicaId('local'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            location: source.path,
          ),
        ),
      );
      var archiveOpens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          openDocument: (_) async {
            archiveOpens++;
            throw StateError('This operation does not need archive content');
          },
        ),
      );
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(ComicCover));
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改卷名…'));
      await tester.pumpAndSettle();
      await _saveTitle(tester, '王虫的森林');
      expect(find.text('风之谷 · 王虫的森林'), findsOneWidget);
      expect(catalog.browseDocument(documentId)!.publication.title, '王虫的森林');

      await tester.longPress(find.byType(ComicCover));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文件详情…'));
      await tester.pumpAndSettle();
      expect(find.text('文件详情'), findsOneWidget);
      expect(find.text(source.path), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      Future<void> checkFileLocation(Finder row) async {
        await tester.longPress(row);
        await tester.pumpAndSettle();
        await tester.tap(find.text('管理副本…'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('文件位置…'));
        await tester.pumpAndSettle();
        expect(find.text('文件位置'), findsOneWidget);
        expect(find.text(source.path), findsOneWidget);
        expect(find.byTooltip('复制路径'), findsOneWidget);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
      }

      await checkFileLocation(find.byType(ComicCover));
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CNPosterCard));
      await tester.pumpAndSettle();
      final volume = find.text('王虫的森林');
      expect(volume, findsOneWidget);
      await tester.longPress(volume);
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改卷名…'));
      await tester.pumpAndSettle();
      await _saveTitle(tester, '腐海深处');
      final renamed = find.text('腐海深处');
      expect(renamed, findsOneWidget);
      expect(volume, findsNothing);
      await tester.longPress(renamed);
      await tester.pumpAndSettle();
      await tester.tap(find.text('文件详情…'));
      await tester.pumpAndSettle();
      expect(find.text(source.path), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await checkFileLocation(renamed);
      expect(archiveOpens, 0);
      final saved = catalog.browseDocument(documentId)!;
      expect(saved.publication.title, '腐海深处');
      expect(saved.publication.number, 3);
      expect(saved.document.title, '原始文件.cbr');
      expect(saved.replica!.location, source.path);
      expect(
        source.readAsStringSync(),
        'File details must not open this archive.',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}

Future<void> _saveTitle(WidgetTester tester, String title) async {
  await tester.enterText(
    find.byKey(const ValueKey('publication-title-field')),
    title,
  );
  await tester.tap(find.text('保存'));
  await tester.pumpAndSettle();
}
