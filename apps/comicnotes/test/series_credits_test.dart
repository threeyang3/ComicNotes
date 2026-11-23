import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('publisher moves to its own row when the credits do not fit', (
    tester,
  ) async {
    const author = 'アベツカサ / 山田鐘人';
    const publisher = '小学館';
    String? selectedAuthor;

    Future<void> layout(double width) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: SeriesCredits(
                author: author,
                publisher: publisher,
                onBrowseAuthor: (author) => selectedAuthor = author,
              ),
            ),
          ),
        ),
      ),
    );

    final authorText = find.text(author);
    final publisherText = find.text(publisher);
    await layout(320);
    final singleLineHeight = tester.getSize(authorText).height;
    expect(
      tester.getCenter(publisherText).dy,
      closeTo(tester.getCenter(authorText).dy, 1),
    );
    expect(
      tester.getTopLeft(publisherText).dx,
      greaterThan(tester.getTopRight(authorText).dx),
    );

    await layout(212);
    expect(tester.getSize(authorText).height, singleLineHeight);
    expect(
      tester.getTopLeft(publisherText).dy,
      greaterThan(tester.getBottomLeft(authorText).dy),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('series-publisher'))).dx,
      tester.getTopLeft(find.byKey(const ValueKey('series-author'))).dx,
    );
    await tester.tap(authorText);
    expect(selectedAuthor, author);
  });
}
