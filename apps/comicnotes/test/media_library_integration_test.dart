import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/library/shelf_grid.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _seriesId = SeriesId('cinematic-library-series');
const _title = '海与群星';

LibraryEntry _entry(int number, {String edition = '台版', bool read = false}) {
  final id = DocumentId('$edition-$number');
  return LibraryEntry(
    series: Series(
      id: _seriesId,
      title: _title,
      author: '林远 · 陈望',
      description: '穿过群岛与灯塔，记录漫长旅程里每一次相遇。',
    ),
    publication: Publication(
      id: PublicationId('volume-$number'),
      seriesId: _seriesId,
      title: '第 $number 卷',
      number: number,
      sortOrder: number,
    ),
    document: Document(
      id: id,
      format: DocumentFormat.cbz,
      title: '$_title $number',
      fingerprint: 'fixture-${id.value}',
      pageCount: 20,
    ),
    edition: edition,
    editionIsManual: true,
    progress: read
        ? DocumentProgress(
            documentId: id,
            pageId: PageId('${id.value}-7'),
            pageIndex: 7,
            updatedAt: DateTime.utc(2026, 11, 18),
          )
        : null,
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  // Leave room for the detail screen's floating app bar.
  await Scrollable.ensureVisible(tester.element(finder), alignment: .3);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _style(WidgetTester tester, String label) async {
  await _tap(tester, find.byKey(const ValueKey('series-display-settings')));
  await _tap(tester, find.text(label));
}

void main() {
  testWidgets(
    'media browsing keeps the original home and library destinations independent',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final original = [_entry(1), _entry(3, read: true)];
      final catalog = MemoryLibraryCatalog(original)
        ..setWantToRead(_seriesId, true);
      final preferences = AppPreferencesStore()..setLibraryCoverWidth(200);
      addTearDown(preferences.dispose);
      var opens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opens++;
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();

      final home = find.byType(LibraryHome);
      Finder sidebar(String label) => find.descendant(
        of: find.byType(LibrarySidebar),
        matching: find.text(label),
      );
      expect(preferences.value.startupPage, AppStartupPage.home);
      expect(home, findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.coverShelves);

      preferences
        ..setHomeLayout(HomeLayout.readingFocus)
        ..setHomeCoverWidth(128);
      await tester.pumpAndSettle();
      final recentPoster = find.byKey(
        const ValueKey('home-recent-added:cinematic-library-series'),
      );
      final originalPosterWidth = tester.getSize(recentPoster).width;
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      expect(tester.widget<LibraryHome>(home).coverWidth, 128);

      await _tap(tester, sidebar('媒体库'));
      expect(home, findsNothing);
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      final mediaPoster = find.byKey(
        const ValueKey('media-poster-cinematic-library-series'),
      );
      final originalMediaWidth = tester.getSize(mediaPoster).width;
      await _tap(tester, find.byTooltip('媒体库封面尺寸'));
      await _tap(
        tester,
        find.ancestor(
          of: find.text('特大封面'),
          matching: find.byType(CheckedPopupMenuItem<double>),
        ),
      );
      expect(preferences.value.mediaLibraryCoverWidth, 240);
      expect(
        tester.getSize(mediaPoster).width,
        greaterThan(originalMediaWidth),
      );

      await _tap(tester, sidebar('主页'));
      expect(home, findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      expect(tester.widget<LibraryHome>(home).coverWidth, 128);
      expect(
        tester.getSize(recentPoster).width,
        closeTo(originalPosterWidth, .01),
      );
      expect(
        find.byKey(
          const ValueKey('home-reading-feature:cinematic-library-series'),
        ),
        findsOneWidget,
      );
      for (final label in ['继续阅读', '欲读清单', '最近加入']) {
        expect(
          find.descendant(of: home, matching: find.text(label)),
          findsWidgets,
        );
      }

      await _tap(tester, sidebar('全部'));
      expect(home, findsNothing);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<ShelfGrid>(find.byType(ShelfGrid)).coverWidth, 200);
      expect(preferences.value.homeLayout, HomeLayout.readingFocus);
      expect(preferences.value.homeCoverWidth, 128);
      expect(preferences.value.libraryCoverWidth, 200);
      expect(preferences.value.mediaLibraryCoverWidth, 240);
      expect(catalog.entries, original);
      expect(opens, 0, reason: 'Browsing destinations must not open comics');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'cinematic detail preserves edition filtering, paging and classic layout',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final original = [
        for (var i = 1; i <= 14; i++) _entry(i, read: i == 3),
        _entry(3, edition: '日版'),
      ];
      final catalog = MemoryLibraryCatalog(original);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesResourceOverviewPosition(SeriesInfoPosition.hidden)
        ..setSeriesDescriptionPosition(SeriesInfoPosition.hidden);
      addTearDown(preferences.dispose);
      var opens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opens++;
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );
      expect(find.byType(SeriesCinematicHero), findsNothing);
      await _style(tester, '沉浸详情');
      expect(preferences.value.seriesDetailStyle, SeriesDetailStyle.cinematic);
      expect(find.byType(SeriesCinematicHero), findsOneWidget);
      expect(find.byType(SeriesVolumeRail), findsOneWidget);
      expect(find.textContaining('穿过群岛'), findsNothing);
      expect(
        find.byKey(const ValueKey('series-resource-overview')),
        findsNothing,
      );
      await _style(tester, '画廊 · 小封面');
      expect(
        preferences.value.seriesCinematicVolumeLayout,
        SeriesVolumeLayout.gallerySmall,
      );
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.adaptive);

      await _tap(
        tester,
        find.byKey(const ValueKey('series-edition-filter-menu')),
      );
      await _tap(tester, find.byKey(const ValueKey('series-edition-tag-台版')));
      await _tap(tester, find.text('应用'));
      final rail = tester.widget<SeriesVolumeRail>(
        find.byType(SeriesVolumeRail),
      );
      expect(rail.itemCount, 10);
      expect(rail.itemWidth, 104);
      expect(
        find.byKey(const ValueKey('series-cinematic-page-range')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(('series-volume-caption', DocumentId('台版-1'))),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.byTooltip('多选'));
      await _tap(tester, find.text('全选筛选结果'));
      expect(find.text('已选 14 项'), findsOneWidget);
      await _tap(tester, find.byTooltip('退出多选'));
      await _tap(tester, find.byTooltip('下一组卷册'));
      expect(
        tester
            .widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail))
            .itemCount,
        4,
      );
      expect(find.byKey(const ValueKey(DocumentId('台版-11'))), findsOneWidget);
      await _style(tester, '经典详情');
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.adaptive);
      expect(
        find.byKey(
          const ValueKey(('series-volume-caption', DocumentId('台版-11'))),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey(DocumentId('台版-11'))), findsOneWidget);
      expect(find.byKey(const ValueKey(DocumentId('日版-3'))), findsNothing);
      expect(catalog.entries, original);
      expect(opens, 0, reason: 'Changing styles or pages must not open comics');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'media library enters the same series and resumes the same note source',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final catalog = MemoryLibraryCatalog([
        _entry(1),
        _entry(3, read: true),
        _entry(3, edition: '日版'),
      ]);
      final preferences = AppPreferencesStore()
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      final notes = MemoryAnnotationStore();
      final documentId = const DocumentId('台版-3');
      notes.save(
        Annotation(
          id: 'retained-note',
          documentId: documentId,
          pageId: '${documentId.value}-7',
          pageIndex: 7,
          kind: AnnotationKind.pageNote,
          body: '仍属于原来的这一页。',
          createdAt: DateTime.utc(2026, 11, 18),
          updatedAt: DateTime.utc(2026, 11, 18),
        ),
      );
      final opened = <DocumentId>[];
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: notes,
          appPreferences: preferences,
          openDocument: (id) async {
            opened.add(id);
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('媒体库'));
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(opened, isEmpty);
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );
      expect(find.byType(SeriesCinematicHero), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SeriesDetailHeader),
          matching: find.textContaining('第 8 / 20 页'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
      expect(opened, [documentId]);
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      expect(
        catalog.entries
            .singleWhere((e) => e.document.id == documentId)
            .progress!
            .pageIndex,
        7,
      );
      expect(notes.forDocument(documentId).single.id.value, 'retained-note');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

class _Pages extends ComicDocument {
  _Pages(this.id);
  @override
  final DocumentId id;
  @override
  String get fingerprint => 'fixture-${id.value}';
  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );
  @override
  late final pages = [
    for (var i = 0; i < 20; i++)
      ComicPage(
        id: PageId('${id.value}-$i'),
        index: i,
        name: '$i.png',
        size: _image.length,
        locator: SourcePageLocator(
          entryName: '$i.png',
          entryOccurrence: 0,
          archiveOrder: i,
          uncompressedSize: _image.length,
          crc32: 0,
        ),
      ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => _image;
  @override
  void close() {}
}
