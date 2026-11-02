import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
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
}
