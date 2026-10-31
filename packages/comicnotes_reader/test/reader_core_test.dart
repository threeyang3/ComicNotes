import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
