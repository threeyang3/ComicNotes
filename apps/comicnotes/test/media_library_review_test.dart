import 'package:comicnotes/features/library/media_library_filter.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/media_library_view_state.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryEntry _entry(
  String id, {
  String? seriesId,
  String? title,
  String? publicationId,
  int pageCount = 40,
  int addedDay = 1,
  int? readDay,
}) => LibraryEntry(
  series: Series(
    id: SeriesId(seriesId ?? id),
    title: title ?? seriesId ?? id,
    publicationStatus: PublicationStatus.ongoing,
  ),
  publication: Publication(
    id: PublicationId(publicationId ?? id),
    seriesId: SeriesId(seriesId ?? id),
    title: '第 1 卷',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: pageCount,
    createdAt: DateTime.utc(2026, 1, 1).add(Duration(days: addedDay)),
  ),
  progress: readDay == null
      ? null
      : DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: 7,
          updatedAt: DateTime.utc(2026, 3, readDay),
        ),
);

Widget _app(
  List<SeriesSummary> series, {
  MediaLibraryViewState? viewState,
  Map<String, dynamic>? Function(String)? metadataFor,
  AppPreferences preferences = const AppPreferences(),
  ValueChanged<LibraryEntry>? onRead,
  ValueChanged<SeriesSummary>? onDetails,
  TargetPlatform platform = TargetPlatform.macOS,
  bool dark = false,
  double scale = 1,
  bool mediaVisible = true,
}) => MaterialApp(
  theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: mediaVisible
        ? MediaLibraryScreen(
            series: series,
            wantToRead: const {},
            viewState: viewState,
            metadataFor: metadataFor,
            metadataRevision: 0,
            preferences: preferences,
            onRead: onRead,
            onShowSeries: onDetails ?? (_) {},
          )
        : const Center(child: Text('全局搜索占位')),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Finder _key(String value) => find.byKey(ValueKey(value));

ScrollController _scroll(WidgetTester tester) =>
    tester.widget<CustomScrollView>(_key('media-library-scroll')).controller!;

Future<void> _tap(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: .4);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'media search, filters, sorting and scroll survive navigation away',
    (tester) async {
      _size(tester, const Size(1000, 700));
      final state = MediaLibraryViewState(expanded: true);
      final series = summarizeSeries([
        for (var i = 0; i < 60; i++)
          _entry(
            'book-${i.toString().padLeft(2, '0')}',
            title: '海边 ${i.toString().padLeft(2, '0')}',
            addedDay: i,
          ),
        _entry('other', title: '山间故事'),
      ]);
      Map<String, dynamic> metadata(String id) => {
        'tags': [
          id == 'other' || int.parse(id.substring(5)).isEven ? '冒险' : '日常',
        ],
      };
      Widget app({bool visible = true}) => _app(
        series,
        viewState: state,
        metadataFor: metadata,
        mediaVisible: visible,
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.enterText(_key('media-search'), '海边');
      await tester.pumpAndSettle();
      await _tap(tester, _key('media-category-unread'));
      await _tap(tester, _key('media-sort'));
      await _tap(tester, _key('media-sort-title'));
      await _tap(tester, _key('media-tag-冒险'));
      expect(find.text('30 部作品'), findsOneWidget);
      await tester.drag(_key('media-library-scroll'), const Offset(0, -650));
      await tester.pumpAndSettle();
      final offset = _scroll(tester).offset;
      expect(offset, greaterThan(100));
      expect(state.scrollOffset, closeTo(offset, 1));

      await tester.pumpWidget(app(visible: false));
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(find.text('全局搜索占位'), findsOneWidget);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(_scroll(tester).offset, closeTo(offset, 1));
      expect(state.filter.query, '海边');
      expect(state.filter.category, MediaLibraryCategory.unread);
      expect(state.filter.tag, '冒险');
      expect(state.filter.sort, MediaLibrarySort.title);
      expect(state.expanded, isTrue);
      _scroll(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_key('media-search')).controller!.text,
        '海边',
      );
      expect(find.text('30 部作品'), findsOneWidget);
      expect(
        tester.widgetList<CNPosterCard>(find.byType(CNPosterCard)).first.title,
        '海边 00',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      '320px filters remain usable at 2.5x text (${dark ? 'dark' : 'light'})',
      (tester) async {
        _size(tester, const Size(320, 500));
        final state = MediaLibraryViewState();
        await tester.pumpWidget(
          _app(
            summarizeSeries([_entry('narrow', title: '长一点的漫画作品名')]),
            viewState: state,
            dark: dark,
            scale: 2.5,
            metadataFor: (_) => {
              'tags': ['冒险'],
              'releaseDate': '2004年5月',
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(_key('media-tag-冒险'), findsNothing);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('media-toggle-filters'));
        await _tap(tester, _key('media-tag-冒险'));
        await _tap(tester, _key('media-year-2004'));
        expect(state.filter.tag, '冒险');
        expect(state.filter.year, 2004);
        expect(find.text('1 部作品'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tap(tester, _key('media-toggle-filters'));
        expect(_key('media-tag-冒险'), findsNothing);
        final filter = find.byTooltip('筛选（2）');
        expect(filter.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: filter, matching: find.text('2')),
          findsOneWidget,
        );
        expect(state.expanded, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unprepared reading progress shows an unknown page count', (
    tester,
  ) async {
    _size(tester, const Size(1000, 900));
    await tester.pumpWidget(
      _app(
        summarizeSeries([_entry('unknown', pageCount: 0, readDay: 5)]),
        viewState: MediaLibraryViewState(expanded: false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('阅读中 · 页数未知'), findsOneWidget);
    expect(find.text('阅读中 · 0%'), findsNothing);
    expect(
      tester.widget<CNPosterCard>(find.byType(CNPosterCard)).progress,
      isNull,
    );
    expect(
      find.descendant(
        of: find.byType(CNPosterCard),
        matching: find.byType(CNProgressBar),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'reading uses a separate accessible footer on ${platform.name}',
      (tester) async {
        _size(tester, const Size(1000, 900));
        final lastRead = _entry(
          'exact-version',
          seriesId: 'work',
          publicationId: 'volume-one',
          readDay: 7,
        );
        final series = summarizeSeries([
          _entry(
            'other-version',
            seriesId: 'work',
            publicationId: 'volume-one',
          ),
          lastRead,
        ]);
        final reads = <LibraryEntry>[];
        final details = <SeriesSummary>[];
        await tester.pumpWidget(
          _app(
            series,
            viewState: MediaLibraryViewState(expanded: false),
            platform: platform,
            onRead: reads.add,
            onDetails: details.add,
          ),
        );
        await tester.pumpAndSettle();
        final button = _key('media-read-work');
        await Scrollable.ensureVisible(tester.element(button), alignment: .5);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: find.byType(CNPosterCard), matching: button),
          findsNothing,
        );
        expect(
          tester.getRect(button).top,
          greaterThanOrEqualTo(
            tester.getRect(find.byType(CNPosterCard)).bottom,
          ),
        );
        expect(
          tester.getSize(button).height,
          closeTo(platform == TargetPlatform.iOS ? 44 : 32, .01),
        );
        await _tap(tester, button);
        expect(reads.single, same(lastRead));
        expect(reads.single.progress!.pageIndex, 7);
        expect(details, isEmpty);
        await _tap(tester, find.byType(CNPosterCard));
        expect(details.single, same(series.single));
        expect(reads, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'media poster width changes independently of the original library',
    (tester) async {
      _size(tester, const Size(1100, 900));
      final series = summarizeSeries([_entry('width')]);
      final state = MediaLibraryViewState(expanded: false);
      const original = AppPreferences(
        libraryCoverWidth: 128,
        mediaLibraryCoverWidth: 160,
      );
      Future<double> width(AppPreferences preferences) async {
        await tester.pumpWidget(
          _app(series, viewState: state, preferences: preferences),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byType(CNPosterCard)).width;
      }

      final first = await width(original);
      final changedLibrary = original.copyWith(libraryCoverWidth: 240);
      expect(await width(changedLibrary), closeTo(first, .01));
      expect(
        await width(changedLibrary.copyWith(mediaLibraryCoverWidth: 240)),
        greaterThan(first),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
