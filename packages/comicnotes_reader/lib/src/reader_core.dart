import 'package:comicnotes_core/comicnotes_core.dart';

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
  });
  final ReadingDirection direction;
  final ReaderPageMode mode;

  List<PageReference> pagesFor(
    List<PageReference> pages,
    ReaderPosition position,
  ) {
    if (mode == ReaderPageMode.single || pages.length < 2) {
      return [pages[position.pageIndex]];
    }
    final start = position.pageIndex.isEven
        ? position.pageIndex
        : position.pageIndex - 1;
    final pair = [pages[start]];
    if (start + 1 < pages.length) pair.add(pages[start + 1]);
    return direction == ReadingDirection.rtl ? pair.reversed.toList() : pair;
  }

  ReaderPosition next(ReaderPosition position, int pageCount) {
    final step = mode == ReaderPageMode.double ? 2 : 1;
    return ReaderPosition((position.pageIndex + step).clamp(0, pageCount - 1));
  }

  ReaderPosition previous(ReaderPosition position) => ReaderPosition(
    (position.pageIndex - (mode == ReaderPageMode.double ? 2 : 1)).clamp(
      0,
      0x7fffffff,
    ),
  );
}
