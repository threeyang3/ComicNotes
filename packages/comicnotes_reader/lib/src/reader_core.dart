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
  });
  final ReadingDirection direction;
  final ReaderPageMode mode;
  final bool coverAlone;

  List<PageReference> pagesFor(
    List<PageReference> pages,
    ReaderPosition position,
  ) {
    if (mode == ReaderPageMode.single || pages.length < 2) {
      return [pages[position.pageIndex]];
    }
    // Keep the first page as a cover, then pair the remaining pages.
    if (coverAlone && position.pageIndex == 0) return [pages.first];
    final start = pageAtPosition(positionForPage(position.pageIndex));
    final pair = [pages[start]];
    if (start + 1 < pages.length) pair.add(pages[start + 1]);
    return direction == ReadingDirection.rtl ? pair.reversed.toList() : pair;
  }

  int displayCount(int pageCount) {
    if (mode == ReaderPageMode.single || pageCount < 2) return pageCount;
    return coverAlone ? 1 + (pageCount ~/ 2) : (pageCount + 1) ~/ 2;
  }

  int pageAtPosition(int position) {
    if (mode == ReaderPageMode.single || position == 0) return position;
    return coverAlone ? 1 + (position - 1) * 2 : position * 2;
  }

  int positionForPage(int pageIndex) {
    if (mode == ReaderPageMode.single || pageIndex == 0) return pageIndex;
    return coverAlone ? (pageIndex + 1) ~/ 2 : pageIndex ~/ 2;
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
