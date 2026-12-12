import 'package:comicnotes/features/library/add_publication_dialog.dart';
import 'package:comicnotes/features/library/library_sections.dart';
import 'package:comicnotes/features/library/shelf_browse_snapshot.dart';
import 'package:comicnotes/features/library/shelf_management.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

LibrarySections _sections({
  bool showArt = true,
  bool showNovels = true,
  bool enabled = true,
}) => LibrarySections(
  hasPrivacy: false,
  showArtbookSection: showArt,
  showLightNovelSection: showNovels,
  lightNovelsEnabled: enabled,
  isLightNovelSeries: (id) => id.value == 'mixed',
);

LibraryEntry _book(
  String id, {
  String series = 'mixed',
  PublicationType type = PublicationType.volume,
  DocumentFormat format = DocumentFormat.epub,
}) => LibraryEntry(
  series: Series(id: SeriesId(series), title: 'Atlas'),
  publication: Publication(
    id: PublicationId(id),
    seriesId: SeriesId(series),
    title: id,
    type: type,
  ),
  document: Document(
    id: DocumentId(id),
    title: id,
    format: format,
    pageCount: 1,
  ),
);

class _Catalog extends SqliteLibraryCatalog {
  _Catalog(super.database);
  @override
  List<LibraryEntry> get entries =>
      throw StateError('Unexpected full page load');
  @override
  List<LibraryEntry> get summaryEntries =>
      throw StateError('Unexpected full browse');
}

void main() {
  final cbz = _book('comic', format: DocumentFormat.cbz);
  final art = _book('art', type: PublicationType.artbook);
  final ref = _book('fan', type: PublicationType.fanbook);
  final novel = _book('novel');
  final other = _book('other', series: 'other');
  final entries = [cbz, art, ref, novel, other];

  test('mixed series are filtered by format and type before category', () {
    final all = _sections();
    expect(all.visibleEntries(entries), same(entries));
    expect(all.browseEntries('全部', entries), [cbz, other]);
    expect(all.browseEntries('漫画', entries, includeRelatedReferences: true), [
      cbz,
      ref,
      other,
    ]);
    expect(all.browseEntries('画集', entries), [art, ref]);
    expect(all.browseEntries('轻小说', entries), [novel]);
    expect(_sections(enabled: false).browseEntries('全部', entries), [
      cbz,
      novel,
      other,
    ]);
    final hidden = _sections(showArt: false, showNovels: false);
    for (final section in ['全部', '所有作品', 'tag:1']) {
      expect(hidden.browseEntries(section, entries), [cbz, other]);
    }
    expect(hidden.browseEntries('shelf:1', entries), same(entries));
  });

  test('hidden links fall back to home and files remember their subpage', () {
    final hidden = _sections(showArt: false, showNovels: false);
    for (final name in ['画集', '轻小说', '隐私空间']) {
      expect(hidden.resolve(name, management: true, fileSection: '已下载'), (
        section: '主页',
        management: false,
      ));
    }
    expect(hidden.resolve('文件', management: false, fileSection: '网盘来源'), (
      section: '网盘来源',
      management: false,
    ));
    expect(LibrarySections.usesMediaLayout('全部', false), isTrue);
    expect(LibrarySections.usesMediaLayout('全部', true), isFalse);
    for (final name in ['主页', '搜索', '设置', '网盘来源', '轻小说']) {
      expect(
        LibrarySections.usesShelfRows(
          name,
          showsMedia: false,
          hasSources: true,
        ),
        isFalse,
      );
    }
    expect(
      LibrarySections.usesShelfRows(
        'shelf:1',
        showsMedia: false,
        hasSources: true,
      ),
      isTrue,
    );
  });

  test(
    'shelf rows never expose an incomplete write or outlive their listener',
    () async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      catalog.add(cbz);
      var notices = 0;
      final shelf = ShelfBrowseSnapshot(catalog, onChanged: () => notices++);
      addTearDown(shelf.clear);
      final before = shelf.read();
      db.execute("BEGIN; UPDATE series SET title='draft';");
      expect(shelf.read(), same(before));
      await Future<void>.delayed(Duration.zero);
      expect(notices, 0);
      db.execute('ROLLBACK');
      await Future<void>.delayed(Duration.zero);
      expect(notices, 1);
      expect(shelf.read().single.series.title, 'Atlas');
      db.execute("BEGIN; UPDATE series SET title='final'; COMMIT;");
      await Future<void>.delayed(Duration.zero);
      expect(notices, 2);
      expect(shelf.read().single.series.title, 'final');
      db.execute("UPDATE series SET title='next'");
      shelf.clear();
      await Future<void>.delayed(Duration.zero);
      expect(notices, 2);
      expect(shelf.read().single.series.title, 'next');
    },
  );

  test(
    'manual additions match a public title without loading every volume',
    () {
      final catalog = _Catalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      catalog.add(cbz);
      const draft = PublicationDraft(
        series: 'ATLAS',
        title: 'New',
        author: '',
        pageCount: 10,
        format: DocumentFormat.cbz,
      );
      addLibraryPublication(catalog, draft, isPublic: (_) => false);
      final public = catalog.importableSeries().singleWhere(
        (s) => s.id != cbz.series.id,
      );
      expect(catalog.summariesForSeries(cbz.series.id), hasLength(1));
      addLibraryPublication(
        catalog,
        draft,
        isPublic: (id) => id != cbz.series.id,
        publicationType: PublicationType.artbook,
      );
      expect(
        catalog.summariesForSeries(public.id).map((e) => e.publication.type),
        unorderedEquals([PublicationType.volume, PublicationType.artbook]),
      );
    },
  );

  testWidgets('creation and rename share trim, validation, return and cancel', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    final title = requestShelfTitle(context);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '  ');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('请输入书架名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '  书架一  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(await title, '书架一');
    final renamed = requestShelfTitle(context, initialTitle: '书架一');
    await tester.pumpAndSettle();
    expect(find.text('书架一'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await renamed, isNull);
  });
}
