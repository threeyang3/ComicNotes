import 'dart:math' as math;

/// Useful network bytes per second, scoped to one open file. A CDN backup
/// and the original request share a sample. Cache hits never enter here.
final class RangeThroughput {
  RangeThroughput({Duration Function()? now}) : _now = now ?? _clock;

  static final _watch = Stopwatch()..start();
  static Duration _clock() => _watch.elapsed;

  final Duration Function() _now;
  final _active = <RangeSample>{};
  Duration? _updated;
  int? _rate;
  int? _transfer;

  RangeSample begin() {
    final sample = RangeSample._(this, _now());
    _active.add(sample);
    return sample;
  }

  int? _recent(Duration now) {
    final updated = _updated;
    if (updated == null || now - updated >= const Duration(seconds: 30)) {
      return null;
    }
    return _rate;
  }

  int? get bytesPerSecond => _estimate(bodyOnly: false);

  /// The ZIP tail can be smaller than 80 KiB. Its response latency should
  /// not hide a fast connection. Keep the end-to-end estimate for budgeting
  /// and use the body measurement only for choosing a rendition.
  int? get transferBytesPerSecond => _estimate(bodyOnly: true);

  int? _estimate({required bool bodyOnly}) {
    final now = _now();
    var rate = _recent(now);
    if (bodyOnly && rate != null) rate = _transfer ?? rate;
    // A previous fast transfer must not hide a new slow one while it is
    // still in progress. Never add overlapping requests' throughputs.
    for (final sample in _active) {
      final elapsed = now - sample._start;
      if (elapsed < const Duration(milliseconds: 500)) continue;
      final live = _speed(sample._received, elapsed);
      rate = rate == null ? live : math.min(rate, live);
    }
    return rate;
  }

  static int _speed(int bytes, Duration elapsed) =>
      bytes *
      Duration.microsecondsPerSecond ~/
      math.max(1, elapsed.inMicroseconds);

  void _finish(RangeSample sample, int? validatedBytes) {
    if (!_active.remove(sample) ||
        validatedBytes == null ||
        validatedBytes < 32 * 1024) {
      return;
    }
    final now = _now();
    final elapsed = now - sample._start;
    if (elapsed < const Duration(milliseconds: 5)) return;
    final measured = _speed(validatedBytes, elapsed);
    final headers = sample._headers;
    // Duplicate headers indicate a racing backup. Never measure from the
    // later start or mistake a delayed, buffered response for a fast path.
    _transfer =
        headers != null &&
            !sample._raced &&
            headers - sample._start < const Duration(milliseconds: 500) &&
            validatedBytes == sample._received
        ? _speed(
            validatedBytes,
            Duration(
              microseconds: math.max(20000, (now - headers).inMicroseconds),
            ),
          )
        : measured;
    final previous = _recent(now);
    // React immediately to a drop. Smooth recovery to avoid a single
    // short burst reopening the entire lookahead window.
    _rate = previous == null || measured <= previous
        ? measured
        : (previous * 2 + measured) ~/ 3;
    _updated = now;
  }
}

final class RangeSample {
  RangeSample._(this._owner, this._start);
  final RangeThroughput _owner;
  final Duration _start;
  int _received = 0;
  Duration? _headers;
  bool _raced = false;

  void progress(int cumulativeBytes) {
    if (cumulativeBytes == 0) {
      _raced = _headers != null || _received > 0;
      _headers ??= _owner._now();
    }
    _received = math.max(_received, cumulativeBytes);
  }

  void finish({int? validatedBytes}) => _owner._finish(this, validatedBytes);
}
