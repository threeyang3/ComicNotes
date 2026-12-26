import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('comic-range-cache-');
    addTearDown(() => directory.delete(recursive: true));
  });

  CachedRandomAccessDataSource open(
    _Source source, {
    PersistentRangeCache? store,
    String identity = 'account:file',
    int blockSize = 4,
  }) {
    final cache = CachedRandomAccessDataSource(
      source,
      blockSize: blockSize,
      maxCachedBytes: 16,
      persistentCache: store ?? PersistentRangeCache(directory),
      persistentIdentity: identity,
    );
    addTearDown(cache.close);
    return cache;
  }

  test('warming the index respects cleanup and holds no page leases', () async {
    var generation = 0, acquired = 0, released = 0;
    final cache = PersistentRangeCache(
      directory,
      acquire: () async {
        acquired++;
        return () => released++;
      },
      generation: () => generation,
    );
    await cache.warmIndex();
    await cache.warmIndex();
    expect((acquired, released), (1, 1));
    expect(await directory.list().toList(), isEmpty);

    Future<PersistentRangeCacheSession> session() => cache.open(
      identity: 'work',
      revision: 'first',
      length: 3,
      blockSize: 3,
    );
    final write = await session();
    write.write(0, Uint8List.fromList([1, 2, 3]));
    await write.close();
    expect((acquired, released), (2, 2));
    await directory.delete(recursive: true);
    generation++;
    await Future.wait([cache.warmIndex(), cache.warmIndex()]);
    expect(acquired, released);
    expect(await directory.exists(), isTrue);
    final read = await session();
    try {
      expect(await read.read(0), isNull);
    } finally {
      await read.close();
    }
    expect(acquired, released);
  });

  test(
    'closed readers and a new manager reuse only requested blocks',
    () async {
      final firstSource = _Source();
      final first = open(firstSource);
      expect(await first.read(0, 12), List.generate(12, (i) => i));
      await first.close();
      expect(firstSource.requests, [(0, 12)]);
      expect(firstSource.revisionCalls, 1);
      expect(firstSource.closes, 1);

      final reopenedSource = _Source();
      final reopened = open(reopenedSource);
      expect(await reopened.read(0, 12), List.generate(12, (i) => i));
      expect(reopenedSource.requests, isEmpty);
      expect(reopened.persistentHitBytes, 12);
      expect(reopened.persistentHitBlocks, 3);
      expect(reopened.upstreamReadBytes, 0);
      // No speculative full-file download: an unread block still goes upstream.
      expect(await reopened.read(24, 4), [24, 25, 26, 27]);
      expect(reopenedSource.requests, [(24, 4)]);
      expect(reopenedSource.revisionCalls, 1);
    },
  );

  test('disk hits do not fragment adjacent missing blocks', () async {
    final first = open(_Source());
    await first.read(4, 4);
    await first.close();
    final source = _Source();
    final second = open(source);
    expect(await second.read(0, 16), List.generate(16, (i) => i));
    expect(source.requests, [(0, 4), (8, 8)]);
    expect(second.persistentHitBytes, 4);
  });

  for (final cancel in [false, true]) {
    test(
      'a shared disk hit returns before an earlier miss ${cancel ? "is cancelled" : "fails"}',
      () async {
        final first = open(_Source());
        await first.read(4, 4);
        await first.close();

        final started = Completer<void>();
        final gate = Completer<void>();
        final source = _Source()
          ..beforeRead = () async {
            started.complete();
            await gate.future;
            if (!cancel) throw StateError('neighbor unavailable');
          };
        final cache = open(source);
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        await cache.length();
        final owner = CancellationController();
        final mixed = expectLater(
          cache.readCancellable(
            0,
            8,
            cancellation: cancel ? owner.token : null,
          ),
          cancel
              ? throwsA(
                  isA<SourceException>().having(
                    (error) => error.kind,
                    'kind',
                    SourceErrorKind.cancelled,
                  ),
                )
              : throwsStateError,
        );
        // Exercise a reader joining during disk lookup and one arriving while
        // the transport is already waiting for an unrelated block.
        if (cancel) await started.future;
        var hitReady = false;
        final diskOnly = expectLater(
          cache.read(4, 4).then((bytes) {
            hitReady = true;
            return bytes;
          }),
          completion([4, 5, 6, 7]),
        );
        await started.future;
        await Future<void>.delayed(Duration.zero);
        final independent = hitReady;
        if (cancel) owner.cancel();
        gate.complete();
        await Future.wait([mixed, diskOnly]);
        expect(independent, isTrue);
        expect(cache.upstreamReadBytes, 0);
        expect(cache.persistentHitBlocks, 1);
        expect(source.requests, [(0, 4)]);
        source.beforeRead = null;
        expect(await cache.read(0, 8), List.generate(8, (i) => i));
        expect(source.requests, [(0, 4), (0, 4)]);
        expect(cache.persistentHitBlocks, 1);
      },
    );
  }

  test(
    'revision, identity, length and block layout isolate cached data',
    () async {
      final first = open(_Source());
      await first.read(0, 8);
      await first.close();

      for (final variant in [
        (
          source: _Source(revision: 'revision-2', seed: 80),
          identity: 'account:file',
          blockSize: 4,
        ),
        (
          source: _Source(seed: 80),
          identity: 'other-account:file',
          blockSize: 4,
        ),
        (
          source: _Source(size: 40, seed: 80),
          identity: 'account:file',
          blockSize: 4,
        ),
        (source: _Source(seed: 80), identity: 'account:file', blockSize: 8),
      ]) {
        final cached = open(
          variant.source,
          identity: variant.identity,
          blockSize: variant.blockSize,
        );
        expect(await cached.read(0, 8), List.generate(8, (i) => i + 80));
        expect(variant.source.requests, [(0, 8)]);
        expect(cached.persistentHitBytes, 0);
        await cached.close();
      }
    },
  );

  test('unknown revision never reuses or writes persistent blocks', () async {
    var acquired = 0;
    final store = PersistentRangeCache(
      directory,
      acquire: () async {
        acquired++;
        return () {};
      },
    );
    final first = open(_Source(revision: null), store: store);
    await first.read(0, 8);
    await first.close();
    final source = _Source(revision: null, seed: 90);
    final second = open(source, store: store);
    expect(await second.read(0, 8), List.generate(8, (i) => i + 90));
    expect(source.requests, [(0, 8)]);
    expect(acquired, 0);
    expect(await directory.list().toList(), isEmpty);
  });

  test('slow disk cannot accumulate an unbounded write queue', () async {
    // One four-byte payload plus its digest fits; the other blocks in this
    // synchronous batch cannot reserve another buffer while it is queued.
    final store = PersistentRangeCache(directory, maxPendingBytes: 36);
    final first = open(_Source(), store: store);
    expect(await first.read(0, 12), List.generate(12, (i) => i));
    await first.close();
    final files = (await directory.list().toList()).whereType<File>().toList();
    expect(files, hasLength(1));
    final source = _Source();
    final second = open(source, store: store);
    expect(await second.read(0, 12), List.generate(12, (i) => i));
    expect(second.persistentHitBytes, 4);
    expect(source.requests, [(4, 8)]);
  });

  test(
    'fresh revision check is shared and failure cannot serve stale bytes',
    () async {
      final first = open(_Source());
      await first.read(0, 8);
      await first.close();
      final source = _Source()..revisionGate = Completer<String?>();
      final second = open(source);
      final a = second.read(0, 4);
      final b = second.read(4, 4);
      final assertions = [
        expectLater(a, throwsStateError),
        expectLater(b, throwsStateError),
      ];
      source.revisionGate!.completeError(
        StateError('current version unavailable'),
      );
      await Future.wait(assertions);
      expect(source.revisionCalls, 1);
      expect(source.requests, isEmpty);
      expect(second.persistentHitBytes, 0);
    },
  );

  test(
    'corrupt and truncated disk blocks fall back and are repaired',
    () async {
      final first = open(_Source());
      await first.read(0, 12);
      await first.close();
      final files = (await directory.list().toList())
          .whereType<File>()
          .toList();
      final corrupted = files.singleWhere((f) => f.path.endsWith('.1.block'));
      final bytes = await corrupted.readAsBytes();
      bytes[32] ^= 1;
      await corrupted.writeAsBytes(bytes);
      await files.singleWhere((f) => f.path.endsWith('.2.block')).writeAsBytes([
        1,
      ]);

      final source = _Source();
      final second = open(source);
      expect(await second.read(0, 12), List.generate(12, (i) => i));
      expect(source.requests, [(4, 8)]);
      expect(second.persistentHitBytes, 4);
      await second.close();
      final thirdSource = _Source();
      final third = open(thirdSource);
      expect(await third.read(0, 12), List.generate(12, (i) => i));
      expect(thirdSource.requests, isEmpty);
    },
  );

  test('global byte and entry budgets evict old blocks', () async {
    // Four payload bytes plus a 32-byte digest per block; hold two blocks.
    final store = PersistentRangeCache(directory, maxBytes: 72, maxEntries: 2);
    final first = open(_Source(), store: store);
    await first.read(0, 12);
    await first.close();
    final files = (await directory.list().toList()).whereType<File>().toList();
    expect(files.length, 2);
    expect(await Future.wait(files.map((f) => f.length())), [36, 36]);
    expect(files.any((f) => f.path.endsWith('.0.block')), isFalse);
    final source = _Source();
    final second = open(source, store: store);
    expect(await second.read(4, 8), List.generate(8, (i) => i + 4));
    expect(source.requests, isEmpty);
  });

  test(
    'an indexed block replaced by an outside link is a miss',
    () async {
      final cacheDir = await Directory('${directory.path}/owned').create();
      final store = PersistentRangeCache(cacheDir);
      final source = _Source();
      final first = open(source, store: store);
      expect(await first.read(0, 4), [0, 1, 2, 3]);
      await first.close();

      final block = (await cacheDir.list().toList()).whereType<File>().single;
      final outside = await File(
        '${directory.path}/outside',
      ).writeAsBytes(await block.readAsBytes());
      await block.delete();
      await Link(block.path).create(outside.path);

      final freshSource = _Source();
      final reopened = open(freshSource, store: store);
      expect(await reopened.read(0, 4), [0, 1, 2, 3]);
      expect(freshSource.requests, [(0, 4)]);
      expect(reopened.persistentHitBytes, 0);
      await reopened.close();
      expect(await outside.length(), 36);
      expect(
        await FileSystemEntity.type(block.path, followLinks: false),
        FileSystemEntityType.file,
      );
    },
    skip: Platform.isWindows,
  );

  test(
    'unavailable disk is optional and exposes no partial cache entry',
    () async {
      final path = File('${directory.path}/not-a-directory');
      await path.writeAsString('occupied');
      final source = _Source();
      final cached = open(
        source,
        store: PersistentRangeCache(Directory(path.path)),
      );
      expect(await cached.read(0, 12), List.generate(12, (i) => i));
      await cached.close();
      expect(source.requests, [(0, 12)]);
      expect(await path.readAsString(), 'occupied');
    },
  );

  test(
    'close waits for lease acquisition and releases a late cache session',
    () async {
      final started = Completer<void>();
      final releaseAcquisition = Completer<void>();
      var releases = 0;
      final store = PersistentRangeCache(
        directory,
        acquire: () async {
          started.complete();
          await releaseAcquisition.future;
          return () => releases++;
        },
      );
      final source = _Source();
      final cached = open(source, store: store);
      final read = cached.read(0, 4);
      final rejected = expectLater(read, throwsStateError);
      await started.future;
      final closing = cached.close();
      releaseAcquisition.complete();
      await Future.wait([rejected, closing]);
      expect(releases, 1);
      expect(source.closes, 1);
      expect(source.requests, isEmpty);
    },
  );

  test(
    'partial EOF blocks are reusable without reading beyond length',
    () async {
      final first = open(_Source(size: 10));
      expect(await first.read(7, 8), [7, 8, 9]);
      await first.close();
      final source = _Source(size: 10);
      final second = open(source);
      expect(await second.read(7, 8), [7, 8, 9]);
      expect(source.requests, isEmpty);
      expect(second.persistentHitBytes, 6);
    },
  );

  test(
    'close cancels a pending version wait before closing its owner',
    () async {
      final source = _Source()..revisionGate = Completer<String?>();
      final cached = open(source);
      final rejected = expectLater(
        cached.read(0, 4),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await cached.close().timeout(const Duration(seconds: 2));
      expect(source.closes, 1);
      expect(source.requests, isEmpty);
      source.revisionGate!.complete('revision-1');
      await rejected;
      expect(await directory.list().toList(), isEmpty);
    },
  );
}

final class _Source implements InitialSourceRevision {
  _Source({this.size = 32, this.revision = 'revision-1', this.seed = 0});
  final int size, seed;
  final String? revision;
  final requests = <(int, int)>[];
  int revisionCalls = 0, closes = 0;
  Completer<String?>? revisionGate;
  Future<void> Function()? beforeRead;
  @override
  String get identifier => 'stable-file-not-signed-url';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<String?> initialContentRevision() async {
    revisionCalls++;
    return revisionGate == null ? revision : await revisionGate!.future;
  }

  @override
  Future<int> length() async => size;
  @override
  Future<Uint8List> read(int offset, int length) async {
    requests.add((offset, length));
    await beforeRead?.call();
    return Uint8List.fromList(
      List.generate(math.min(length, size - offset), (i) => seed + offset + i),
    );
  }

  @override
  Future<void> close() async => closes++;
}
