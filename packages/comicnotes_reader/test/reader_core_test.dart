import 'dart:collection';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'landscape spreads stay alone without skipping adjacent portrait pages',
    () {
      for (final cover in [true, false]) {
        for (final direction in ReadingDirection.values) {
          for (final wide in <List<int>>[
            [0],
            [1, 2, 6],
            [2, 5],
            [0, 1, 2, 3, 4, 5, 6],
          ]) {
            final engine = ReaderLayoutEngine(
              mode: ReaderPageMode.double,
              coverAlone: cover,
              direction: direction,
              standalonePages: wide,
            );
            final pages = List.generate(
              7,
              (index) => PageReference(
                documentId: const DocumentId('spreads'),
                pageId: PageId('page-$index'),
                pageIndex: index,
              ),
            );
            final seen = <int>[];
            for (var group = 0; group < engine.displayCount(7); group++) {
              final start = engine.pageAtPosition(group);
              final shown = engine.pagesFor(pages, ReaderPosition(start));
              for (final page in shown) {
                seen.add(page.pageIndex);
                expect(engine.positionForPage(page.pageIndex), group);
                if (wide.contains(page.pageIndex)) expect(shown, hasLength(1));
              }
              if (shown.length == 2) {
                expect(
                  shown.first.pageIndex < shown.last.pageIndex,
                  direction == ReadingDirection.ltr,
                );
              }
              if (group > 0) {
                expect(
                  engine.previous(ReaderPosition(start)).pageIndex,
                  engine.pageAtPosition(group - 1),
                );
              }
            }
            expect(seen..sort(), List.generate(7, (index) => index));
          }
        }
      }
    },
  );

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

  test('finding a spread near the end reads only nearby layout boundaries', () {
    final wide = _CountingPageIndices([
      for (var page = 3; page < 4000; page += 4) page,
    ]);
    final engine = ReaderLayoutEngine(
      mode: ReaderPageMode.double,
      standalonePages: wide,
    );

    expect(engine.pageIndicesFor(3997, pageCount: 4000), [3996, 3997]);
    expect(wide.reads, lessThanOrEqualTo(16));
  });

  test('indexed spread positions preserve cover and wide-page boundaries', () {
    const pageCount = 17;
    for (final coverAlone in [false, true]) {
      for (final wide in <List<int>>[
        [],
        [0, 1, 4, 8, 9, 13, 16],
        [for (var page = 0; page < pageCount; page++) page],
      ]) {
        final direct = ReaderLayoutEngine(
          mode: ReaderPageMode.double,
          coverAlone: coverAlone,
          standalonePages: wide,
        );
        final indexed = ReaderLayoutEngine.indexedSpreads(
          coverAlone: coverAlone,
          standalonePages: wide,
        );
        final displayCount = direct.displayCount(pageCount);
        expect(indexed.displayCount(pageCount), displayCount);
        for (var page = 0; page < pageCount; page++) {
          expect(indexed.positionForPage(page), direct.positionForPage(page));
        }
        for (var position = 0; position < displayCount; position++) {
          expect(
            indexed.pageAtPosition(position),
            direct.pageAtPosition(position),
          );
        }
      }
    }
  });
}

class _CountingPageIndices extends ListBase<int> {
  _CountingPageIndices(this._pages);

  final List<int> _pages;
  int reads = 0;

  @override
  int get length => _pages.length;

  @override
  set length(int value) => throw UnsupportedError('Read-only page indices');

  @override
  int operator [](int index) {
    reads++;
    return _pages[index];
  }

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('Read-only page indices');
}
