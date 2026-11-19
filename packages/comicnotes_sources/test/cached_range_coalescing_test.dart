import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test('cached first block does not split the three adjacent misses', () async {
    final input = _RecordingSource(64);
    final cache = CachedRandomAccessDataSource(
      input,
      blockSize: 4,
      maxCachedBytes: 32,
    );
    addTearDown(cache.close);
    await cache.read(0, 1);
    input.requests.clear();
    expect(await cache.read(0, 16), List.generate(16, (i) => i));
    expect(input.requests, [(4, 12)]);
    expect(await cache.read(1, 14), List.generate(14, (i) => i + 1));
    expect(input.requests, [(4, 12)]);
  });

  test('cached middle block divides only the actual missing runs', () async {
    final input = _RecordingSource(64);
    final cache = CachedRandomAccessDataSource(
      input,
      blockSize: 4,
      maxCachedBytes: 32,
    );
    addTearDown(cache.close);
    await cache.read(4, 1);
    input.requests.clear();
    expect(await cache.read(0, 16), List.generate(16, (i) => i));
    expect(input.requests, [(0, 4), (8, 8)]);
  });

  test('overlapping readers join all registered blocks of one range', () async {
    final input = _RecordingSource(64)..gate = Completer<void>();
    final cache = CachedRandomAccessDataSource(
      input,
      blockSize: 4,
      maxCachedBytes: 32,
    );
    addTearDown(cache.close);
    final first = cache.read(0, 16);
    final overlap = cache.read(4, 8);
    await Future<void>.delayed(Duration.zero);
    final pendingRequests = List<(int, int)>.of(input.requests);
    input.gate!.complete();
    final results = await Future.wait([first, overlap]);
    // Release and join all work before asserting, so a regression cannot leave
    // teardown waiting on our synthetic network gate forever.
    expect(pendingRequests, [(0, 16)]);
    expect(results.first, List.generate(16, (i) => i));
    expect(results.last, List.generate(8, (i) => i + 4));
    expect(input.lengthCalls, 1);
  });

  test(
    'concurrent length callers share validation and failed lookup is retryable',
    () async {
      final input = _RecordingSource(64)..lengthGate = Completer<int>();
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 32,
      );
      addTearDown(cache.close);
      final a = cache.length();
      final b = cache.length();
      final checkedA = expectLater(a, throwsStateError);
      final checkedB = expectLater(b, throwsStateError);
      input.lengthGate!.complete(-1);
      await Future.wait([checkedA, checkedB]);
      expect(input.lengthCalls, 1);
      input.lengthGate = null;
      expect(await cache.length(), 64);
      expect(input.lengthCalls, 2);
    },
  );

  test(
    'a failed coalesced request does not leave poisoned pending blocks',
    () async {
      final input = _RecordingSource(64)..failNext = true;
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 32,
      );
      addTearDown(cache.close);
      await expectLater(cache.read(0, 16), throwsStateError);
      expect(await cache.read(0, 16), List.generate(16, (i) => i));
      expect(input.requests, [(0, 16), (0, 16)]);
    },
  );

  test(
    'partial cache never requests blocks past the caller range or EOF',
    () async {
      final input = _RecordingSource(18);
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 32,
      );
      addTearDown(cache.close);
      await cache.read(8, 1);
      input.requests.clear();
      expect(await cache.read(10, 50), List.generate(8, (i) => i + 10));
      expect(input.requests, [(12, 6)]);
      expect(input.requests.every((r) => r.$1 + r.$2 <= 18), isTrue);
    },
  );

  test('cancelled caller returns before a shared range finishes', () async {
    final input = _RecordingSource(64)..gate = Completer<void>();
    final cache = CachedRandomAccessDataSource(
      input,
      blockSize: 4,
      maxCachedBytes: 32,
    );
    addTearDown(cache.close);
    final cancellation = CancellationController();
    final cancelled = cache.readCancellable(
      0,
      16,
      cancellation: cancellation.token,
    );
    final survivor = cache.read(4, 8);
    var cancellationFinished = false;
    final failed = expectLater(
      cancelled,
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    ).then((_) => cancellationFinished = true);
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await Future<void>.delayed(Duration.zero);
    final finishedBeforeRange = cancellationFinished;
    input.gate!.complete();
    await failed;
    expect(await survivor, List.generate(8, (i) => i + 4));
    expect(finishedBeforeRange, isTrue);
    expect(input.requests, [(0, 16)]);
  });

  test('cancelled page does not wait for shared length validation', () async {
    final input = _RecordingSource(64)..lengthGate = Completer<int>();
    final cache = CachedRandomAccessDataSource(
      input,
      blockSize: 4,
      maxCachedBytes: 32,
    );
    addTearDown(cache.close);
    final cancellation = CancellationController();
    var cancellationFinished = false;
    final rejected = expectLater(
      cache.readCancellable(0, 4, cancellation: cancellation.token),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    ).then((_) => cancellationFinished = true);
    final survivor = cache.read(4, 4);
    cancellation.cancel();
    await Future<void>.delayed(Duration.zero);
    final finishedBeforeLength = cancellationFinished;
    input.lengthGate!.complete(64);
    await rejected;
    expect(await survivor, [4, 5, 6, 7]);
    expect(finishedBeforeLength, isTrue);
    expect(input.lengthCalls, 1);
    expect(input.requests, [(4, 4)]);
  });

  test(
    'late range failure after caller cancellation remains retryable',
    () async {
      final input = _RecordingSource(64)
        ..gate = Completer<void>()
        ..failNext = true;
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 32,
      );
      addTearDown(cache.close);
      final cancellation = CancellationController();
      final rejected = expectLater(
        cache.readCancellable(0, 4, cancellation: cancellation.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      cancellation.cancel();
      await rejected;
      input.gate!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(await cache.read(0, 4), [0, 1, 2, 3]);
      expect(input.requests, [(0, 4), (0, 4)]);
    },
  );

  test(
    'cache capacity limits each batch and close does not expose late bytes',
    () async {
      final input = _RecordingSource(64)..gate = Completer<void>();
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      final read = cache.read(0, 24);
      final failed = expectLater(read, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      final pendingRequests = List<(int, int)>.of(input.requests);
      final closed = cache.close();
      input.gate!.complete();
      await Future.wait([failed, closed]);
      expect(pendingRequests, [(0, 8)]);
      expect(input.closed, isTrue);
      expect(input.requests, [(0, 8)]);
      await expectLater(cache.read(0, 1), throwsStateError);
    },
  );
}

class _RecordingSource implements RandomAccessDataSource {
  _RecordingSource(int length)
    : bytes = Uint8List.fromList(List.generate(length, (i) => i % 256));
  final Uint8List bytes;
  final requests = <(int, int)>[];
  Completer<void>? gate;
  Completer<int>? lengthGate;
  int lengthCalls = 0;
  bool failNext = false;
  bool closed = false;
  @override
  String get identifier => 'recording-source';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async {
    lengthCalls++;
    return lengthGate == null ? bytes.length : await lengthGate!.future;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    requests.add((offset, maxLength));
    await gate?.future;
    if (failNext) {
      failNext = false;
      throw StateError('Synthetic range failure');
    }
    if (closed) throw StateError('closed source');
    return bytes.sublist(offset, math.min(offset + maxLength, bytes.length));
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
