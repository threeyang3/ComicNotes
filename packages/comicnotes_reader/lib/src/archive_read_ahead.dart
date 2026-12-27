import 'dart:math' as math;

/// Admission policy only. One speculative reader still owns all sequential
/// lookahead. A user turn, preview or jump never has to wait for the timer.
final class ArchiveReadAhead {
  const ArchiveReadAhead({
    required this.pageBytes,
    required this.bytesPerSecond,
  });

  final int Function(int page) pageBytes;
  final int? Function() bytesPerSecond;

  // Additional delays, measured from the current spread becoming available.
  static const steps = [
    Duration(milliseconds: 400),
    Duration(milliseconds: 1600),
    Duration(seconds: 3),
  ];
  static const _mib = 1024 * 1024;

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
    final rate = bytesPerSecond() ?? 0;
    final (depth, seconds, minimum, maximum) = switch (step) {
      0 => (2, 1, 0, _mib),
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
