import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'fast range padding respects current rate, hits and caller limits',
    () async {
      const block = 32 * 1024;
      final input = _FineRangeSource()..recentBytesPerSecond = 1024 * 1024;
      final cache = CachedRandomAccessDataSource(input, blockSize: block);
      addTearDown(cache.close);

      expect(await cache.read(5 * block, 1), [5]);
      expect(await cache.read(7 * block, 1), [7]);
      expect(input.readSizes, [8 * block]);
      input.recentBytesPerSecond = 112 * 1024;
      expect(await cache.read(9 * block, 1), [9]);
      expect(input.readSizes.last, block);
      // A cached block in this window must not cause an extra request.
      input.recentBytesPerSecond = 2 * 1024 * 1024;
      expect(await cache.read(10 * block, 1), [10]);
      expect(input.readSizes, [8 * block, block, block]);
      expect(await cache.readCancellable(17 * block, 1, maxBlocksPerBatch: 4), [
        17,
      ]);
      expect(input.readSizes.last, block);
      input.recentBytesPerSecond = null;
      expect(await cache.read(25 * block, 1), [25]);
      expect(input.readSizes.last, block);
    },
  );

  test('fast padding never crosses the last partial block', () async {
    const block = 32 * 1024;
    final input = _FineRangeSource()
      ..recentBytesPerSecond = 2 * 1024 * 1024
      ..size = 11 * block + 17;
    final cache = CachedRandomAccessDataSource(input, blockSize: block);
    addTearDown(cache.close);
    final data = await cache.read(10 * block, 2 * block);
    expect(data.length, block + 17);
    expect(data.first, 10);
    expect(data[block], 11);
    expect(input.readSizes, [3 * block + 17]);
  });

  test(
    'fine alignment preserves explicit batch limits and cache capacity',
    () async {
      const block = 32 * 1024;
      final input = _FineRangeSource();
      final cache = CachedRandomAccessDataSource(input, blockSize: block);
      addTearDown(cache.close);
      await cache.read(0, 33 * block);
      expect(input.readSizes, [32 * block, block]);

      input.readSizes.clear();
      await cache.readCancellable(33 * block, 9 * block, maxBlocksPerBatch: 4);
      expect(input.readSizes, [4 * block, 4 * block, block]);
      await expectLater(
        cache.readCancellable(0, 1, maxBlocksPerBatch: 0),
        throwsArgumentError,
      );

      final small = _FineRangeSource();
      final limited = CachedRandomAccessDataSource(
        small,
        blockSize: block,
        maxCachedBytes: 3 * block,
      );
      addTearDown(limited.close);
      await limited.read(0, 5 * block);
      expect(small.readSizes, [3 * block, 2 * block]);
    },
  );

  test(
    'custom alignment still batches four blocks on a hinted source',
    () async {
      const block = 64 * 1024;
      final input = _FineRangeSource();
      final cache = CachedRandomAccessDataSource(input, blockSize: block);
      addTearDown(cache.close);
      await cache.read(0, 5 * block);
      expect(input.readSizes, [4 * block, block]);
    },
  );

  test('coalesces contiguous page reads and shares their blocks', () async {
    final remote = FakeRemoteStorageSource(
      latency: const Duration(milliseconds: 10),
    );
    final locator = SourceLocator('/large-page');
    remote.addFile(locator, List<int>.generate(48, (i) => i));
    final cache = CachedRandomAccessDataSource(
      await remote.openRandomAccess(locator),
      blockSize: 4,
      maxCachedBytes: 64,
    );
    addTearDown(cache.close);
    final results = await Future.wait([cache.read(0, 48), cache.read(4, 4)]);
    expect(results.first, List<int>.generate(48, (i) => i));
    expect(results.last, [4, 5, 6, 7]);
    expect(remote.requestCount, 3); // Previously 12 sequential requests.
    expect(await cache.read(0, 48), results.first);
    expect(remote.requestCount, 3);
  });

  test('reuses cached blocks for repeated and overlapping reads', () async {
    final remote = FakeRemoteStorageSource();
    final locator = SourceLocator('/cache.bin');
    remote.addFile(locator, List<int>.generate(16, (index) => index));
    final upstream = await remote.openRandomAccess(locator);
    final cache = CachedRandomAccessDataSource(
      upstream,
      blockSize: 4,
      maxCachedBytes: 8,
    );
    addTearDown(cache.close);

    expect(await cache.read(1, 2), [1, 2]);
    expect(remote.requestCount, 1);
    expect(await cache.read(2, 2), [2, 3]);
    expect(remote.requestCount, 1);
    expect(await cache.read(3, 3), [3, 4, 5]);
    expect(remote.requestCount, 2);
  });

  test('deduplicates concurrent reads for the same missing block', () async {
    final remote = FakeRemoteStorageSource(
      latency: const Duration(milliseconds: 30),
    );
    final locator = SourceLocator('/cache.bin');
    remote.addFile(locator, List<int>.generate(16, (index) => index));
    final upstream = await remote.openRandomAccess(locator);
    final cache = CachedRandomAccessDataSource(
      upstream,
      blockSize: 8,
      maxCachedBytes: 16,
    );
    addTearDown(cache.close);

    final results = await Future.wait([
      cache.read(0, 4),
      cache.read(2, 4),
      cache.read(4, 2),
    ]);

    expect(results[0], [0, 1, 2, 3]);
    expect(results[1], [2, 3, 4, 5]);
    expect(results[2], [4, 5]);
    expect(remote.requestCount, 1);
  });

  test(
    'evicts least recently used blocks when bounded cache is full',
    () async {
      final remote = FakeRemoteStorageSource();
      final locator = SourceLocator('/cache.bin');
      remote.addFile(locator, List<int>.generate(12, (index) => index));
      final upstream = await remote.openRandomAccess(locator);
      final cache = CachedRandomAccessDataSource(
        upstream,
        blockSize: 4,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);

      await cache.read(0, 1);
      await cache.read(4, 1);
      await cache.read(0, 1);
      await cache.read(8, 1);
      expect(remote.requestCount, 3);

      await cache.read(4, 1);
      expect(remote.requestCount, 4);
    },
  );

  test('fills cache blocks correctly when upstream uses short reads', () async {
    final remote = FakeRemoteStorageSource(maxBytesPerRead: 2);
    final locator = SourceLocator('/cache.bin');
    remote.addFile(locator, List<int>.generate(10, (index) => index));
    final upstream = await remote.openRandomAccess(locator);
    final cache = CachedRandomAccessDataSource(
      upstream,
      blockSize: 4,
      maxCachedBytes: 8,
    );
    addTearDown(cache.close);

    expect(await cache.read(1, 7), [1, 2, 3, 4, 5, 6, 7]);
    expect(remote.requestCount, 4);
  });

  test(
    'caller cancellation does not poison a shared in-flight block',
    () async {
      final remote = FakeRemoteStorageSource(
        latency: const Duration(milliseconds: 30),
      );
      final locator = SourceLocator('/cache.bin');
      remote.addFile(locator, List<int>.generate(8, (index) => index));
      final upstream = await remote.openRandomAccess(locator);
      final cache = CachedRandomAccessDataSource(
        upstream,
        blockSize: 8,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);
      final controller = CancellationController();

      final cancelled = cache.readCancellable(
        0,
        4,
        cancellation: controller.token,
      );
      final surviving = cache.read(2, 4);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      controller.cancel();

      await expectLater(
        cancelled,
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      expect(await surviving, [2, 3, 4, 5]);
      expect(remote.requestCount, 1);
    },
  );

  test(
    'initialContentRevision returns null when upstream only implements VersionedRandomAccessDataSource',
    () async {
      final cache = CachedRandomAccessDataSource(
        _WeakVersionedSource(),
        blockSize: 4,
        maxCachedBytes: 8,
      );
      addTearDown(cache.close);
      expect(await cache.contentRevision(), 'weak-mtime-1');
      expect(await cache.initialContentRevision(), isNull);
    },
  );
}

final class _FineRangeSource
    implements
        RandomAccessDataSource,
        RangeCacheBlockHint,
        RemoteReadThroughput {
  final readSizes = <int>[];
  int size = 2 * 1024 * 1024;
  @override
  int? recentBytesPerSecond;
  @override
  int get preferredBlockSize => 32 * 1024;
  @override
  String get identifier => 'fine-ranges';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => size;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    readSizes.add(maxLength);
    final result = Uint8List(maxLength);
    for (var i = 0; i < maxLength; i += preferredBlockSize) {
      result[i] = (offset + i) ~/ preferredBlockSize;
    }
    return result;
  }

  @override
  Future<void> close() async {}
}

final class _WeakVersionedSource implements VersionedRandomAccessDataSource {
  @override
  String get identifier => 'weak';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => 4;

  @override
  Future<Uint8List> read(int offset, int maxLength) async =>
      Uint8List.fromList([0, 1, 2, 3].sublist(offset, offset + maxLength));

  @override
  Future<String?> contentRevision() async => 'weak-mtime-1';

  @override
  Future<void> close() async {}
}
