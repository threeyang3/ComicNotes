import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CancellationToken, SourceErrorKind, SourceException;
import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'a prepared spread respects both cache limits before first focus',
    () async {
      final pages = {0: Uint8List(2), 1: Uint8List(3), 2: Uint8List(1)};
      final cache = ReaderPageCache(
        readPage: (_) => throw StateError('unexpected second read'),
        pageCount: 3,
        maxBytes: 5,
        maxPages: 2,
        ahead: 0,
        behind: 0,
        initialPages: pages,
      );
      addTearDown(cache.dispose);
      cache.focus([0, 1]);
      expect(cache.cachedBytes, 5);
      expect(cache.cachedPages, 2);
      expect(await cache.get(0), same(pages[0]));
      expect(cache.cachedPage(1), same(pages[1]));
      expect(cache.cachedPage(2), isNull);
      final small = ReaderPageCache(
        readPage: (_) async => Uint8List(0),
        pageCount: 3,
        maxBytes: 2,
        initialPages: pages,
      );
      addTearDown(small.dispose);
      expect(small.cachedBytes, 2);
      expect(small.cachedPages, 1);
      expect(
        () => ReaderPageCache(
          readPage: (_) async => Uint8List(0),
          pageCount: 2,
          initialPages: pages,
        ),
        throwsRangeError,
      );
    },
  );

  test(
    'a late listener still receives a page error after closing the reader',
    () async {
      final pending = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 1,
        readPage: (_) => pending.future,
      );
      final request = cache.request(0);
      cache.dispose();
      final error = StateError('document closed');
      pending.completeError(error);
      await flush();
      await expectLater(request.future, throwsA(same(error)));
      request.dispose();
    },
  );

  test(
    'the last consumer cancels a ZIP read, and a new consumer can retry',
    () async {
      final tokens = <CancellationToken>[];
      final pending = Completer<Uint8List>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(Uint8List(0));
      });
      final cache = ReaderPageCache(
        pageCount: 2,
        readPage: (_) => throw StateError('expected the cancellable API'),
        readPageCancellable: (page, cancellation) {
          tokens.add(cancellation);
          return tokens.length == 1
              ? cancellation.wait(pending.future)
              : Future.value(Uint8List.fromList([page]));
        },
      );
      addTearDown(cache.dispose);
      final first = cache.request(1, priority: ReaderPagePriority.preview);
      final second = cache.request(1);
      first.dispose();
      expect(tokens.single.isCancelled, isFalse);
      final result = expectLater(
        second.future,
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      second.dispose();
      expect(tokens.single.isCancelled, isTrue);
      final retry = cache.request(1);
      expect(await retry.future, [1]);
      retry.dispose();
      await result;
      expect(tokens, hasLength(2));
      expect(cache.cachedPages, 1);
    },
  );

  test(
    'a cancelled preview still draining leaves a slot for visible pages',
    () async {
      final reads = <int>[];
      final draining = Completer<Uint8List>();
      late CancellationToken token;
      final cache = ReaderPageCache(
        pageCount: 10,
        maxConcurrentReads: 2,
        readPage: (_) => throw StateError('expected the cancellable API'),
        readPageCancellable: (page, cancellation) {
          reads.add(page);
          if (page == 1) {
            token = cancellation;
            // A ZIP worker can only observe cancellation after it exits.
            return draining.future;
          }
          return Future.value(Uint8List.fromList([page]));
        },
      );
      addTearDown(() {
        cache.dispose();
        if (!draining.isCompleted) draining.complete(Uint8List(0));
      });
      final old = cache.request(1, priority: ReaderPagePriority.preview);
      old.dispose();
      expect(token.isCancelled, isTrue);
      final latest = cache.request(2, priority: ReaderPagePriority.preview);
      final visible = cache.request(3);
      expect(reads, [1, 3]);
      expect(await visible.future, [3]);
      expect(reads, [1, 3]);

      draining.complete(Uint8List.fromList([1]));
      expect(await latest.future, [2]);
      expect(reads, [1, 3, 2]);
      expect(cache.cachedPage(1), isNull);
      latest.dispose();
      visible.dispose();
    },
  );

  test(
    'a quick back-turn keeps the next nearby transfer for the return turn',
    () async {
      final reads = <int>[];
      final pending = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 10,
        ahead: 4,
        behind: 1,
        maxConcurrentReads: 2,
        readPage: (_) => throw StateError('expected the cancellable API'),
        readPageCancellable: (page, token) {
          reads.add(page);
          return page == 3
              ? token.wait(pending.future)
              : Future.value(Uint8List.fromList([page]));
        },
      );
      addTearDown(cache.dispose);
      cache.focus([2]);
      await flush();
      expect(reads, [2, 3]);
      cache.focus([1], backwards: true);
      expect(await cache.get(1), [1]);
      cache.focus([2]);
      pending.complete(Uint8List.fromList([3]));
      expect(await cache.get(3), [3]);
      expect(reads.where((page) => page == 3), hasLength(1));
    },
  );

  test('jumping to a new spread cancels irrelevant speculative work', () async {
    final tokens = <int, CancellationToken>{};
    final pending = Completer<Uint8List>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(Uint8List(0));
    });
    final cache = ReaderPageCache(
      pageCount: 40,
      ahead: 1,
      behind: 0,
      readPage: (_) => throw StateError('expected the cancellable API'),
      readPageCancellable: (page, cancellation) {
        tokens[page] = cancellation;
        return page == 1
            ? cancellation.wait(pending.future)
            : Future.value(Uint8List.fromList([page]));
      },
    );
    addTearDown(cache.dispose);
    cache.focus([0]);
    await flush();
    final speculative = tokens[1]!;
    expect(speculative.isCancelled, isFalse);
    cache.focus([30]);
    await flush();
    expect(speculative.isCancelled, isTrue);
    expect(tokens.keys, [0, 1, 30, 31]);
    expect(cache.cachedPages, 3);
  });

  test('equidistant eviction favors the page touched more recently', () async {
    final cache = ReaderPageCache(
      pageCount: 10,
      maxPages: 3,
      ahead: 0,
      behind: 0,
      readPage: (page) async => Uint8List.fromList([page]),
    );
    addTearDown(cache.dispose);
    await cache.get(2);
    await cache.get(5);
    await cache.get(2);
    cache.focus([4, 3]);
    await flush();
    expect(cache.cachedPage(2), [2]);
    expect(cache.cachedPage(5), isNull);
  });

  testWidgets(
    'a long forward and reverse spread run releases every offscreen buffer',
    (tester) async {
      // Track actual allocations and evictions independently of cache counters.
      // Vary density in runs so both the byte and page limits take effect.
      const pages = 1024;
      final resident = <Uint8List>{};
      var peakPages = 0, peakBytes = 0;
      final cache = ReaderPageCache(
        pageCount: pages,
        maxBytes: 128,
        maxPages: 8,
        readPage: (page) async {
          final bytes = Uint8List((page ~/ 32).isEven ? 12 : 32);
          ByteData.sublistView(bytes).setUint16(0, page);
          resident.add(bytes);
          return bytes;
        },
        onEvicted: resident.remove,
      );
      addTearDown(cache.dispose);
      for (var turn = 0; turn < pages; turn++) {
        final reverse = turn >= pages ~/ 2;
        final first = (reverse ? pages - 1 - turn : turn) * 2;
        final spread = [first + 1, first];
        cache.focus(spread, backwards: reverse);
        await tester.idle();
        if (turn % 73 == 0) {
          cache.trimMemory();
          expect(resident, hasLength(2));
        }
        for (final page in spread) {
          final bytes = cache.cachedPage(page)!;
          expect(ByteData.sublistView(bytes).getUint16(0), page);
          expect(resident, contains(bytes));
        }
        final size = resident.fold<int>(
          0,
          (size, bytes) => size + bytes.length,
        );
        expect(cache.cachedPages, resident.length);
        expect(cache.cachedBytes, size);
        if (resident.length > peakPages) peakPages = resident.length;
        if (size > peakBytes) peakBytes = size;
      }
      expect(peakPages, cache.maxPages);
      expect(peakBytes, cache.maxBytes);
      cache.dispose();
      expect(resident, isEmpty);
      expect(cache.cachedBytes, 0);
    },
  );

  test(
    'memory pressure keeps the visible spread and stops read-ahead',
    () async {
      final reads = <int>[];
      final evicted = <int>[];
      final cache = ReaderPageCache(
        pageCount: 100,
        ahead: 2,
        behind: 1,
        onEvicted: (bytes) => evicted.add(bytes.first),
        readPage: (page) async {
          reads.add(page);
          return Uint8List.fromList([page]);
        },
      );
      addTearDown(cache.dispose);
      cache.focus([10, 11]);
      await flush();
      expect(reads, [10, 11, 12, 13, 9]);
      expect(cache.cachedPages, 5);

      cache.trimMemory();
      expect(cache.cachedPages, 2);
      expect(cache.cachedBytes, 2);
      expect(evicted, unorderedEquals([12, 13, 9]));
      expect(await cache.get(10), [10]);
      expect(await cache.get(11), [11]);
      cache.setReadAheadPaused(true);
      cache.setReadAheadPaused(false);
      await flush();
      expect(reads, [10, 11, 12, 13, 9]);

      cache.focus([11, 12]);
      await flush();
      expect(reads, [10, 11, 12, 13, 9, 12, 13, 14]);
      expect(cache.cachedPages, 5);
    },
  );

  test('memory pressure prevents active speculation from refilling', () async {
    final reads = <int>[];
    final pending = Completer<Uint8List>();
    final cache = ReaderPageCache(
      pageCount: 20,
      ahead: 3,
      behind: 0,
      readPage: (page) {
        reads.add(page);
        return page == 1
            ? pending.future
            : Future.value(Uint8List.fromList([page]));
      },
    );
    addTearDown(cache.dispose);
    cache.focus([0]);
    await flush();
    expect(reads, [0, 1]);
    cache.trimMemory();
    pending.complete(Uint8List.fromList([1]));
    await flush();
    expect(reads, [0, 1]);
    expect(cache.cachedPages, 1);
    expect(await cache.get(0), [0]);

    cache.focus([1]);
    await flush();
    expect(reads, [0, 1, 1, 2, 3, 4]);
  });

  test('memory pressure does not abandon a loading current page', () async {
    final reads = <int>[];
    final pending = Completer<Uint8List>();
    final cache = ReaderPageCache(
      pageCount: 20,
      readPage: (page) {
        reads.add(page);
        return pending.future;
      },
    );
    addTearDown(cache.dispose);
    cache.focus([10]);
    final current = cache.request(10);
    cache.trimMemory();
    pending.complete(Uint8List.fromList([10]));
    expect(await current.future, [10]);
    current.dispose();
    await flush();
    expect(cache.cachedPages, 1);
    expect(await cache.get(10), [10]);
    expect(reads, [10]);
  });

  for (final explicitGet in [false, true]) {
    test(
      'focus replacement releases old queued interest (get=$explicitGet)',
      () async {
        final reads = <int>[];
        final pending = <int, Completer<Uint8List>>{};
        final cache = ReaderPageCache(
          pageCount: 100,
          maxConcurrentReads: 1,
          ahead: 0,
          behind: 0,
          readPage: (page) {
            reads.add(page);
            return (pending[page] = Completer<Uint8List>()).future;
          },
        );
        addTearDown(cache.dispose);
        final blocked = cache.get(0);
        cache.focus([1]);
        final retained = explicitGet ? cache.get(1) : null;
        cache.focus([50]);
        final current = cache.request(50);
        pending[0]!.complete(Uint8List.fromList([0]));
        await blocked;
        await flush();
        expect(reads, [0, 50]);
        pending[50]!.complete(Uint8List.fromList([50]));
        expect(await current.future, [50]);
        current.dispose();
        await flush();
        if (retained != null) {
          expect(reads, [0, 50, 1]);
          pending[1]!.complete(Uint8List.fromList([1]));
          expect(await retained, [1]);
        } else {
          expect(reads, [0, 50]);
        }
      },
    );
  }

  test(
    'a new focus adopts shared queued pages before releasing the old focus',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 10,
        maxConcurrentReads: 1,
        ahead: 0,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      final blocked = cache.get(0);
      cache.focus([1, 2]);
      cache.focus([2, 3]);
      pending[0]!.complete(Uint8List.fromList([0]));
      await blocked;
      await flush();
      expect(reads, [0, 2]);
      pending[2]!.complete(Uint8List.fromList([2]));
      await flush();
      expect(reads, [0, 2, 3]);
      pending[3]!.complete(Uint8List.fromList([3]));
      await flush();
      expect(reads, [0, 2, 3]);
      expect(await cache.get(2), [2]);
      expect(cache.cachedPages, 2);
    },
  );

  test(
    'released viewports cannot delay a new viewport in the same focus',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 100,
        maxConcurrentReads: 1,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      final first = cache.request(0);
      final skipped = [cache.request(1), cache.request(2)];
      final current = cache.request(50);
      first.dispose();
      for (final request in skipped) {
        request.dispose();
        request.dispose();
        await expectLater(request.future, throwsStateError);
      }
      expect(reads, [0]);
      pending[0]!.complete(Uint8List.fromList([0]));
      expect(await first.future, [0]);
      await flush();
      expect(reads, [0, 50]);
      expect(
        cache.cachedPages,
        0,
      ); // The abandoned active page is not retained.
      pending[50]!.complete(Uint8List.fromList([50]));
      expect(await current.future, [50]);
      current.dispose();
      expect(cache.cachedPages, 1);
    },
  );

  for (final explicitGet in [false, true]) {
    test('released views preserve shared demand (get=$explicitGet)', () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 10,
        maxConcurrentReads: 1,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      final active = cache.get(0);
      final first = cache.request(1);
      final second = cache.request(1);
      final retained = explicitGet ? cache.get(1) : second.future;
      expect(first.future, same(retained));
      first.dispose();
      if (explicitGet) second.dispose();
      pending[0]!.complete(Uint8List.fromList([0]));
      await active;
      await flush();
      expect(reads, [0, 1]);
      pending[1]!.complete(Uint8List.fromList([1]));
      expect(await retained, [1]);
      second.dispose();
      expect(await cache.get(1), [1]);
      expect(reads, [0, 1]);
    });
  }

  test('a new viewport reuses an abandoned in-flight read', () async {
    var reads = 0;
    final pending = Completer<Uint8List>();
    final cache = ReaderPageCache(
      pageCount: 10,
      readPage: (_) {
        reads++;
        return pending.future;
      },
    );
    addTearDown(cache.dispose);
    final first = cache.request(3);
    first.dispose();
    final replacement = cache.request(3);
    expect(replacement.future, same(first.future));
    expect(reads, 1);
    pending.complete(Uint8List.fromList([3]));
    expect(await replacement.future, [3]);
    replacement.dispose();
    expect(await cache.get(3), [3]);
    expect(reads, 1);
  });

  test(
    'releasing a viewport preserves the internal read-ahead consumer',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 10,
        maxConcurrentReads: 1,
        ahead: 1,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      cache.focus([0]);
      pending[0]!.complete(Uint8List.fromList([0]));
      await flush();
      expect(reads, [0, 1]);
      final view = cache.request(1);
      view.dispose();
      pending[1]!.complete(Uint8List.fromList([1]));
      expect(await view.future, [1]);
      expect(await cache.get(1), [1]);
      expect(reads, [0, 1]);
    },
  );

  test(
    'foreground bursts share the read budget and deduplicate queued pages',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      var active = 0;
      var peak = 0;
      final cache = ReaderPageCache(
        pageCount: 100,
        readPage: (page) async {
          reads.add(page);
          active++;
          if (active > peak) peak = active;
          try {
            return await (pending[page] = Completer<Uint8List>()).future;
          } finally {
            active--;
          }
        },
      );
      addTearDown(cache.dispose);
      final results = [for (var page = 0; page < 12; page++) cache.get(page)];
      expect(identical(cache.get(9), results[9]), isTrue);
      expect(reads, [0, 1, 2]);
      expect(peak, 3);

      for (var page = 0; page < 12; page++) {
        pending[page]!.complete(Uint8List.fromList([page]));
        expect(await results[page], [page]);
        await flush();
        expect(active, lessThanOrEqualTo(3));
      }
      expect(reads, List.generate(12, (page) => page));
      expect(peak, 3);
    },
  );

  test(
    'latest visible page bypasses old foreground work; stale reads do not refill cache',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 100,
        maxConcurrentReads: 2,
        ahead: 0,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      final oldReads = [for (var page = 0; page < 5; page++) cache.get(page)];
      expect(reads, [0, 1]);
      cache.focus([50]);
      final page50 = cache.get(50);
      pending[0]!.complete(Uint8List.fromList([0]));
      await flush();
      expect(reads, [0, 1, 50]);

      cache.focus([60]);
      final page60 = cache.get(60);
      pending[1]!.complete(Uint8List.fromList([1]));
      await flush();
      expect(reads, [0, 1, 50, 60]);
      pending[50]!.complete(Uint8List.fromList([50]));
      expect(await page50, [50]);
      await flush();
      expect(cache.cachedPages, 0);
      pending[60]!.complete(Uint8List.fromList([60]));
      expect(await page60, [60]);
      await flush();
      expect(cache.cachedPages, 1);
      for (var page = 2; page < 5; page++) {
        pending[page]!.complete(Uint8List.fromList([page]));
        await flush();
      }
      expect(await Future.wait(oldReads), [
        [0],
        [1],
        [2],
        [3],
        [4],
      ]);
      expect(cache.cachedPages, 1);
      expect(await cache.get(60), [60]);
      expect(reads.where((page) => page == 60).length, 1);
    },
  );

  test(
    'foreground demand shares speculative reads and outranks unstarted speculation',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final cache = ReaderPageCache(
        pageCount: 20,
        maxConcurrentReads: 1,
        ahead: 2,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      addTearDown(cache.dispose);
      cache.focus([0]);
      pending[0]!.complete(Uint8List.fromList([0]));
      await flush();
      expect(reads, [0, 1]);
      final adopted = cache.get(1);
      final foreground = cache.get(15);
      pending[1]!.complete(Uint8List.fromList([1]));
      expect(await adopted, [1]);
      await flush();
      expect(reads, [0, 1, 15]);
      pending[15]!.complete(Uint8List.fromList([15]));
      expect(await foreground, [15]);
      await flush();
      expect(reads, [0, 1, 15, 2]);
      pending[2]!.complete(Uint8List.fromList([2]));
      await flush();
    },
  );

  test(
    'dispose settles queued demand and lets active reads finish without caching',
    () async {
      final reads = <int>[];
      final active = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 20,
        maxConcurrentReads: 1,
        readPage: (page) {
          reads.add(page);
          return active.future;
        },
      );
      final first = cache.get(0);
      final queued = cache.get(1);
      final queuedFailure = expectLater(queued, throwsStateError);
      final detachedView = cache.get(3);
      cache.focus([10]); // Its internal waiter must also handle disposal.
      cache.dispose();
      cache.dispose();
      await queuedFailure;
      await expectLater(cache.get(2), throwsStateError);
      await flush();
      await expectLater(detachedView, throwsStateError);
      expect(reads, [0]);
      active.complete(Uint8List.fromList([0]));
      expect(await first, [0]);
      await flush();
      expect(reads, [0]);
      expect(cache.cachedPages, 0);
      expect(cache.cachedBytes, 0);
    },
  );

  test('synchronous read failures free the budget and permit retry', () async {
    var attempts = 0;
    final reads = <int>[];
    final cache = ReaderPageCache(
      pageCount: 10,
      maxConcurrentReads: 1,
      readPage: (page) {
        reads.add(page);
        if (page == 0 && attempts++ == 0) throw StateError('source closed');
        return Future.value(Uint8List.fromList([page]));
      },
    );
    addTearDown(cache.dispose);
    final failure = expectLater(cache.get(0), throwsStateError);
    final next = cache.get(1);
    await failure;
    expect(await next, [1]);
    expect(await cache.get(0), [0]);
    expect(reads, [0, 1, 0]);
  });

  test('oversized results remain readable without growing the cache', () async {
    var reads = 0;
    final cache = ReaderPageCache(
      pageCount: 10,
      maxBytes: 4,
      maxPages: 1,
      readPage: (page) async {
        reads++;
        return Uint8List(page == 0 ? 10 : 3);
      },
    );
    addTearDown(cache.dispose);
    final first = cache.get(0);
    expect(identical(cache.get(0), first), isTrue);
    expect((await first).length, 10);
    expect(cache.cachedBytes, 0);
    await cache.get(1);
    await cache.get(2);
    expect(cache.cachedBytes, 3);
    expect(cache.cachedPages, 1);
    expect(reads, 3);
  });

  test(
    'large pages retain visible and nearest pages, stop wasteful read-ahead',
    () async {
      final reads = <int>[];
      final cache = ReaderPageCache(
        pageCount: 30,
        maxBytes: 6,
        readPage: (page) async {
          reads.add(page);
          return Uint8List.fromList([page, page, page]);
        },
      );
      cache.focus([10]);
      await flush();
      expect(reads, [10, 11, 12]);
      expect(cache.cachedBytes, 6);
      await cache.get(10);
      await cache.get(11);
      expect(reads, [10, 11, 12]);
      cache.setReadAheadPaused(true);
      cache.setReadAheadPaused(false);
      await flush();
      expect(reads, [10, 11, 12]);
      cache.focus([11]);
      await flush();
      expect(reads, contains(12));
      expect(cache.cachedBytes, lessThanOrEqualTo(6));
      cache.dispose();
    },
  );
  test(
    'visible page first, bounded read-ahead, revisits reuse bytes',
    () async {
      final reads = <int>[];
      final visible = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 100,
        readPage: (page) async {
          reads.add(page);
          return page == 10 ? visible.future : Uint8List.fromList([page]);
        },
      );
      cache.focus([10]);
      await flush();
      expect(reads, [10]);
      visible.complete(Uint8List.fromList([10]));
      await flush();
      expect(reads, [10, 11, 12, 13, 14, 15, 16, 9, 8]);
      expect(await cache.get(11), [11]);
      expect(await cache.get(10), [10]);
      expect(reads.length, 9);
      cache.dispose();
    },
  );

  test(
    'independent pages overlap one neighbor after a visible turn catches up',
    () async {
      final reads = <int>[];
      final blocked = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 12,
        maxConcurrentReads: 2,
        overlapAdjacentPage: true,
        readPage: (page) async {
          reads.add(page);
          return page == 1 ? blocked.future : Uint8List.fromList([page]);
        },
      );
      addTearDown(cache.dispose);
      cache.focus([0]);
      await flush();
      expect(reads, [0, 1]);
      cache.setReadAheadPaused(true);
      cache.focus([1]);
      await flush();
      expect(reads, [0, 1]);
      cache.setReadAheadPaused(false);
      await flush();
      expect(reads, [0, 1, 2]);
      blocked.complete(Uint8List.fromList([1]));
      await flush();
      expect(reads.where((page) => page == 1 || page == 2), [1, 2]);
      expect(cache.cachedPage(3), isNotNull);
    },
  );

  testWidgets(
    'archive turns adopt one slow read and cancel both stale reads on a jump',
    (tester) async {
      final starts = <int>[];
      final tokens = <int, CancellationToken>{};
      final blocked = Completer<Uint8List>();
      addTearDown(() => blocked.complete(Uint8List(1)));
      final cache = ReaderPageCache(
        pageCount: 60,
        ahead: 4,
        behind: 1,
        overlapAdjacentPage: true,
        overlapDelay: const Duration(milliseconds: 1500),
        readPage: (_) => throw StateError('expected cancellable reads'),
        readPageCancellable: (page, token) {
          starts.add(page);
          tokens[page] = token;
          return page == 40 || page == 10
              ? Future.value(Uint8List.fromList([page]))
              : token.wait(blocked.future);
        },
      );
      addTearDown(cache.dispose);
      cache.focus([40]);
      await tester.pump();
      final preview = cache.request(5, priority: ReaderPagePriority.preview);
      addTearDown(preview.dispose);
      expect(starts, [40, 41, 5]);
      cache.focus([41]);
      await tester.pump(const Duration(milliseconds: 1499));
      expect(starts, [40, 41, 5]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(starts, [40, 41, 5, 42]);

      // One preview and two archive reads occupy the three source slots.
      // A reverse jump must not wait for either obsolete archive transfer.
      cache.focus([10], backwards: true);
      await tester.pump();
      expect(tokens[41]!.isCancelled, isTrue);
      expect(tokens[42]!.isCancelled, isTrue);
      expect(tokens[5]!.isCancelled, isFalse);
      expect(starts, [40, 41, 5, 42, 10, 9]);
      cache.focus([9], backwards: true);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(starts, [40, 41, 5, 42, 10, 9, 8]);
      expect(cache.cachedPage(41), isNull);
      expect(cache.cachedPage(42), isNull);
    },
  );

  group('delayed archive overlap', () {
    const window = Duration(milliseconds: 1500);
    final starts = <int>[];
    late Completer<Uint8List> visible;
    late ReaderPageCache cache;

    Future<void> catchUp(WidgetTester tester, {bool failNext = false}) async {
      starts.clear();
      visible = Completer<Uint8List>();
      cache = ReaderPageCache(
        pageCount: 30,
        ahead: 2,
        behind: 0,
        overlapAdjacentPage: true,
        overlapDelay: window,
        readPage: (page) async {
          starts.add(page);
          if (page == 1) return visible.future;
          if (failNext && page == 2) throw StateError('slow neighbor');
          return Uint8List.fromList([page]);
        },
      );
      addTearDown(cache.dispose);
      cache.focus([0]);
      await tester.pump();
      cache.focus([1]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(starts, [0, 1]);
    }

    testWidgets('fast completion releases the queue without waiting', (
      tester,
    ) async {
      await catchUp(tester);
      // Only speculation is delayed. A new viewport still gets a slot.
      expect(await cache.get(20), [20]);
      visible.complete(Uint8List.fromList([1]));
      await tester.pump();
      expect(starts, [0, 1, 20, 2, 3]);
      await tester.pump(window);
      expect(starts, [0, 1, 20, 2, 3]);
    });

    testWidgets('pause resets the window and a failed neighbor stays idle', (
      tester,
    ) async {
      await catchUp(tester, failNext: true);
      cache.setReadAheadPaused(true);
      await tester.pump(window);
      cache.setReadAheadPaused(false);
      await tester.pump(const Duration(milliseconds: 1499));
      expect(starts, [0, 1]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(starts, [0, 1, 2]);
      visible.complete(Uint8List.fromList([1]));
      await tester.pump();
      expect(starts, [0, 1, 2, 3]);
    });

    for (final event in ['error', 'jump', 'trim', 'dispose']) {
      testWidgets('$event clears delayed speculation', (tester) async {
        await catchUp(tester);
        switch (event) {
          case 'error':
            visible.completeError(StateError('failed foreground'));
          case 'jump':
            cache.focus([18]);
          case 'trim':
            cache.trimMemory();
          case 'dispose':
            cache.dispose();
        }
        await tester.pump();
        await tester.pump(window);
        if (!visible.isCompleted) visible.complete(Uint8List(1));
        await tester.pump();
        expect(starts, event == 'jump' ? [0, 1, 18, 19, 20] : [0, 1]);
      });
    }
  });

  test('turning pages retains an in-flight read still ahead', () async {
    final reads = <int>[];
    final slowPage = Completer<void>();
    final cache = ReaderPageCache(
      pageCount: 5,
      ahead: 2,
      behind: 0,
      readPage: (page) async {
        reads.add(page);
        if (page == 2) await slowPage.future;
        return Uint8List.fromList([page]);
      },
    );
    addTearDown(cache.dispose);
    cache.focus([0]);
    await flush();
    expect(reads, [0, 1, 2]);

    cache.focus([1]);
    await flush();
    slowPage.complete();
    await flush();

    cache.focus([2]);
    await flush();
    expect(await cache.get(2), [2]);
    expect(reads, [0, 1, 2, 3, 4]);
  });

  test('a paused turn keeps a still-adjacent cancellable read', () async {
    final reads = <int>[];
    final pending = Completer<Uint8List>();
    final tokens = <CancellationToken>[];
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(Uint8List.fromList([2]));
    });
    final cache = ReaderPageCache(
      pageCount: 4,
      ahead: 2,
      behind: 0,
      readPage: (_) => throw StateError('expected the cancellable API'),
      readPageCancellable: (page, cancellation) {
        reads.add(page);
        if (page != 2) return Future.value(Uint8List.fromList([page]));
        tokens.add(cancellation);
        return cancellation.wait(pending.future);
      },
    );
    addTearDown(cache.dispose);
    cache.focus([0]);
    await flush();
    expect(reads, [0, 1, 2]);

    cache.setReadAheadPaused(true);
    cache.focus([1]);
    await flush();
    expect(tokens.single.isCancelled, isFalse);

    pending.complete(Uint8List.fromList([2]));
    await flush();
    expect(cache.cachedPage(2), [2]);
    expect(reads, [0, 1, 2]);

    cache.setReadAheadPaused(false);
    await flush();
    expect(reads, [0, 1, 2, 3]);
  });

  test('jump replaces speculative queue and foreground bypasses it', () async {
    final reads = <int>[];
    final slow = Completer<Uint8List>();
    final cache = ReaderPageCache(
      pageCount: 100,
      readPage: (page) async {
        reads.add(page);
        return page == 1 ? slow.future : Uint8List.fromList([page]);
      },
    );
    cache.focus([0]);
    await flush();
    expect(reads, [0, 1]);
    cache.focus([50]);
    await flush();
    expect(reads, [0, 1, 50]);
    expect(await cache.get(50), [50]);
    slow.complete(Uint8List.fromList([1]));
    await flush();
    expect(reads, [0, 1, 50, 51, 52, 53, 54, 55, 56, 49, 48]);
    cache.dispose();
  });

  test(
    'pausing read-ahead preserves foreground and resumes the latest queue',
    () async {
      final reads = <int>[];
      final firstSpeculation = Completer<Uint8List>();
      final latestSpeculation = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 20,
        maxBytes: 4,
        ahead: 2,
        behind: 1,
        readPage: (page) async {
          reads.add(page);
          return switch (page) {
            1 => firstSpeculation.future,
            9 => latestSpeculation.future,
            _ => Uint8List.fromList([page]),
          };
        },
      );
      cache.focus([0]);
      await flush();
      expect(reads, [0, 1]);

      cache.setReadAheadPaused(true);
      cache.focus([10], backwards: true);
      expect(await cache.get(10), [10]);
      firstSpeculation.complete(Uint8List.fromList([1]));
      await flush();
      expect(reads, [0, 1, 10]);

      cache.setReadAheadPaused(false);
      await flush();
      expect(reads, [0, 1, 10, 9]);
      // Resume while oversized speculation from a previous focus is in flight.
      cache.setReadAheadPaused(true);
      cache.focus([15]);
      expect(await cache.get(15), [15]);
      cache.setReadAheadPaused(false);
      await flush();
      expect(reads, [0, 1, 10, 9, 15]);
      latestSpeculation.complete(Uint8List.fromList([9, 9, 9, 9, 9]));
      await flush();
      expect(reads, [0, 1, 10, 9, 15, 16, 17, 14]);
      expect(cache.cachedBytes, 4);
      cache.dispose();
    },
  );

  test('single-flight and byte-bounded LRU', () async {
    final reads = <int>[];
    final cache = ReaderPageCache(
      pageCount: 100,
      maxBytes: 6,
      readPage: (page) async {
        reads.add(page);
        return Uint8List.fromList([page, page, page]);
      },
    );
    await Future.wait([cache.get(0), cache.get(0)]);
    await cache.get(1);
    await cache.get(0); // Touch 0, evict 1 next.
    await cache.get(2);
    expect(cache.cachedBytes, 6);
    expect(cache.cachedPages, 2);
    await cache.get(1);
    expect(reads, [0, 1, 2, 1]);
    cache.dispose();
  });

  test(
    'failed prefetch retries on demand and does not stop next pages',
    () async {
      var attempts = 0;
      final cache = ReaderPageCache(
        pageCount: 4,
        readPage: (page) async {
          if (page == 1 && attempts++ == 0) throw StateError('network');
          return Uint8List.fromList([page]);
        },
      );
      cache.focus([0]);
      await flush();
      expect(cache.cachedPages, 3);
      expect(await cache.get(1), [1]);
      expect(attempts, 2);
      cache.dispose();
    },
  );

  test(
    'backward reading prioritizes earlier pages; close stops queue',
    () async {
      final reads = <int>[];
      final pending = Completer<Uint8List>();
      final cache = ReaderPageCache(
        pageCount: 20,
        readPage: (page) async {
          reads.add(page);
          return page == 9 ? pending.future : Uint8List.fromList([page]);
        },
      );
      cache.focus([10, 11], backwards: true);
      await flush();
      expect(reads, [10, 11, 9]);
      cache.dispose();
      pending.complete(Uint8List.fromList([9]));
      await flush();
      expect(reads, [10, 11, 9]);
      expect(cache.cachedBytes, 0);
    },
  );
}
