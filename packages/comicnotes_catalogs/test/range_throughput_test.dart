import 'package:comicnotes_catalogs/src/range_throughput.dart';
import 'package:test/test.dart';

void main() {
  const kib = 1024;
  const second = Duration(seconds: 1);
  late Duration now;
  late RangeThroughput speed;

  setUp(() {
    now = Duration.zero;
    speed = RangeThroughput(now: () => now);
  });

  void transfer(int bytes) {
    final read = speed.begin();
    now += second;
    read.finish(validatedBytes: bytes);
  }

  test(
    'separates archive tail latency from bandwidth without changing prefetch',
    () {
      final read = speed.begin();
      now += const Duration(milliseconds: 300);
      read.progress(0);
      now += const Duration(milliseconds: 50);
      read.progress(75 * kib);
      read.finish(validatedBytes: 75 * kib);
      expect(speed.bytesPerSecond, 75 * kib * 1000 ~/ 350);
      expect(speed.transferBytesPerSecond, 1500 * kib);
      final ongoing = speed.begin();
      now += second;
      ongoing.progress(112 * kib);
      expect(speed.transferBytesPerSecond, 112 * kib);
      ongoing.finish(validatedBytes: 112 * kib);
      expect(speed.transferBytesPerSecond, 112 * kib);
      now += second * 30;
      expect(speed.transferBytesPerSecond, isNull);
    },
  );

  for (final cause in ['duplicate', 'delayed', 'inconsistent']) {
    test('$cause headers cannot turn a slow transfer into a fast sample', () {
      final read = speed.begin();
      now += Duration(milliseconds: cause == 'delayed' ? 500 : 300);
      read.progress(0);
      if (cause == 'duplicate') read.progress(0);
      now += const Duration(milliseconds: 5);
      read.progress(cause == 'inconsistent' ? 70 * kib : 75 * kib);
      read.finish(validatedBytes: 75 * kib);
      expect(speed.transferBytesPerSecond, speed.bytesPerSecond);
      expect(speed.transferBytesPerSecond, lessThan(256 * kib));
    });
  }

  test(
    'sub-millisecond body bursts are bounded and failed observations ignored',
    () {
      final read = speed.begin();
      now += const Duration(milliseconds: 100);
      read.progress(0);
      read.progress(64 * kib);
      read.finish(validatedBytes: 64 * kib);
      expect(speed.transferBytesPerSecond, 3200 * kib);
      final aborted = speed.begin()..progress(0);
      now += second;
      aborted.finish();
      expect(speed.transferBytesPerSecond, 3200 * kib);
    },
  );

  test('a slow response constrains the window before it finishes', () {
    transfer(2048 * kib);
    final range = speed.begin();
    now += const Duration(milliseconds: 499);
    expect(speed.bytesPerSecond, 2048 * kib);
    now += const Duration(milliseconds: 1);
    expect(speed.bytesPerSecond, 0);
    range.progress(56 * kib);
    expect(speed.bytesPerSecond, 112 * kib);
    now += const Duration(milliseconds: 500);
    range.finish(validatedBytes: 112 * kib);
    expect(speed.bytesPerSecond, 112 * kib);
    transfer(1024 * kib);
    expect(speed.bytesPerSecond, 416 * kib);
  });

  test('concurrent and duplicate progress cannot inflate the estimate', () {
    final range = speed.begin();
    final other = speed.begin();
    range.progress(64 * kib);
    range.progress(256 * kib);
    range.progress(64 * kib);
    other.progress(112 * kib);
    now += second;
    expect(speed.bytesPerSecond, 112 * kib);
    other.finish();
    expect(speed.bytesPerSecond, 256 * kib);
    range.finish(validatedBytes: 256 * kib);
    now += second;
    range.finish(validatedBytes: 1024 * kib);
    expect(speed.bytesPerSecond, 256 * kib);
  });

  test('discarded and tiny ranges never replace a valid sample', () {
    transfer(400 * kib);
    final aborted = speed.begin();
    now += second;
    aborted.progress(100);
    expect(speed.bytesPerSecond, 100);
    aborted.finish();
    transfer(32 * kib - 1);
    final burst = speed.begin();
    now += const Duration(milliseconds: 1);
    burst.finish(validatedBytes: 500 * kib);
    expect(speed.bytesPerSecond, 400 * kib);
  });

  test('fresh book and a new read after idle are independent', () {
    transfer(100 * kib);
    expect(RangeThroughput(now: () => now).bytesPerSecond, isNull);
    now += second * 29;
    expect(speed.bytesPerSecond, 100 * kib);
    now += second;
    expect(speed.bytesPerSecond, isNull);
    transfer(700 * kib);
    expect(speed.bytesPerSecond, 700 * kib);
  });
}
