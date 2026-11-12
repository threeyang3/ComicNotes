import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'author stays complete on the same row as an ellipsized publisher',
    (tester) async {
      const author = '藤本タツキ';
      const publisher = '集英社 Shueisha Historical Archive';
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 230,
                child: SeriesCredits(author: author, publisher: publisher),
              ),
            ),
          ),
        ),
      );

      final authorText = find.text(author);
      final publisherText = find.text(publisher);
      expect(authorText, findsOneWidget);
      expect(publisherText, findsOneWidget);
      expect(
        tester.getTopLeft(publisherText).dy,
        lessThanOrEqualTo(tester.getTopLeft(authorText).dy + 4),
      );
      final authorRect = tester.getRect(authorText);
      final publisherRect = tester.getRect(publisherText);
      expect(publisherRect.left - authorRect.right, inInclusiveRange(2, 40));
      final widget = tester.widget<Text>(publisherText);
      expect(widget.maxLines, 1);
      expect(widget.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('extreme credit width keeps the author and publisher icon', (
    tester,
  ) async {
    const author = 'A very long but complete author name';
    const publisher = 'A publisher that cannot fit';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              child: SeriesCredits(author: author, publisher: publisher),
            ),
          ),
        ),
      ),
    );

    expect(find.text(author), findsOneWidget);
    expect(find.text(publisher), findsNothing);
    expect(find.byKey(const ValueKey('series-publisher')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
