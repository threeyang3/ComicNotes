import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'both pairing offsets visit every page exactly once in both directions',
    () {
      for (final cover in [true, false]) {
        for (final direction in ReadingDirection.values) {
          for (var count = 1; count < 12; count++) {
            final engine = ReaderLayoutEngine(
              mode: ReaderPageMode.double,
              coverAlone: cover,
              direction: direction,
            );
            final pages = List.generate(
              count,
              (i) => PageReference(
                documentId: const DocumentId('d'),
                pageId: PageId('p$i'),
                pageIndex: i,
              ),
            );
            final seen = <int>[];
            var position = const ReaderPosition(0);
            for (
              var spread = 0;
              spread < engine.displayCount(count);
              spread++
            ) {
              final pair = engine.pagesFor(pages, position);
              seen.addAll(pair.map((p) => p.pageIndex));
              for (final page in pair) {
                expect(engine.positionForPage(page.pageIndex), spread);
              }
              if (spread > 0)
                expect(
                  engine.previous(position).pageIndex,
                  engine.pageAtPosition(spread - 1),
                );
              position = engine.next(position, count);
            }
            expect(seen..sort(), List.generate(count, (i) => i));
          }
        }
      }
    },
  );

  final pages = [
    for (var index = 0; index < 5; index++)
      PageReference(
        documentId: const DocumentId('doc'),
        pageId: PageId('p$index'),
        pageIndex: index,
      ),
  ];

  test('single page navigation is bounded', () {
    const engine = ReaderLayoutEngine();
    expect(
      engine.pagesFor(pages, const ReaderPosition(2)).single.pageId,
      const PageId('p2'),
    );
    expect(engine.next(const ReaderPosition(4), pages.length).pageIndex, 4);
    expect(engine.previous(const ReaderPosition(0)).pageIndex, 0);
  });

  test('double page layout keeps RTL ordering and odd trailing page', () {
    const engine = ReaderLayoutEngine(
      direction: ReadingDirection.rtl,
      mode: ReaderPageMode.double,
    );
    expect(
      engine
          .pagesFor(pages, const ReaderPosition(0))
          .map((page) => page.pageId),
      [const PageId('p0')],
    );
    expect(
      engine
          .pagesFor(pages, const ReaderPosition(1))
          .map((page) => page.pageId),
      [const PageId('p2'), const PageId('p1')],
    );
    expect(
      engine
          .pagesFor(pages, const ReaderPosition(3))
          .map((page) => page.pageId),
      [const PageId('p4'), const PageId('p3')],
    );
    expect(engine.displayCount(pages.length), 3);
    expect(engine.pageAtPosition(2), 3);
    expect(engine.positionForPage(4), 2);
  });
}
