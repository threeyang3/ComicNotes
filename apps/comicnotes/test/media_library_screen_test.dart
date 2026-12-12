import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/media_library_filter.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/media_library_view_state.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryEntry _entry(String id, {String? seriesId, int? readDay}) =>
    LibraryEntry(
      series: Series(
        id: SeriesId(seriesId ?? id),
        title: seriesId ?? id,
        author: '作者 $id',
      ),
      publication: Publication(
        id: PublicationId(id),
        seriesId: SeriesId(seriesId ?? id),
        title: '$id 卷册',
      ),
      document: Document(
        id: DocumentId(id),
        format: DocumentFormat.cbz,
        pageCount: 40,
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      progress: readDay == null
          ? null
          : DocumentProgress(
              documentId: DocumentId(id),
              pageIndex: 7,
              updatedAt: DateTime.utc(2026, 2, readDay),
            ),
    );

Widget _app(
  List<SeriesSummary> series, {
  Map<String, dynamic>? Function(String)? metadataFor,
  num? Function(int)? personalRatingFor,
  List<String>? Function(int)? personalTagsFor,
  int metadataRevision = 0,
  AppPreferences preferences = const AppPreferences(),
  ValueChanged<LibraryEntry>? onRead,
  ValueChanged<SeriesSummary>? onDetails,
  ValueChanged<SeriesSummary>? onToggleWantToRead,
  Set<SeriesId> wanted = const {},
  bool dark = false,
  double scale = 1,
  TargetPlatform platform = TargetPlatform.macOS,
  String title = '媒体库',
  Widget? emptyState,
  List<Widget> extraActions = const [],
  bool showWantedCategory = true,
  MediaLibraryViewState? viewState,
  MediaLibraryLayoutBuilder? desktopLayout,
}) => MaterialApp(
  theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(platform: platform),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(
      body: MediaLibraryScreen(
        key: const ValueKey('media-library'),
        series: series,
        wantToRead: wanted,
        title: title,
        emptyState: emptyState,
        extraActions: extraActions,
        showWantedCategory: showWantedCategory,
        metadataFor: metadataFor,
        personalRatingFor: personalRatingFor,
        personalTagsFor: personalTagsFor,
        metadataRevision: metadataRevision,
        preferences: preferences,
        onRead: onRead,
        onShowSeries: onDetails ?? (_) {},
        onToggleWantToRead: onToggleWantToRead,
        viewState: viewState,
        desktopLayout: desktopLayout,
      ),
    ),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets(
    'search waits for the last edit, while clearing text is immediate',
    (tester) async {
      final series = summarizeSeries([
        _entry('海边'),
        _entry('海底'),
        _entry('山间'),
      ]);
      final state = MediaLibraryViewState();
      await tester.pumpWidget(_app(series, viewState: state));
      final search = _key('media-search');
      await tester.enterText(search, '海');
      await tester.pump(const Duration(milliseconds: 80));
      await tester.enterText(search, '海边');
      await tester.pump(const Duration(milliseconds: 119));
      expect(state.filter.query, isEmpty);
      expect(find.text('3 部作品'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(state.filter.query, '海边');
      expect(find.text('1 部作品'), findsOneWidget);
      expect(_key('media-poster-海边'), findsOneWidget);
      await tester.enterText(search, '山');
      await tester.enterText(search, '');
      await tester.pump();
      expect(find.text('3 部作品'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      expect(state.filter.query, isEmpty);
    },
  );

  testWidgets(
    'category changes flush typing and clear filters cancels pending edits',
    (tester) async {
      final series = summarizeSeries([
        _entry('海边'),
        _entry('海底', readDay: 3),
        _entry('山间'),
      ]);
      final state = MediaLibraryViewState();
      await tester.pumpWidget(_app(series, viewState: state));
      final search = _key('media-search');
      await tester.enterText(search, '海');
      await tester.tap(_key('media-category-unread'));
      await tester.pump();
      expect(state.filter.category, MediaLibraryCategory.unread);
      expect(state.filter.query, '海');
      expect(find.text('1 部作品'), findsOneWidget);
      expect(_key('media-poster-海边'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      expect(state.filter.category, MediaLibraryCategory.unread);
      await tester.enterText(search, '山间');
      await tester.tap(_key('media-clear-filters'));
      await tester.pump();
      expect(state.filter.conditionCount, 0);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('3 部作品'), findsOneWidget);
    },
  );

  testWidgets(
    'pending search never updates a replacement view or a disposed screen',
    (tester) async {
      final series = summarizeSeries([_entry('海边'), _entry('山间')]);
      final first = MediaLibraryViewState();
      final second = MediaLibraryViewState(
        filter: const MediaLibraryFilter(query: '山'),
      );
      final search = _key('media-search');
      await tester.pumpWidget(_app(series, viewState: first));
      await tester.enterText(search, '海边');
      await tester.pumpWidget(_app(series, viewState: second));
      await tester.pump(const Duration(milliseconds: 150));
      expect(first.filter.query, isEmpty);
      expect(second.filter.query, '山');
      expect(tester.widget<TextField>(search).controller!.text, '山');
      expect(_key('media-poster-山间'), findsOneWidget);
      await tester.enterText(search, '海边');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 150));
      expect(second.filter.query, '山');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows media search and status share a row and retain search focus on reflow',
    (tester) async {
      _size(tester, const Size(940, 720));
      final series = summarizeSeries([
        _entry('海边'),
        _entry('海边行记', readDay: 3),
        _entry('山间'),
      ]);
      final view = MediaLibraryViewState();
      Future<void> mount(double scale) async {
        await tester.pumpWidget(
          _app(
            series,
            scale: scale,
            platform: TargetPlatform.windows,
            viewState: view,
            desktopLayout: (content, actions, count) => Column(
              children: [
                Text('$count 部作品'),
                actions,
                Expanded(child: content),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final search = _key('media-search');
      final statuses = _key('media-category-group');
      final unread = _key('media-category-unread');
      final editable = find.descendant(
        of: search,
        matching: find.byType(EditableText),
      );
      await mount(1);
      final searchBounds = tester.getRect(search);
      final statusBounds = tester.getRect(statuses);
      expect(searchBounds.left, 32);
      expect(searchBounds.width, 420);
      expect(statusBounds.right, 940 - 32);
      expect(statusBounds.left, greaterThan(searchBounds.right));
      expect(statusBounds.center.dy, closeTo(searchBounds.center.dy, .1));
      expect(statusBounds.height, closeTo(searchBounds.height, .1));
      final style = tester.widget<EditableText>(editable).style;
      final statusButton = tester.widget<TextButton>(
        find.descendant(of: unread, matching: find.byType(TextButton)),
      );
      for (final textStyle in [
        style,
        statusButton.style!.textStyle!.resolve({})!,
      ]) {
        expect(textStyle.fontFamily, 'Microsoft YaHei UI');
        expect(textStyle.fontSize, 14);
        expect(textStyle.fontWeight, FontWeight.w400);
      }

      await tester.enterText(search, '海边');
      await tester.pumpAndSettle();
      final input = tester.widget<EditableText>(editable);
      const selection = TextSelection(baseOffset: 0, extentOffset: 1);
      input.controller.selection = selection;
      for (final (width, scale, inset) in [
        (580.0, 1.0, 32.0),
        (300.0, 2.0, 18.0),
        (940.0, 2.0, 32.0),
      ]) {
        tester.view.physicalSize = Size(width, 720);
        await mount(scale);
        final resized = tester.widget<EditableText>(editable);
        expect(resized.focusNode, same(input.focusNode));
        expect(resized.focusNode.hasFocus, isTrue);
        expect(resized.controller.selection, selection);
        expect(resized.controller.text, '海边');
        expect(tester.getRect(search).left, inset);
        expect(tester.getRect(statuses).right, width - inset);
        expect(
          tester.getRect(statuses).top,
          greaterThan(tester.getRect(search).bottom),
        );
        for (final category in MediaLibraryCategory.values) {
          expect(
            _key('media-category-${category.name}').hitTestable(),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      }

      await tester.tap(unread);
      await tester.pumpAndSettle();
      expect(view.filter.query, '海边');
      expect(view.filter.category, MediaLibraryCategory.unread);
      expect(find.text('1 部作品'), findsOneWidget);
      expect(_key('media-poster-海边'), findsOneWidget);
      expect(_key('media-poster-海边行记'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('scoped empty state is reserved for an empty collection', (
    tester,
  ) async {
    _size(tester, const Size(850, 650));
    final view = MediaLibraryViewState(
      filter: const MediaLibraryFilter(category: MediaLibraryCategory.wanted),
    );
    var actionsPressed = 0;
    Future<void> mount(
      List<SeriesSummary> series, {
      MediaLibraryLayoutBuilder? desktop,
    }) async {
      await tester.pumpWidget(
        _app(
          series,
          title: '欲读清单',
          emptyState: const Text('尚未收藏'),
          extraActions: [
            TextButton(
              onPressed: () => actionsPressed++,
              child: const Text('更多选择'),
            ),
          ],
          showWantedCategory: false,
          viewState: view,
          desktopLayout: desktop,
        ),
      );
      await tester.pumpAndSettle();
    }

    final scope = summarizeSeries([_entry('A')]);
    await mount(scope);
    expect(find.text('欲读清单'), findsOneWidget);
    expect(_key('media-category-wanted'), findsNothing);
    expect(_key('media-poster-A'), findsOneWidget);
    await tester.tap(find.text('更多选择'));
    expect(actionsPressed, 1);

    await tester.enterText(_key('media-search'), '另一部作品');
    await tester.pumpAndSettle();
    expect(find.text('没有符合条件的作品'), findsOneWidget);
    expect(find.text('尚未收藏'), findsNothing);

    await mount(
      [],
      desktop: (content, actions, _) => Column(
        children: [
          actions,
          Expanded(child: content),
        ],
      ),
    );
    expect(find.text('尚未收藏'), findsOneWidget);
    expect(find.text('没有符合条件的作品'), findsNothing);
    await tester.tap(find.text('更多选择'));
    expect(actionsPressed, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('poster score leaves the full metadata line to count and year', (
    tester,
  ) async {
    _size(tester, const Size(390, 700));
    final series = summarizeSeries([_entry('A')]);
    var opened = 0;
    Future<void> mount({
      SeriesRatingSource source = SeriesRatingSource.community,
      bool showRating = true,
    }) async {
      await tester.pumpWidget(
        _app(
          series,
          metadataFor: (_) => {
            'id': 1,
            'score': 9.2,
            'releaseDate': '2026-01-01',
          },
          personalRatingFor: (_) => 8,
          preferences: AppPreferences(
            seriesRatingSource: source,
            hiddenMediaLibraryCardFields: {
              if (!showRating) MediaLibraryCardField.rating,
            },
          ),
          onDetails: (_) => opened++,
          onToggleWantToRead: (_) {},
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount();
    final poster = _key('media-poster-A');
    Finder within(Finder child) => find.descendant(of: poster, matching: child);
    final cover = tester.getRect(within(find.byType(ComicCover)));
    final score = within(find.byTooltip('评分 9.2'));
    final badge = tester.getRect(score);
    final bookmark = tester.getRect(_key('media-wanted-A'));
    expect(cover.right - badge.right, closeTo(6, .5));
    expect(cover.bottom - badge.bottom, closeTo(6, .5));
    expect(badge.top, greaterThan(bookmark.bottom));
    final metadata = within(find.text('馆藏 1 卷 · 2026'));
    expect(tester.getSize(metadata).width, closeTo(cover.width, .5));
    expect(
      tester.renderObject<RenderParagraph>(metadata).didExceedMaxLines,
      isFalse,
    );
    final card = within(find.byType(CNPosterCard));
    expect(tester.widget<CNPosterCard>(card).semanticLabel, contains('评分 9.2'));
    await tester.tap(score);
    expect(opened, 1);

    await mount(source: SeriesRatingSource.personal);
    expect(score, findsNothing);
    final personal = within(find.byTooltip('我的评分 8.0'));
    expect(personal, findsOneWidget);
    expect(
      tester.widget<CNPosterCard>(card).semanticLabel,
      contains('我的评分 8.0'),
    );
    await mount(source: SeriesRatingSource.personal, showRating: false);
    expect(personal, findsNothing);
    expect(metadata, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('posters can be bookmarked directly on $platform', (
      tester,
    ) async {
      _size(tester, const Size(340, 640));
      final scope = summarizeSeries([_entry('A')]);
      final id = scope.single.series.id;
      var toggles = 0, details = 0, reads = 0;
      Future<void> mount({
        required bool wanted,
        bool showBookmark = true,
        bool interactive = true,
      }) async {
        await tester.pumpWidget(
          _app(
            scope,
            platform: platform,
            wanted: {if (wanted) id},
            preferences: AppPreferences(
              hiddenMediaLibraryCardFields: {
                if (!showBookmark) MediaLibraryCardField.wantToReadBookmark,
              },
            ),
            onDetails: (_) => details++,
            onRead: (_) => reads++,
            onToggleWantToRead: interactive
                ? (selected) {
                    expect(selected.series.id, id);
                    toggles++;
                  }
                : null,
          ),
        );
        await tester.pumpAndSettle();
      }

      final bookmark = _key('media-wanted-A');
      await mount(wanted: false);
      final cover = find.byType(ComicCover);
      final button = tester.widget<IconButton>(bookmark);
      expect(button.tooltip, '加入欲读清单');
      expect((button.icon as Icon).size, 14);
      expect(
        button.style?.backgroundColor?.resolve({}) ?? Colors.transparent,
        Colors.transparent,
      );
      final coverBounds = tester.getRect(cover);
      final bookmarkBounds = tester.getRect(bookmark);
      expect(bookmarkBounds.top - coverBounds.top, inInclusiveRange(0, 12));
      expect(coverBounds.right - bookmarkBounds.right, inInclusiveRange(0, 12));
      final glyph = tester.getRect(
        find.descendant(
          of: bookmark,
          matching: find.byIcon(CupertinoIcons.bookmark),
        ),
      );
      expect(glyph.top - coverBounds.top, closeTo(8, .5));
      expect(coverBounds.right - glyph.right, closeTo(8, .5));
      expect(
        tester.getSize(bookmark).shortestSide,
        greaterThanOrEqualTo(platform == TargetPlatform.iOS ? 44 : 32),
      );
      await tester.tap(bookmark);
      await tester.pumpAndSettle();
      expect(toggles, 1);
      expect(details, 0);
      expect(reads, 0);

      await mount(wanted: true);
      expect(tester.widget<IconButton>(bookmark).tooltip, '移出欲读清单');
      expect(tester.widget<IconButton>(bookmark).isSelected, isTrue);
      await tester.tap(bookmark);
      expect(toggles, 2);
      expect(details, 0);
      final read = _key('media-read-A');
      await tester.ensureVisible(read);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(read).shortestSide,
        greaterThanOrEqualTo(platform == TargetPlatform.iOS ? 44 : 28),
      );
      await tester.tap(read.hitTestable());
      expect(reads, 1);

      await mount(wanted: true, showBookmark: false);
      expect(bookmark, findsNothing);
      await tester.ensureVisible(cover);
      await tester.pumpAndSettle();
      if (platform == TargetPlatform.macOS) {
        await tester.tap(
          cover,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
      } else {
        await tester.longPress(cover);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出欲读清单'));
      await tester.pumpAndSettle();
      expect(toggles, 3);
      expect(details, 0);
      expect(reads, 1);

      final savedMark = find.byIcon(CupertinoIcons.bookmark_fill);
      await mount(wanted: true, interactive: false);
      expect(savedMark, findsOneWidget);
      await mount(wanted: true, interactive: false, showBookmark: false);
      expect(savedMark, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'fresh summary lists and local filters reuse metadata until its revision changes',
    (tester) async {
      _size(tester, const Size(1100, 900));
      final entries = [_entry('A'), _entry('B'), _entry('C')];
      var metadataReads = 0, personalReads = 0, personalTagReads = 0;
      Map<String, dynamic> metadata(String id) {
        metadataReads++;
        return {
          'id': id.codeUnitAt(0),
          'tags': ['冒险'],
          'releaseDate': '2018-01-01',
        };
      }

      Future<void> mount({int revision = 0, List<LibraryEntry>? values}) async {
        await tester.pumpWidget(
          _app(
            summarizeSeries(values ?? entries),
            metadataFor: metadata,
            // A fresh closure is intentional: the explicit revision owns invalidation.
            personalRatingFor: (_) {
              personalReads++;
              return 8;
            },
            personalTagsFor: (_) {
              personalTagReads++;
              return null;
            },
            metadataRevision: revision,
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount();
      expect(metadataReads, 3);
      expect(personalReads, 3);
      expect(personalTagReads, 3);
      await mount();
      expect(metadataReads, 3);
      expect(personalReads, 3);
      expect(personalTagReads, 3);
      await tester.enterText(_key('media-search'), 'A');
      await tester.pumpAndSettle();
      expect(find.text('1 部作品'), findsOneWidget);
      await tester.tap(_key('media-sort'));
      await tester.pumpAndSettle();
      await tester.tap(_key('media-sort-title'));
      await tester.pumpAndSettle();
      expect(metadataReads, 3);
      await mount(revision: 1);
      expect(metadataReads, 6);
      expect(personalReads, 6);
      expect(personalTagReads, 6);
      await mount(revision: 1, values: [entries.first, _entry('D')]);
      expect(metadataReads, 7);
      expect(personalReads, 7);
      expect(personalTagReads, 7);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tag preferences reproject cached metadata and personal tags refresh by revision',
    (tester) async {
      _size(tester, const Size(1100, 900));
      final series = summarizeSeries([_entry('A'), _entry('B')]);
      var metadataReads = 0, personalTagReads = 0;
      var personalTags = ['自选'];
      Map<String, dynamic> metadata(String id) {
        metadataReads++;
        return id == 'A'
            ? {
                'id': 1,
                'tags': ['冒险', '剧情', '科幻', '历史', '奇幻', '第六题材'],
              }
            : {
                'id': 2,
                'tags': ['日常'],
              };
      }

      List<String>? tags(int id) {
        personalTagReads++;
        return id == 1 ? personalTags : null;
      }

      Future<void> mount(
        CommunityTagVisibility visibility, {
        int revision = 0,
      }) async {
        await tester.pumpWidget(
          _app(
            series,
            metadataFor: metadata,
            personalTagsFor: tags,
            metadataRevision: revision,
            preferences: AppPreferences(
              communityTagVisibility: visibility,
              communityTagLimit: CommunityTagLimit.five,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount(CommunityTagVisibility.automatic);
      expect(_key('media-tag-自选'), findsNothing);
      await tester.tap(_key('media-toggle-filters'));
      await tester.pumpAndSettle();
      expect(_key('media-tag-自选'), findsOneWidget);
      expect(_key('media-tag-冒险'), findsNothing);
      expect(_key('media-tag-日常'), findsOneWidget);
      await tester.enterText(_key('media-search'), '自选');
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('1 部作品'), findsOneWidget);

      await mount(CommunityTagVisibility.alwaysHide);
      expect(_key('media-tag-自选'), findsOneWidget);
      expect(_key('media-tag-日常'), findsNothing);
      expect(find.text('1 部作品'), findsOneWidget);
      await mount(CommunityTagVisibility.alwaysShow);
      expect(_key('media-tag-第六题材'), findsOneWidget);
      expect(metadataReads, 2);
      expect(personalTagReads, 2);

      personalTags = ['新个人标签'];
      await mount(CommunityTagVisibility.alwaysShow, revision: 1);
      expect(_key('media-tag-自选'), findsNothing);
      expect(find.text('没有符合条件的作品'), findsOneWidget);
      await tester.enterText(_key('media-search'), '新个人标签');
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('1 部作品'), findsOneWidget);
      expect(metadataReads, 4);
      expect(personalTagReads, 4);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reading keeps the last-read document and opening details is a separate action',
    (tester) async {
      _size(tester, const Size(1000, 900));
      final lastRead = _entry('read-version', seriesId: '作品 A', readDay: 5);
      final data = summarizeSeries([
        _entry('first-volume', seriesId: '作品 A'),
        lastRead,
      ]);
      final reads = <LibraryEntry>[];
      final details = <SeriesSummary>[];
      await tester.pumpWidget(
        _app(data, onRead: reads.add, onDetails: details.add),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('media-read-作品 A'));
      await tester.pumpAndSettle();
      await tester.tap(_key('media-read-作品 A'));
      await tester.pumpAndSettle();
      expect(reads.single, same(lastRead));
      expect(reads.single.progress!.pageIndex, 7);
      expect(details, isEmpty);
      await tester.tap(find.text('作品 A').last);
      await tester.pumpAndSettle();
      expect(details.single, same(data.single));
      expect(reads, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a large collection builds only nearby posters and bounded facet widgets',
    (tester) async {
      _size(tester, const Size(1100, 900));
      final entries = [
        for (var i = 0; i < 600; i++)
          _entry('作品 ${i.toString().padLeft(3, '0')}'),
      ];
      var reads = 0;
      await tester.pumpWidget(
        _app(
          summarizeSeries(entries),
          metadataFor: (id) => {
            'tags': ['题材 $id'],
          },
          onRead: (_) => reads++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('600 部作品'), findsOneWidget);
      expect(find.byType(ComicCover).evaluate().length, lessThan(35));
      expect(_key('media-poster-作品 599'), findsNothing);
      expect(_key('media-tag-题材 作品 599'), findsNothing);
      await tester.tap(_key('media-toggle-filters'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('media-more-tags'));
      await tester.pumpAndSettle();
      await tester.tap(_key('media-more-tags'));
      await tester.pumpAndSettle();
      expect(find.text('选择题材'), findsOneWidget);
      expect(find.byType(ListTile).evaluate().length, lessThan(30));
      expect(reads, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'compact media filters remain reachable with large text in ${dark ? 'dark' : 'light'} theme',
      (tester) async {
        _size(tester, const Size(520, 420));
        final data = summarizeSeries([_entry('长一点的作品名称 A'), _entry('作品 B')]);
        await tester.pumpWidget(
          _app(
            data,
            dark: dark,
            scale: 1.5,
            metadataFor: (_) => {
              'tags': ['冒险', '日常'],
              'releaseDate': '2017-06-01',
            },
            wanted: {const SeriesId('作品 B')},
          ),
        );
        await tester.pumpAndSettle();
        expect(_key('media-tag-冒险'), findsNothing);
        await tester.ensureVisible(_key('media-category-wanted'));
        await tester.pumpAndSettle();
        await tester.tap(_key('media-category-wanted'));
        await tester.pumpAndSettle();
        expect(find.text('1 部作品'), findsOneWidget);
        await tester.ensureVisible(_key('media-toggle-filters'));
        await tester.pumpAndSettle();
        await tester.tap(_key('media-toggle-filters'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('media-tag-冒险'));
        await tester.pumpAndSettle();
        await tester.tap(_key('media-tag-冒险'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('media-clear-filters'));
        await tester.pumpAndSettle();
        await tester.tap(_key('media-clear-filters'));
        await tester.pumpAndSettle();
        expect(find.text('2 部作品'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'zero matches can be cleared without modifying collection records',
    (tester) async {
      _size(tester, const Size(700, 800));
      final data = summarizeSeries([_entry('原作品')]);
      await tester.pumpWidget(_app(data));
      await tester.pumpAndSettle();
      await tester.enterText(_key('media-search'), '没有这个标题');
      await tester.pumpAndSettle();
      expect(find.text('没有符合条件的作品'), findsOneWidget);
      await tester.ensureVisible(find.text('显示全部作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示全部作品'));
      await tester.pumpAndSettle();
      expect(find.text('1 部作品'), findsOneWidget);
      expect(data.single.series.title, '原作品');
      expect(data.single.documents.single.progress, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
