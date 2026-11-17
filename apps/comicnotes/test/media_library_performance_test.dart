import 'package:comicnotes/features/library/media_library_filter_panel.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryEntry _book(String id) => LibraryEntry(
  series: Series(id: SeriesId(id), title: '作品 $id'),
  publication: Publication(
    id: PublicationId(id),
    seriesId: SeriesId(id),
    title: '第 1 卷',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 20,
  ),
);

Widget _app(
  List<SeriesSummary> series, {
  required Map<String, dynamic>? Function(String) metadataFor,
  num? Function(int)? ratingFor,
  int metadataRevision = 0,
  int personalRevision = 0,
  bool opening = false,
  Set<SeriesId> wanted = const {},
  AppPreferences preferences = const AppPreferences(),
}) => MaterialApp(
  theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
  home: Scaffold(
    body: MediaLibraryScreen(
      key: const ValueKey('media-performance'),
      series: series,
      wantToRead: wanted,
      metadataFor: metadataFor,
      metadataRevision: metadataRevision,
      personalRatingFor: ratingFor,
      personalRevision: personalRevision,
      opening: opening,
      preferences: preferences,
      onShowSeries: (_) {},
      onRead: (_) {},
    ),
  ),
);

void _size(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1100, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

MediaLibraryFilterPanel _panel(WidgetTester tester) => tester
    .widget<MediaLibraryFilterPanel>(find.byType(MediaLibraryFilterPanel));

void main() {
  testWidgets(
    'display and opening changes keep the index; personal changes keep public metadata',
    (tester) async {
      _size(tester);
      final entries = [_book('A'), _book('B')];
      var metadataReads = 0, personalReads = 0;
      var personalScore = 7;
      Map<String, dynamic> metadata(String id) {
        metadataReads++;
        return {
          'id': id == 'A' ? 1 : 2,
          'tags': ['冒险'],
          'releaseDate': '2018',
        };
      }

      num rating(int id) {
        personalReads++;
        return id == 1 ? personalScore : 5;
      }

      Future<void> mount({
        bool opening = false,
        double width = 148,
        int publicRevision = 0,
        int personalRevision = 0,
      }) async {
        await tester.pumpWidget(
          _app(
            // Fresh summary wrappers with the same immutable entries are harmless.
            summarizeSeries(entries),
            metadataFor: metadata,
            ratingFor: rating,
            opening: opening,
            metadataRevision: publicRevision,
            personalRevision: personalRevision,
            preferences: AppPreferences(mediaLibraryCoverWidth: width),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount();
      final initialIndex = _panel(tester).index;
      expect(metadataReads, 2);
      expect(personalReads, 2);
      await mount(opening: true, width: 184);
      expect(identical(_panel(tester).index, initialIndex), isTrue);
      await mount(opening: false, width: 112);
      expect(identical(_panel(tester).index, initialIndex), isTrue);
      expect(metadataReads, 2);
      expect(personalReads, 2);

      personalScore = 9;
      await mount(personalRevision: 1);
      final personalIndex = _panel(tester).index;
      expect(identical(personalIndex, initialIndex), isFalse);
      expect(
        metadataReads,
        2,
        reason: 'Personal updates must not reload public metadata',
      );
      expect(personalReads, 4);
      expect(find.text('9.0'), findsOneWidget);

      await mount(publicRevision: 1, personalRevision: 1);
      expect(identical(_panel(tester).index, personalIndex), isFalse);
      expect(metadataReads, 4);
      expect(
        personalReads,
        4,
        reason: 'Public updates keep existing personal cache entries',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wanted membership reselects without rebuilding the data projection',
    (tester) async {
      _size(tester);
      final summaries = summarizeSeries([_book('A'), _book('B')]);
      final wanted = <SeriesId>{};
      var metadataReads = 0;
      Map<String, dynamic>? metadata(String _) {
        metadataReads++;
        return null;
      }

      await tester.pumpWidget(
        _app(summaries, metadataFor: metadata, wanted: wanted),
      );
      await tester.pumpAndSettle();
      final index = _panel(tester).index;
      await tester.tap(find.byKey(const ValueKey('media-category-wanted')));
      await tester.pumpAndSettle();
      expect(find.text('0 部作品'), findsOneWidget);

      wanted.add(const SeriesId('B'));
      await tester.pumpWidget(
        _app(summaries, metadataFor: metadata, wanted: wanted),
      );
      await tester.pumpAndSettle();
      expect(identical(_panel(tester).index, index), isTrue);
      expect(find.text('1 部作品'), findsOneWidget);
      expect(find.byKey(const ValueKey('media-poster-B')), findsOneWidget);
      expect(find.byKey(const ValueKey('media-poster-A')), findsNothing);
      expect(metadataReads, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
