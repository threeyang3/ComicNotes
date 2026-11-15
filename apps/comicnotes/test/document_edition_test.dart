import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/library/document_edition_editor.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/import_title.dart';

import 'database_schema_fixture.dart';

LibraryEntry entry(String id) => LibraryEntry(
  series: Series(id: const SeriesId('s'), title: 'Series'),
  publication: const Publication(
    id: PublicationId('p'),
    seriesId: SeriesId('s'),
    title: '第 1 卷',
    number: 1,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 2,
    title: 'Series 台版第1卷',
    originalFilename: 'Series 第01卷[台版][4K].cbz',
  ),
);
void main() {
  for (final sqlite in [false, true]) {
    test(
      'editions belong to files, preserve progress and survive edits (sqlite=$sqlite)',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final LibraryCatalog catalog = sqlite
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        catalog.add(entry('a'));
        catalog.add(entry('b'));
        catalog.saveDocumentEdition(const DocumentId('a'), '台版 · 彩版');
        catalog.saveDocumentEdition(const DocumentId('b'), '日版');
        catalog.saveDocumentEdition(
          const DocumentId('a'),
          '黑白版',
          manual: false,
        );
        catalog.updateProgress(
          DocumentProgress(
            documentId: const DocumentId('a'),
            pageIndex: 1,
            updatedAt: DateTime.utc(2026),
          ),
        );
        catalog.saveSeries(Series(id: const SeriesId('s'), title: 'Renamed'));
        final a = catalog.entries.firstWhere((e) => e.document.id.value == 'a');
        final b = catalog.entries.firstWhere((e) => e.document.id.value == 'b');
        expect(a.edition, '台版 · 彩版');
        expect(a.editionIsManual, isTrue);
        expect(b.edition, '日版');
        expect(a.progress?.pageIndex, 1);
        expect(a.publication.id, b.publication.id);
        catalog.saveDocumentEdition(a.document.id, null);
        catalog.saveDocumentEdition(a.document.id, '台版', manual: false);
        final reopened = sqlite ? SqliteLibraryCatalog(db) : catalog;
        final cleared = reopened.entries.firstWhere(
          (e) => e.document.id == a.document.id,
        );
        expect(cleared.edition, isNull);
        expect(cleared.editionIsManual, isTrue);
        expect(fileEdition(cleared), isNull);
        expect(
          reopened.entries
              .firstWhere((e) => e.document.id == b.document.id)
              .edition,
          '日版',
        );
      },
    );
  }
  test('v8 upgrade preserves original files and accepts new edition rows', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    var catalog = SqliteLibraryCatalog(db);
    catalog.add(entry('a'));
    db.execute('DROP TABLE want_to_read_series');
    db.execute('DROP TABLE shelf_exclusions');
    db.execute('DROP TABLE shelf_documents');
    db.execute('DROP TABLE document_editions');
    db.execute('DROP TABLE download_queue_items');
    db.execute('DROP TABLE comic_scan_reports');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version=8');
    catalog = SqliteLibraryCatalog(db);
    expect(catalog.entries.single.document.id, const DocumentId('a'));
    expect(db.userVersion, comicNotesSchemaVersion);
    catalog.saveDocumentEdition(const DocumentId('a'), '自制全彩');
    expect(catalog.entries.single.edition, '自制全彩');
  });
  test('recognized combinations do not become series names', () {
    for (final name in [
      'Series 台版 彩版第1卷.cbz',
      'Series_01[台版][彩版].pdf',
      'Series 第1卷（台版）（彩版）',
    ]) {
      final parsed = ImportTitle.parse(name);
      expect(parsed.series, 'Series', reason: name);
      expect(parsed.edition, '台版 · 彩版');
      expect(parsed.number, 1);
    }
    expect(ImportTitle.forScan('Series_02.cbz', 'Series（彩版）').edition, '彩版');
    expect(normalizeDocumentEdition('彩版 / 臺版 / 彩版'), '台版 · 彩版');
    expect(() => normalizeDocumentEdition('a' * 81), throwsArgumentError);
    expect(ImportTitle.parse('20世纪少年').series, '20世纪少年');
    expect(ImportTitle.forScan('02.cbz', 'Series[台版][彩版]').edition, '台版 · 彩版');
  });
  test('edition display splits known variants and preserves custom labels', () {
    expect(
      buildEditionLabels(
        '臺版 東立／彩版 · 民間版 · 首刷 (讀者版)',
        fileName: '作品 第01卷 4k [雙頁][東立].cbz',
        publisher: '尖端出版',
      ),
      ['台版', '东立', '彩版', '民间', '首刷 (讀者版)', '双页', '4K', '尖端'],
    );
    expect(buildEditionLabels(null, fileName: '东立传奇 14KB 第 1 卷.cbz'), isEmpty);
    expect(buildEditionLabels('附录 · [台版 / 彩版][4K] · 首刷 (读者版)'), [
      '附录',
      '台版',
      '彩版',
      '4K',
      '首刷 (读者版)',
    ]);
    expect(
      withoutEditionTagSuffix('第 1 卷 · 追逐星星 [全彩][單頁].cbz'),
      '第 1 卷 · 追逐星星.cbz',
    );
    expect(withoutEditionTagSuffix('第 1 卷 [外传]'), '第 1 卷 [外传]');
    final catalog = MemoryLibraryCatalog([entry('suffix')]);
    catalog.saveDocumentEdition(const DocumentId('suffix'), null);
    expect(
      editionLabelsForEntry(catalog.entries.single, publisher: '東立'),
      isEmpty,
    );
  });
  testWidgets('edition chips use shorter text and retain the full label', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 54,
                child: EditionTags.labels(['台版', '日版'], compact: true),
              ),
              EditionTags.labels(['电子版', '扫描', '扫描版', '东立', '收藏家修订版']),
            ],
          ),
        ),
      ),
    );
    for (final (label, shortLabel) in [
      ('台版', '台'),
      ('日版', '日'),
      ('电子版', '电'),
      ('扫描', '扫'),
      ('扫描版', '扫'),
    ]) {
      final tooltip = find.byTooltip(label);
      expect(tooltip, findsOneWidget);
      final chip = find.descendant(
        of: tooltip,
        matching: find.text(shortLabel),
      );
      expect(chip, findsOneWidget);
      expect(tester.widget<Text>(chip).semanticsLabel, label);
    }
    expect(find.text('+1'), findsNothing);
    expect(find.text('东立'), findsOneWidget);
    expect(find.text('收藏家修订版'), findsOneWidget);
  });

  testWidgets(
    'edition dialog combines presets and custom labels, and explicitly clears',
    (tester) async {
      final catalog = MemoryLibraryCatalog([entry('a')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => editDocumentEdition(
                  context,
                  catalog,
                  catalog.entries.single,
                ),
                child: const Text('设置版本'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('设置版本'));
        await tester.pumpAndSettle();
      }

      Finder chip(String label) =>
          find.byKey(ValueKey('edition-preset-$label'));
      final custom = find.byKey(const ValueKey('edition-custom-tags'));
      await open();
      expect(tester.widget<EditionTag>(chip('台版')).selected, isTrue);
      expect(tester.widget<EditionTag>(chip('4K')).selected, isTrue);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.editionIsManual, isFalse);
      expect(editionLabelsForEntry(catalog.entries.single), contains('4K'));
      await open();
      await tester.tap(chip('台版'));
      await tester.tap(chip('日版'));
      await tester.tap(chip('东立'));
      await tester.tap(chip('双页'));
      await tester.enterText(custom, '特装版，修订版');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final saved = normalizeDocumentEdition('日版 · 东立 · 双页 · 4K · 特装版 · 修订版');
      expect(catalog.entries.single.edition, saved);
      await open();
      expect(tester.widget<EditionTag>(chip('双页')).selected, isTrue);
      await tester.tap(chip('双页'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.edition, saved);

      await open();
      await tester.enterText(custom, 'x' * 81);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('版本名称不能超过 80 个字符'), findsOneWidget);
      expect(catalog.entries.single.edition, saved);
      await tester.tap(find.byKey(const ValueKey('edition-clear')));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.edition, isNull);
      expect(catalog.entries.single.editionIsManual, isTrue);
      expect(fileEdition(catalog.entries.single), isNull);
    },
  );

  testWidgets('editing retains existing edition aliases and custom labels', (
    tester,
  ) async {
    final catalog = MemoryLibraryCatalog([entry('a')]);
    final id = catalog.entries.single.document.id;
    catalog.saveDocumentEdition(id, '民间版 · 黑白版 · [東立][4K] · 附录版');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  editDocumentEdition(context, catalog, catalog.entries.single),
              child: const Text('设置版本'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('设置版本'));
    await tester.pumpAndSettle();
    for (final label in ['民间', '黑白', '东立', '4K']) {
      expect(
        tester
            .widget<EditionTag>(find.byKey(ValueKey('edition-preset-$label')))
            .selected,
        isTrue,
      );
    }
    await tester.tap(find.byKey(const ValueKey('edition-preset-单页')));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      catalog.entries.single.edition,
      normalizeDocumentEdition('民间版 · 黑白版 · 東立 · 4K · 附录版 · 单页'),
    );
  });
}
