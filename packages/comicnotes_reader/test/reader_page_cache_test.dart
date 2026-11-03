import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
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
