import 'package:comicnotes_core/comicnotes_core.dart';

/// Round up to a shared decode width so small window changes reuse the image.
int readerPageDecodeWidth(double windowWidth) {
  const step = 64;
  return ((windowWidth * 2 / step).ceil() * step).clamp(1024, 4096);
}

enum ReadingDirection { ltr, rtl }

enum ReaderPageMode { single, double }

class ReaderPosition {
  const ReaderPosition(this.pageIndex, {this.half = 0})
    : assert(pageIndex >= 0),
      assert(half == 0 || half == 1);
  final int pageIndex;
  final int half;
}

class ReaderLayoutEngine {
  const ReaderLayoutEngine({
    this.direction = ReadingDirection.ltr,
    this.mode = ReaderPageMode.single,
    this.coverAlone = true,
    this.standalonePages = const [],
  }) : _standalonePositions = null;

  /// Prepares an index for repeated page turns in an unchanged spread layout.
  factory ReaderLayoutEngine.indexedSpreads({
    ReadingDirection direction = ReadingDirection.ltr,
    bool coverAlone = true,
    required List<int> standalonePages,
  }) {
    if (standalonePages.isEmpty) {
      return ReaderLayoutEngine(
        direction: direction,
        mode: ReaderPageMode.double,
        coverAlone: coverAlone,
      );
    }
    final pages = List<int>.unmodifiable(standalonePages);
    var previous = _firstSpreadBoundary(coverAlone);
    final positions = <int>[];
    for (final page in pages) {
      // If included in the list, the cover is already in position zero.
      if (page > previous.page) {
        previous = (page: page, position: _widePosition(page, previous));
        positions.add(previous.position);
      } else {
        positions.add(page);
      }
    }
    return ReaderLayoutEngine._indexed(direction, coverAlone, pages, positions);
  }

  const ReaderLayoutEngine._indexed(
    this.direction,
    this.coverAlone,
    this.standalonePages,
    this._standalonePositions,
  ) : mode = ReaderPageMode.double;

  final ReadingDirection direction;
  final ReaderPageMode mode;
  final bool coverAlone;

  /// Sorted, unique indices of landscape spreads that occupy a display alone.
  /// Only known dimensions are needed; laying out a book never reads images.
  final List<int> standalonePages;
  final List<int>? _standalonePositions;

  List<PageReference> pagesFor(
    List<PageReference> pages,
    ReaderPosition position,
  ) => [
    for (final index in pageIndicesFor(
      position.pageIndex,
      pageCount: pages.length,
    ))
      pages[index],
  ];

  /// The visible pages in display order for the given page index.
  List<int> pageIndicesFor(int pageIndex, {required int pageCount}) {
    if (mode == ReaderPageMode.single ||
        pageCount < 2 ||
        (coverAlone && pageIndex == 0)) {
      return [pageIndex];
    }
    final (start, nextWide) = _spreadForPage(pageIndex);
    final next = start + 1;
    if (next >= pageCount || (nextWide != null && next >= nextWide)) {
      return [start];
    }
    return direction == ReadingDirection.rtl ? [next, start] : [start, next];
  }

  /// The first source page of the spread containing [pageIndex].
  int spreadStartForPage(int pageIndex) {
    if (mode == ReaderPageMode.single || pageIndex == 0) return pageIndex;
    return _spreadForPage(pageIndex).$1;
  }

  (int, int?) _spreadForPage(int pageIndex) {
    final low = _lowerBound(standalonePages, pageIndex);
    final nextWide = low == standalonePages.length
        ? null
        : standalonePages[low];
    if (nextWide == pageIndex) return (pageIndex, nextWide);

    // Portrait pages pair from the page after the preceding wide page or cover.
    final previousWide = low == 0 ? -1 : standalonePages[low - 1];
    final first = previousWide >= 0 ? previousWide + 1 : (coverAlone ? 1 : 0);
    final offset = pageIndex - first;
    return (first + (offset ~/ 2) * 2, nextWide);
  }

  int displayCount(int pageCount) {
    if (mode == ReaderPageMode.single || pageCount < 2) return pageCount;
    return positionForPage(pageCount - 1) + 1;
  }

  int pageAtPosition(int position) {
    if (mode == ReaderPageMode.single || position == 0) return position;
    final previous = _precedingWidePage(position, byPosition: true);
    if (position == previous.position && previous.page >= 0) {
      return previous.page;
    }
    return previous.page + 1 + (position - previous.position - 1) * 2;
  }

  int positionForPage(int pageIndex) {
    if (mode == ReaderPageMode.single || pageIndex == 0) return pageIndex;
    final previous = _precedingWidePage(pageIndex, byPosition: false);
    if (pageIndex == previous.page && previous.page >= 0) {
      return previous.position;
    }
    return previous.position + 1 + (pageIndex - previous.page - 1) ~/ 2;
  }

  ({int page, int position}) _precedingWidePage(
    int target, {
    required bool byPosition,
  }) {
    var previous = _firstSpreadBoundary(coverAlone);
    if (_standalonePositions case final positions?) {
      final values = byPosition ? positions : standalonePages;
      final index = _lowerBound(values, target, afterEqual: true) - 1;
      if (index >= 0 && standalonePages[index] > previous.page) {
        return (page: standalonePages[index], position: positions[index]);
      }
      return previous;
    }
    for (final wide in standalonePages) {
      if (wide <= previous.page) continue;
      final position = _widePosition(wide, previous);
      if ((byPosition ? position : wide) > target) break;
      previous = (page: wide, position: position);
    }
    return previous;
  }

  static ({int page, int position}) _firstSpreadBoundary(bool coverAlone) =>
      coverAlone ? (page: 0, position: 0) : (page: -1, position: -1);

  static int _widePosition(int page, ({int page, int position}) previous) =>
      previous.position + 1 + (page - previous.page) ~/ 2;

  static int _lowerBound(
    List<int> values,
    int target, {
    bool afterEqual = false,
  }) {
    var low = 0;
    var high = values.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      final value = values[middle];
      if (value < target || (afterEqual && value == target)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  ReaderPosition next(ReaderPosition position, int pageCount) {
    if (mode == ReaderPageMode.single) {
      return ReaderPosition((position.pageIndex + 1).clamp(0, pageCount - 1));
    }
    final nextPosition = position.pageIndex == 0
        ? 1
        : positionForPage(position.pageIndex) + 1;
    final boundedPosition = nextPosition.clamp(0, displayCount(pageCount) - 1);
    return ReaderPosition(pageAtPosition(boundedPosition));
  }

  ReaderPosition previous(ReaderPosition position) {
    if (mode == ReaderPageMode.single) {
      return ReaderPosition((position.pageIndex - 1).clamp(0, 0x7fffffff));
    }
    final currentPosition = positionForPage(position.pageIndex);
    if (currentPosition == 0) return const ReaderPosition(0);
    return ReaderPosition(pageAtPosition(currentPosition - 1));
  }
}
