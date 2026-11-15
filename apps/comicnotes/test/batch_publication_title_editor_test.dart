import 'package:comicnotes/features/library/batch_publication_title_editor.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'regenerates from original filenames, with independent full names',
    (tester) async {
      final entries = [
        _entry(7, filename: '系列 第07卷 - 星星 [日文].cbz'),
        _entry(2, filename: '系列 第02卷 - 月亮.cbz'),
        _entry(9, filename: '系列 第10卷.cbz'),
      ];
      final catalog = MemoryLibraryCatalog(entries);
      bool? saved;
      await _open(tester, catalog, entries, (value) => saved = value);
      final fullName = find.byKey(const ValueKey('batch-full-title-volume-7'));
      await tester.enterText(fullName, '第七卷收藏版');
      await tester.tap(find.text('按文件名生成'));
      await tester.pumpAndSettle();
      expect(_draft(tester, 7), '第 7 卷 · 星星');
      expect(_draft(tester, 2), '第 2 卷 · 月亮');
      expect(_draft(tester, 9), '第 9 卷 · 原卷名9');
      await tester.tap(find.text('按序号生成'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-prefix')),
        'Vol. ',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-suffix')),
        '',
      );
      await tester.ensureVisible(find.text('套用到文件名卷号'));
      await tester.tap(find.text('套用到文件名卷号'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('按序号生成'));
      await tester.tap(find.text('按序号生成'));
      await tester.pumpAndSettle();
      expect(_draft(tester, 7), 'Vol. 7');
      expect(_draft(tester, 2), 'Vol. 2');
      expect(_draft(tester, 9), '第 9 卷 · 原卷名9');
      expect(catalog.entries.first.publication.title, '原卷名7');
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(catalog.entries.first.publication.fullTitle, '第七卷收藏版');
      expect(
        catalog.entries.first.document.originalFilename,
        '系列 第07卷 - 星星 [日文].cbz',
      );
      expect(catalog.entries.first.publication.number, 7);
    },
  );

  testWidgets(
    'deduplicates editions and previews names in the selected order',
    (tester) async {
      final entries = [_entry(2), _entry(2, copy: true), _entry(1)];
      final catalog = MemoryLibraryCatalog(entries);
      bool? saved;
      await _open(tester, catalog, entries, (value) => saved = value);
      expect(find.text('批量修改卷名 · 2 卷'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('batch-title-volume-2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('batch-title-volume-1')),
        findsOneWidget,
      );

      await tester.tap(find.text('按序号生成'));
      await tester.pumpAndSettle();
      for (final (label, field) in [
        ('前缀', find.byKey(const ValueKey('batch-title-prefix'))),
        ('后缀', find.byKey(const ValueKey('batch-title-suffix'))),
        ('起始序号', find.byKey(const ValueKey('batch-title-start'))),
        ('序号格式', find.byType(CNDropdownButtonFormField<int>)),
      ]) {
        expect(
          tester.getBottomLeft(find.text(label)).dy,
          lessThan(tester.getTopLeft(field).dy),
        );
      }
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-prefix')),
        '卷-',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-start')),
        '7',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-suffix')),
        '-初版',
      );
      await tester.tap(find.byType(CNDropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('001').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('生成预览'));
      await tester.tap(find.text('生成预览'));
      await tester.pumpAndSettle();
      expect(_draft(tester, 2), '卷-007-初版');
      expect(_draft(tester, 1), '卷-008-初版');
      expect(catalog.entries.map((entry) => entry.publication.title), [
        '原卷名2',
        '原卷名2',
        '原卷名1',
      ]);
      await tester.ensureVisible(find.text('按序号生成'));
      await tester.tap(find.text('按序号生成'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('batch-title-volume-2'));
      await tester.ensureVisible(field);
      await tester.enterText(field, '手工微调后的卷名');
      await tester.ensureVisible(find.text('保存卷名'));
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(catalog.entries.map((entry) => entry.publication.title), [
        '手工微调后的卷名',
        '手工微调后的卷名',
        '卷-008-初版',
      ]);
      expect(catalog.entries.map((entry) => entry.publication.number), [
        2,
        2,
        1,
      ]);
      expect(catalog.entries.map((entry) => entry.document.title), [
        'source-2.cbz',
        'source-2-copy.cbz',
        'source-1.cbz',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stale batch preserves drafts and cancel leaves titles intact',
    (tester) async {
      final entries = [_entry(1), _entry(2)];
      final catalog = MemoryLibraryCatalog(entries);
      bool? saved;
      await _open(tester, catalog, entries, (value) => saved = value);
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-volume-1')),
        '第一份草稿',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch-title-volume-2')),
        '第二份草稿',
      );
      catalog.savePublicationTitle(const PublicationId('volume-2'), '另一处修改');
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(find.text('卷名已变化或卷册已移除，请重新打开后再保存。'), findsOneWidget);
      expect(_draft(tester, 1), '第一份草稿');
      expect(_draft(tester, 2), '第二份草稿');
      expect(catalog.entries.map((entry) => entry.publication.title), [
        '原卷名1',
        '另一处修改',
      ]);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(saved, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow editor validates names and keeps save above the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final entries = [_entry(1)];
      final catalog = MemoryLibraryCatalog(entries);
      bool? saved;
      await _open(tester, catalog, entries, (value) => saved = value);
      final field = find.byKey(const ValueKey('batch-title-volume-1'));
      await tester.ensureVisible(field);
      await tester.enterText(field, ' ');
      await tester.ensureVisible(find.text('保存卷名'));
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(find.text('第 1 个卷名不能为空'), findsOneWidget);
      await tester.ensureVisible(field);
      await tester.enterText(field, '窄窗口编辑');
      await tester.ensureVisible(find.text('保存卷名'));
      await tester.tap(find.text('保存卷名'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(catalog.entries.single.publication.title, '窄窗口编辑');
      expect(tester.takeException(), isNull);
    },
  );
}

String _draft(WidgetTester tester, int volume) => tester
    .widget<TextField>(find.byKey(ValueKey('batch-title-volume-$volume')))
    .controller!
    .text;

Future<void> _open(
  WidgetTester tester,
  LibraryCatalog catalog,
  List<LibraryEntry> entries,
  ValueChanged<bool> result,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result(
              await editPublicationTitles(context, catalog, entries: entries),
            ),
            child: const Text('批量修改'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('批量修改'));
  await tester.pumpAndSettle();
}

LibraryEntry _entry(int number, {bool copy = false, String? filename}) =>
    LibraryEntry(
      series: Series(id: const SeriesId('series'), title: '系列'),
      publication: Publication(
        id: PublicationId('volume-$number'),
        seriesId: const SeriesId('series'),
        title: '原卷名$number',
        number: number,
      ),
      document: Document(
        id: DocumentId('document-$number${copy ? '-copy' : ''}'),
        format: DocumentFormat.cbz,
        title: 'source-$number${copy ? '-copy' : ''}.cbz',
        originalFilename: filename,
        pageCount: 10,
      ),
    );
