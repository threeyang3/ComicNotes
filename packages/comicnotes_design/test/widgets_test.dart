import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(
  theme: CNTheme.dark(),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('sidebar items render selected and unselected states', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            CNSidebarItem(
              icon: Icons.library_books_outlined,
              label: 'All titles',
              selected: true,
              onTap: _noop,
            ),
            CNSidebarItem(
              icon: Icons.book_outlined,
              label: 'Unread',
              selected: false,
              onTap: _noop,
            ),
          ],
        ),
      ),
    );

    expect(find.text('All titles'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(2));
  });

  testWidgets('poster card shows a series title outside its placeholder', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 180,
          child: CNPosterCard(
            title: 'Shared Series',
            subtitle: '2 publications · 1 unread',
            progress: .4,
            progressLabel: 'Page 4 of 10',
            placeholderSeed: 'series-shared',
            onTap: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Shared Series'), findsOneWidget);
    expect(find.text('2 publications · 1 unread'), findsOneWidget);
    expect(find.byType(CNProgressBar), findsOneWidget);
    await tester.tap(find.text('Shared Series'));
    expect(tapped, isTrue);
  });

  testWidgets('media row exposes title, metadata and tap action', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      _app(
        CNMediaRow(
          title: 'Volume 1',
          metadata: '120 pages · unread',
          onTap: () => tapped = true,
        ),
      ),
    );

    expect(find.text('Volume 1'), findsOneWidget);
    expect(find.text('120 pages · unread'), findsOneWidget);
    await tester.tap(find.byType(ListTile));
    expect(tapped, isTrue);
  });

  testWidgets('badge and empty state use shared components', (tester) async {
    await tester.pumpWidget(
      _app(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CNBadge(label: 'Unread'),
            CNEmptyState(
              icon: Icon(Icons.auto_stories_outlined),
              title: 'Nothing here yet',
              description: 'Add a publication to begin.',
              primaryAction: Text('Add publication'),
            ),
          ],
        ),
      ),
    );

    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('Nothing here yet'), findsOneWidget);
    expect(find.text('Add a publication to begin.'), findsOneWidget);
  });

  testWidgets('media row hides disclosure when it is not actionable', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const CNMediaRow(title: 'Cached volume', metadata: 'Available offline'),
      ),
    );

    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  testWidgets('progress bar accepts a domain-specific semantic label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const CNProgressBar(value: .5, semanticLabel: 'Download progress')),
    );

    expect(find.bySemanticsLabel('Download progress'), findsOneWidget);
  });

  test('poster placeholder hashing is stable for the same series id', () {
    expect(
      CNPosterPlaceholder.stableHash('series-shared'),
      CNPosterPlaceholder.stableHash('series-shared'),
    );
  });
}

void _noop() {}
