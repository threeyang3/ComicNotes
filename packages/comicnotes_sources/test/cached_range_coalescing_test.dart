import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test(
    'a warm header leaves a full request budget for the next four blocks',
    () async {
      const block = 256 * 1024;
      final input = _RecordingSource(5 * block);
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: block,
        maxCachedBytes: 4 * block,
      );
      addTearDown(cache.close);
      await cache.read(0, 30);
      final page = await cache.read(30, input.bytes.length - 30);
      expect(page.length, input.bytes.length - 30);
      expect(page.first, 30);
      expect(page.last, 255);
      expect(input.requests, [(0, block), (block, 4 * block)]);
      expect(cache.upstreamReadBytes, input.bytes.length);
    },
  );

  test(
    'synchronous cancellation from the first read observes all range errors',
    () async {
      final cancel = CancellationController();
      final input = _RecordingSource(12)..onRead = cancel.cancel;
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);
      await expectLater(
        cache.readCancellable(0, 8, cancellation: cancel.token),
        _cancelled,
      );
      await cache.close();
      expect(cache.upstreamReadBytes, 0);
    },
  );

  test(
    'a coalesced range owns each block across short and recycled reads',
    () async {
      final input = _RecyclingSource();
      final blocks = await input.readExactBlocks(1, 10, blockSize: 4);
      input.scratch.fillRange(0, input.scratch.length, 0);
      expect(blocks, [
        [1, 2, 3, 4],
        [5, 6, 7, 8],
        [9, 10],
      ]);
      expect(blocks.map((block) => block.buffer.lengthInBytes), [4, 4, 2]);
      expect(input.requests, [(1, 10), (4, 7), (7, 4), (10, 1)]);
      await expectLater(
        input.readExactBlocks(10, 4, blockSize: 4),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.integrity,
          ),
        ),
      );
    },
  );

  test(
    'cancelled non-abortable reads drain without replacing retried bytes',
    () async {
      final input = _RecordingSource(16)..gate = Completer<void>();
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);
      final gate = input.gate!;
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final cancel = CancellationController();
      final abandoned = expectLater(
        cache.readCancellable(0, 8, cancellation: cancel.token),
        _cancelled,
      );
      await Future<void>.delayed(Duration.zero);
      cancel.cancel();
      await abandoned;
      input.gate = null;
      expect(await cache.read(1, 3).timeout(const Duration(seconds: 2)), [
        1,
        2,
        3,
      ]);
      final close = cache.close();
      await Future<void>.delayed(Duration.zero);
      expect(input.closed, isFalse);
      gate.complete();
      await close;
      expect(input.closed, isTrue);
      expect(input.requests, [(0, 8), (0, 4)]);
      expect(cache.upstreamReadBytes, 4);
    },
  );

  test(
    'a long read reuses a warm suffix even when early misses evict it',
    () async {
      final input = _RecordingSource(31);
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);
      await cache.read(24, 7);
      input.requests.clear();
      final bytes = await cache.read(1, 29);
      expect(bytes, List.generate(29, (i) => 1 + i));
      expect(input.requests, [(0, 8), (8, 8), (16, 8)]);
      expect(cache.upstreamReadBytes, 31);
      expect(cache.upstreamReadRequests, 4);
      expect(input.requests.every((r) => r.$2 <= cache.maxCachedBytes), isTrue);
      bytes[16] = 255;
      expect(await cache.read(17, 1), [17]);
      expect(input.requests, hasLength(3));
      // The early blocks cannot have remained pinned above the eight-byte cap.
      expect(await cache.read(0, 1), [0]);
      expect(input.requests.last, (0, 4));
    },
  );

  test(
    'an abandoned prefetch stops its transport and a retry can start immediately',
    () async {
      final input = _CancellableSource(32)..gate = Completer<void>();
      final cache = CachedRandomAccessDataSource(
        input,
        blockSize: 4,
        maxCachedBytes: 16,
      );
      addTearDown(cache.close);
      final cancel = CancellationController();
      final first = expectLater(
        cache.readCancellable(0, 24, cancellation: cancel.token),
        _cancelled,
      );
      await input.started.future;
      cancel.cancel();
      await first;
      final stopped = input.tokens.first.isCancelled;
      final gate = input.gate!;
      input.gate = null;
      final retry = cache.read(4, 4);
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      expect(await retry, [4, 5, 6, 7]);
      expect(stopped, isTrue);
      expect(input.requests, [(0, 16), (4, 4)]);
      expect(cache.upstreamReadBytes, 4);
      expect(await cache.read(0, 1), [0]);
      expect(input.requests.last, (0, 4));
    },
  );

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
      _cancelled,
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
      _cancelled,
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
        _cancelled,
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
  void Function()? onRead;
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
    onRead?.call();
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

final _cancelled = throwsA(
  isA<SourceException>().having(
    (error) => error.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

class _CancellableSource extends _RecordingSource
    implements CancellableRandomAccessDataSource {
  _CancellableSource(super.length);

  final started = Completer<void>();
  final tokens = <CancellationToken>[];

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) {
    tokens.add(cancellation!);
    if (!started.isCompleted) started.complete();
    return cancellation.wait(read(offset, maxLength));
  }
}

class _RecyclingSource extends _RecordingSource {
  _RecyclingSource() : super(12);

  final scratch = Uint8List(3);

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    requests.add((offset, maxLength));
    final count = math.min(
      math.min(maxLength, scratch.length),
      bytes.length - offset,
    );
    scratch.setRange(0, count, bytes, offset);
    return Uint8List.sublistView(scratch, 0, count);
  }
}
