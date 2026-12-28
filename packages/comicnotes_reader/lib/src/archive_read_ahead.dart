import 'dart:math' as math;

/// Admission policy only. A turn, preview or jump never waits for a timer.
final class ArchiveReadAhead {
  const ArchiveReadAhead({
    required this.pageBytes,
    required this.bytesPerSecond,
    this.renditionBytes,
  });

  final int Function(int page) pageBytes;
  final int? Function() bytesPerSecond;
  final int? Function(int page)? renditionBytes;

  // Additional delays, measured from the current spread becoming available.
  static const steps = [
    Duration(milliseconds: 400),
    Duration(milliseconds: 1600),
    Duration(seconds: 3),
  ];
  static const _mib = 1024 * 1024;

  /// Give the visible transfer a head start. Recheck the link on adoption
  /// and on resuming from the background, not just when opening the book.
  Duration gracePeriod(Duration limit) {
    const fast = Duration(milliseconds: 200);
    return (bytesPerSecond() ?? 0) >= _mib && limit > fast ? fast : limit;
  }

  /// After a committed turn, overlap two small reads to hide the next
  /// round trip. Even if both renditions fall back to the pinned archive,
  /// at most 4 MiB of original entries are involved in the pair.
  bool canPair(int first, int next) {
    final rate = bytesPerSecond() ?? 0;
    if (rate < _mib ~/ 2) return false;
    final size = pageBytes(first);
    final other = pageBytes(next);
    if (size < 1 || other < 1 || math.max(size, other) > 2 * _mib) {
      return false;
    }
    final total =
        math.min(size, renditionBytes?.call(first) ?? size) +
        math.min(other, renditionBytes?.call(next) ?? other);
    return total <= math.min(rate, 2 * _mib);
  }

  bool canOverlap(int current, int next) {
    final rate = bytesPerSecond();
    // Re-evaluate after the foreground grace period. Even two small entries
    // should serialize when the current socket has slowed or gone silent.
    if (rate == null || rate < 256 * 1024) return false;
    final bytes = pageBytes(current) + pageBytes(next);
    return bytes < math.min(_mib, rate + rate ~/ 2);
  }

  bool admits(List<int> pages, int next, int step) {
    // Always start the immediate neighbor. Avoid going deep into a volume
    // the reader just skimmed, but spend idle time on upcoming large images.
    if (pages.isEmpty || next == pages.first) return true;
    // Only the immediate pair may use measured screen sizes. Charge all
    // deeper speculation against full originals, including the first pair.
    if (pages.length > 1 && next == pages[1] && canPair(pages.first, next)) {
      return true;
    }
    final rate = bytesPerSecond() ?? 0;
    final (depth, seconds, minimum, maximum) = switch (step) {
      0 => (2, 1, 0, 2 * _mib),
      // A fast connection can finish two scans during the first hold.
      // Avoid idling until the two-second mark with the third still cold.
      1 => (3, 4, _mib, rate >= _mib ? 4 * _mib : 2 * _mib),
      2 => (4, 8, 2 * _mib, 4 * _mib),
      _ => (6, 12, 4 * _mib, 6 * _mib),
    };
    var remaining = (rate * seconds).clamp(minimum, maximum);
    // A small divider page can finish well before the reader turns.
    // After the first dwell window, start the image behind it instead of
    // leaving the link idle. On slow links cap both entries at 2 MiB.
    if (step == 1 &&
        pages.length > 1 &&
        next == pages[1] &&
        pageBytes(pages.first) <= _mib ~/ 4) {
      remaining = maximum;
    }
    for (final page in pages.take(depth)) {
      remaining -= pageBytes(page);
      if (remaining < 0) return false;
      if (page == next) return true;
    }
    return false;
  }
}
