import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test(
    'all close callers join pending length validation and one upstream close',
    () async {
      final source = _Source();
      final cache = CachedRandomAccessDataSource(
        source,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      final length = cache.length();
      final rejected = expectLater(length, throwsStateError);
      final close = cache.close();
      final repeated = cache.close();
      var finished = false;
      close.then<void>((_) => finished = true);
      await Future<void>.delayed(Duration.zero);
      final before = (closed: source.closes, finished: finished);
      source.lengthGate.complete(8);
      await Future.wait([close, repeated, rejected]);
      expect(identical(close, repeated), isTrue);
      expect(before.closed, 0);
      expect(before.finished, isFalse);
      expect(source.closes, 1);
      expect(source.reads, 0);
      await expectLater(cache.length(), throwsStateError);
    },
  );

  test(
    'pending range is joined and late data is not published after close',
    () async {
      final source = _Source()..lengthGate.complete(8);
      final cache = CachedRandomAccessDataSource(
        source,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      final read = cache.read(0, 4);
      final rejected = expectLater(read, throwsStateError);
      await source.readStarted.future;
      final close = cache.close();
      final repeated = cache.close();
      final closedBeforeRelease = source.closes;
      source.readGate.complete(Uint8List.fromList([1, 2, 3, 4]));
      await Future.wait([rejected, close, repeated]);
      expect(identical(close, repeated), isTrue);
      expect(closedBeforeRelease, 0);
      expect(source.closes, 1);
      expect(source.reads, 1);
      await expectLater(cache.read(0, 1), throwsStateError);
    },
  );

  test('cancelling the owner interrupts its remote range read', () async {
    final source = _CancellableSource()..lengthGate.complete(8);
    final owner = CancellationController();
    final cache = CachedRandomAccessDataSource(
      source,
      blockSize: 4,
      maxCachedBytes: 8,
      ownerCancellation: owner.token,
    );
    addTearDown(cache.close);

    final rejected = expectLater(
      cache.read(0, 4),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
    await source.readStarted.future;
    owner.cancel();
    await rejected;
    await cache.close();
    expect(source.readGate.isCompleted, isFalse);
    expect(source.closes, 1);
    source.readGate.complete(Uint8List(4));
  });

  test('cleanup error is shared and does not repeat upstream close', () async {
    final source = _Source()..failClose = true;
    final cache = CachedRandomAccessDataSource(
      source,
      blockSize: 4,
      maxCachedBytes: 8,
    );
    final close = cache.close();
    final repeated = cache.close();
    await Future.wait([
      expectLater(close, throwsStateError),
      expectLater(repeated, throwsStateError),
    ]);
    expect(identical(close, repeated), isTrue);
    expect(source.closes, 1);
    await expectLater(cache.close(), throwsStateError);
    expect(source.closes, 1);
  });
}

class _Source implements RandomAccessDataSource {
  final lengthGate = Completer<int>();
  final readGate = Completer<Uint8List>();
  final readStarted = Completer<void>();
  int reads = 0;
  int closes = 0;
  bool failClose = false;
  @override
  String get identifier => 'cache-lifecycle-fixture';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() => lengthGate.future;
  @override
  Future<Uint8List> read(int offset, int maxLength) {
    reads++;
    if (!readStarted.isCompleted) readStarted.complete();
    return readGate.future;
  }

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw StateError('Synthetic upstream close failure');
  }
}

class _CancellableSource extends _Source
    implements CancellableRandomAccessDataSource {
  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) {
    final reading = read(offset, maxLength);
    return cancellation?.wait(reading) ?? reading;
  }
}
