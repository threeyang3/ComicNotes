import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/document_edition_editor.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/series_resource_overview.dart';
import 'package:comicnotes/features/library/series_volume_editions.dart';
import 'package:comicnotes/features/reader/reader_volume_sequence.dart';

import 'database_schema_fixture.dart';

LibraryEntry entry(
  String id, {
  String? fingerprint,
  String fileName = 'Series 第01卷[台版][4K].cbz',
}) => LibraryEntry(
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
    fingerprint: fingerprint,
    title: 'Series 台版第1卷',
    originalFilename: fileName,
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
  test(
    'publisher identity groups ordinary files despite changes in credits',
    () {
      LibraryEntry volume(
        int number,
        String id,
        String edition, {
        String? publisher,
      }) => LibraryEntry(
        series: Series(id: const SeriesId('s'), title: 'Series'),
        publication: Publication(
          id: PublicationId(id),
          seriesId: const SeriesId('s'),
          title: '第 $number 卷',
          number: number,
        ),
        document: entry(id).document,
        edition: edition,
        editionPublisher: publisher,
      );
      final first = volume(1, 'a', '台版 · 东立 · 译者甲 · 扫描版');
      final second = volume(2, 'b', '台版 · 王乙 · 电子版', publisher: '東立出版社');
      final otherPublisher = volume(2, 'c', '台版 · 尖端 · 译者丙');
      final collector = volume(2, 'd', '台版 · 东立 · 珍藏版');
      final entries = [first, second, otherPublisher, collector];

      expect(editionLabelsForEntry(first), ['台版', '东立', '扫描版', '4K']);
      expect(editionLabelsForEntry(second), ['台版', '电子版', '4K', '东立']);
      expect(editionIdentityLabel(first), '东立');
      expect(editionIdentityLabel(second), '东立');
      expect(editionIdentityLabel(collector), '东立 · 珍藏版');
      expect(
        ReaderVolumeSequence(entries, first).next!.preferred(first),
        second,
      );
      final overview = SeriesResourceOverview(
        entries,
        availableLocalDocuments: const {},
      );
      expect(
        overview.editions
            .singleWhere((edition) => edition.edition == '东立')
            .entries,
        [first, second],
      );
      final filters = seriesEditionOptions(
        entries,
      ).map((option) => option.label);
      expect(filters, isNot(anyElement(isIn(['译者甲', '王乙', '译者丙']))));
    },
  );
  test('only fan editions use source credits as version tags', () {
    final stored = editionWithSourceTranslation(
      null,
      fileName: 'Series 第 1 卷 [民間版].cbz',
      translator: '汉化组甲',
    );
    expect(stored, contains('译者：汉化组甲'));
    expect(
      editionWithSourceTranslation(
        '台版',
        fileName: 'Series 第 1 卷.cbz',
        translator: '正式译者',
      ),
      '台版',
    );
    final base = entry('fan');
    LibraryEntry fan(String? edition) => LibraryEntry(
      series: base.series,
      publication: base.publication,
      document: base.document,
      edition: edition,
      editionIsManual: true,
      editionPublisher: '原作品出版社',
    );
    expect(editionLabelsForEntry(fan(stored)), ['民间', '汉化组甲']);
    expect(
      editionIdentityLabel(fan(stored)),
      isNot(editionIdentityLabel(fan('民间 · 汉化组乙'))),
    );
  });
  test('fan source group and existing publisher persist in the catalog', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db);
    final source = entry('a', fingerprint: 'manga-fingerprint');
    catalog.add(source);
    expect(
      fillComicSourceMetadata(
        catalog,
        source.document.id,
        source.document.fingerprint!,
        const ComicInfo(edition: '民间', publisher: '原版出版社', translator: '样本翻译组'),
      ),
      isTrue,
    );
    final reopened = SqliteLibraryCatalog(db).entries.single;
    expect(reopened.editionPublisher, '原版出版社');
    expect(editionIdentityForEntry(reopened).translatorGroup, '样本翻译组');
  });
  test(
    'backfills a legacy fan credit while respecting manual edition labels',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      const fileInfo = ComicInfo(edition: '民间', translator: '样本翻译组');
      for (final (manual, hasCredit) in [
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ]) {
        final fingerprint = (manual ? 'b' : 'a') * 64;
        final source = entry(
          'legacy-$manual-$hasCredit',
          fingerprint: fingerprint,
        );
        final id = source.document.id;
        catalog.add(source);
        expect(
          catalog.fillSourceEditorial(
            id,
            {
              EditorialField.edition: '民间 · 彩版',
              if (hasCredit) EditorialField.translator: fileInfo.translator,
            },
            fingerprint: fingerprint,
            replaceInferredTitle: false,
          ),
          isTrue,
        );
        if (manual) catalog.saveDocumentEdition(id, '民间 · 彩版');
        final before = catalog.browseDocument(id)!.edition;
        // The result counts all book fields. A manual edition locks the
        // label, while an absent translator can still be filled once.
        expect(
          fillComicSourceMetadata(catalog, id, fingerprint, fileInfo),
          !manual || !hasCredit,
        );
        final saved = SqliteLibraryCatalog(db).browseDocument(id)!;
        expect(saved.editionIsManual, manual);
        if (manual) expect(saved.edition, before);
        expect(
          catalog.editorialContent(id)?.metadata[EditorialField.translator],
          fileInfo.translator,
        );
        expect(editionLabelsForEntry(saved), containsAll(['民间', '彩版']));
        expect(
          editionIdentityForEntry(saved).translatorGroup,
          manual ? null : '样本翻译组',
        );
        expect(
          fillComicSourceMetadata(catalog, id, fingerprint, fileInfo),
          isFalse,
        );
      }
    },
  );
  test('structured metadata replaces an earlier folder inference', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db);
    final cases = [
      (
        '民间 · 样本汉化组',
        const ComicInfo(publisher: '東立出版社', translator: '官方译者'),
        '东立',
      ),
      ('珍藏版', const ComicInfo(edition: '普通版', publisher: '尖端'), '尖端'),
    ];
    for (final (index, (inferred, info, identity)) in cases.indexed) {
      final fingerprint = (index == 0 ? 'c' : 'd') * 64;
      final source = entry(
        'directory-$index',
        fingerprint: fingerprint,
        fileName: index == 0
            ? 'Series 第01卷[民间][样本汉化组].cbz'
            : 'Series 第01卷[珍藏版].cbz',
      );
      final id = source.document.id;
      catalog.add(source);
      catalog.saveDocumentEdition(id, inferred, manual: false);
      expect(fillComicSourceMetadata(catalog, id, fingerprint, info), isTrue);
      final saved = catalog.browseDocument(id)!;
      expect(saved.editionIsManual, isFalse);
      expect(editionIdentityLabel(saved), identity);
      expect(editionIdentityForEntry(saved).translatorGroup, isNull);
      expect(editionLabelsForEntry(saved), isNot(contains('珍藏版')));
      expect(
        catalog.editorialContent(id)?.metadata[EditorialField.edition],
        info.edition,
      );
    }
  });
  test(
    'unrelated source metadata preserves the original edition and directory labels',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final fingerprint = 'e' * 64;
      final source = entry(
        'separate-edition',
        fingerprint: fingerprint,
        fileName: 'Series 第01卷.cbz',
      );
      final id = source.document.id;
      catalog.add(source);
      catalog.saveDocumentEdition(id, '东立 · 珍藏版', manual: false);
      expect(
        fillComicSourceMetadata(
          catalog,
          id,
          fingerprint,
          const ComicInfo(edition: '台版'),
        ),
        isTrue,
      );
      expect(catalog.browseDocument(id)?.edition, '东立 · 台版 · 珍藏版');
      expect(
        catalog.editorialContent(id)?.metadata[EditorialField.edition],
        '台版',
      );
      expect(
        fillComicSourceMetadata(
          catalog,
          id,
          fingerprint,
          const ComicInfo(summary: '作品简介'),
        ),
        isTrue,
      );
      expect(catalog.browseDocument(id)?.edition, '东立 · 台版 · 珍藏版');
      expect(
        catalog.editorialContent(id)?.metadata[EditorialField.edition],
        '台版',
      );
      expect(catalog.libraryEditorialFields(id)[EditorialField.edition], '台版');
    },
  );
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
