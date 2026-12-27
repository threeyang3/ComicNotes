import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CancellationToken;
import 'package:comicnotes_reader/src/archive_read_ahead.dart';
import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const kib = 1024;
  const mib = 1024 * kib;
  late int? rate;
  late Map<int, int> sizes;
  late ArchiveReadAhead policy;
  late List<int> starts;
  late Map<int, CancellationToken> tokens;

  setUp(() {
    rate = 112 * kib;
    starts = [];
    sizes = {};
    tokens = {};
    policy = ArchiveReadAhead(
      pageBytes: (page) => sizes[page] ?? 512 * kib,
      bytesPerSecond: () => rate,
    );
  });

  ReaderPageCache create({
    Set<int> pending = const {},
    int? failure,
    Completer<Uint8List>? gate,
    Completer<Uint8List>? neighbor,
  }) {
    final blocked = gate ?? Completer<Uint8List>();
    addTearDown(() {
      if (!blocked.isCompleted) blocked.complete(Uint8List(1));
    });
    final cache = ReaderPageCache(
      pageCount: 50,
      ahead: 6,
      behind: 0,
      overlapAdjacentPage: true,
      overlapDelay: const Duration(milliseconds: 1500),
      archiveReadAhead: policy,
      readPage: (_) => throw StateError('expected cancellable read'),
      readPageCancellable: (page, token) async {
        starts.add(page);
        tokens[page] = token;
        if (page == failure) throw StateError('failed range');
        if (page == 2 && neighbor != null) return token.wait(neighbor.future);
        return pending.contains(page)
            ? token.wait(blocked.future)
            : Uint8List.fromList([page]);
      },
    );
    addTearDown(cache.dispose);
    return cache;
  }

  test('overlap requires both headroom and small entries', () {
    rate = 2 * mib;
    expect(policy.canOverlap(0, 1), isFalse);
    sizes[1] = 512 * kib - 1;
    expect(policy.canOverlap(0, 1), isTrue);
    rate = 512 * kib;
    expect(policy.canOverlap(0, 1), isFalse);
    sizes[0] = sizes[1] = 64 * kib;
    expect(policy.canOverlap(0, 1), isTrue);
    for (final slow in [null, 0, 255 * kib]) {
      rate = slow;
      expect(policy.canOverlap(0, 1), isFalse);
    }
  });

  testWidgets('adjacent generation follows spread edges and committed turns', (
    tester,
  ) async {
    final hints = <(int, int?)>[];
    late final ReaderPageCache cache;
    cache = ReaderPageCache(
      pageCount: 16,
      ahead: 3,
      behind: 0,
      readPage: (page) async {
        hints.add((page, cache.adjacentHint(page)));
        return Uint8List.fromList([page]);
      },
    );
    addTearDown(cache.dispose);
    cache.focus([8, 7]);
    await tester.pump();
    expect(hints, [(8, 9), (7, null), (9, 10), (10, null), (11, null)]);
    hints.clear();
    cache.focus([5, 6], backwards: true);
    await tester.pump();
    expect(hints, [(5, 4), (6, null), (4, 3), (3, null), (2, null)]);
    hints.clear();
    await cache.request(13, priority: ReaderPagePriority.preview).future;
    cache.focus([15]);
    await tester.pump();
    cache.focus([0], backwards: true);
    await tester.pump();
    expect(hints, [(13, null), (15, null), (0, null)]);
  });

  testWidgets(
    'hints skip a ready or pending neighbor and pause with prefetch',
    (tester) async {
      final cache = create(pending: {9});
      cache.focus([8]);
      await tester.pump();
      expect(cache.adjacentHint(8), isNull);
      expect(cache.adjacentHint(9), 10);
      cache.setReadAheadPaused(true);
      expect(cache.adjacentHint(9), isNull);
      cache.focus([7]);
      cache.setReadAheadPaused(false);
      await tester.pump();
      expect(cache.adjacentHint(7), isNull);
      cache.dispose();
    },
  );

  testWidgets('idle windows progressively warm a slow archive', (tester) async {
    final cache = create();
    cache.focus([0]);
    await tester.pump();
    expect(starts, [0, 1]);
    await tester.pump(const Duration(milliseconds: 399));
    expect(starts, [0, 1]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(starts, [0, 1, 2]);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(starts, [0, 1, 2, 3, 4]);
    await tester.pump(const Duration(seconds: 3));
    expect(starts, [0, 1, 2, 3, 4, 5, 6]);
    expect(await cache.get(6), [6]);
    expect(starts.where((p) => p == 6), hasLength(1));
  });

  testWidgets(
    'large neighbor starts immediately, deeper reads fit byte budget',
    (tester) async {
      sizes[1] = sizes[2] = sizes[3] = 1700 * kib;
      final cache = create();
      cache.focus([0]);
      await tester.pump(const Duration(seconds: 2));
      expect(starts, [0, 1]);
      await tester.pump(const Duration(seconds: 3));
      expect(starts, [0, 1, 2]);
      cache.focus([1]);
      await tester.pump();
      expect(starts, [0, 1, 2]);
      // An explicit turn can bypass speculation and its byte limit.
      expect(await cache.get(7), [7]);
      cache.dispose();
    },
  );

  testWidgets('a short divider can warm the following scan during dwell', (
    tester,
  ) async {
    sizes[1] = 96 * kib;
    sizes[2] = 1500 * kib;
    final cache = create();
    cache.focus([0]);
    await tester.pump();
    expect(starts, [0, 1]);
    await tester.pump(const Duration(milliseconds: 400));
    expect(starts, [0, 1, 2]);
    cache.dispose();
    sizes[2] = 2 * mib;
    expect(policy.admits([1, 2], 2, 1), isFalse);
  });

  testWidgets('only fast links warm a third large entry on a short hold', (
    tester,
  ) async {
    sizes[1] = 96 * kib;
    sizes[2] = sizes[3] = 1600 * kib;
    final cache = create();
    cache.focus([0]);
    await tester.pump();
    rate = mib - 1;
    await tester.pump(const Duration(milliseconds: 400));
    expect(starts, [0, 1, 2]);
    rate = mib;
    cache.focus([0]);
    await tester.pump();
    expect(starts, [0, 1, 2]);
    await tester.pump(const Duration(milliseconds: 400));
    expect(starts, [0, 1, 2, 3]);
    cache.dispose();
    sizes[3] = 3 * mib;
    expect(policy.admits([1, 2, 3], 3, 1), isFalse);
  });

  testWidgets('speed is rechecked after a fast page, not frozen on open', (
    tester,
  ) async {
    rate = 2 * mib;
    final cache = create();
    cache.focus([0]);
    await tester.pump();
    expect(starts, [0, 1, 2]);
    rate = 112 * kib;
    await tester.pump(const Duration(milliseconds: 400));
    expect(starts, [0, 1, 2]);
    rate = 2 * mib;
    await tester.pump(const Duration(milliseconds: 1600));
    expect(starts, [0, 1, 2, 3, 4]);
    cache.dispose();
  });

  for (final slowed in [true, false]) {
    testWidgets('adopted transfer samples current throughput (slow=$slowed)', (
      tester,
    ) async {
      rate = 2 * mib;
      sizes[1] = sizes[2] = 128 * kib;
      final cache = create(pending: {1});
      cache.focus([0]);
      await tester.pump();
      cache.focus([1]);
      await tester.pump(const Duration(milliseconds: 1499));
      expect(starts, [0, 1]);
      if (slowed) rate = 112 * kib;
      await tester.pump(const Duration(seconds: 8));
      expect(starts, slowed ? [0, 1] : [0, 1, 2]);
      expect(tokens[1]!.isCancelled, isFalse);
    });
  }

  testWidgets('no timer while loading the visible page or while paused', (
    tester,
  ) async {
    final cache = create(pending: {0});
    cache.focus([0]);
    await tester.pump(const Duration(seconds: 6));
    expect(starts, [0]);
    cache.focus([10]);
    await tester.pump();
    cache.setReadAheadPaused(true);
    await tester.pump(const Duration(seconds: 8));
    expect(starts, [0, 10, 11]);
    cache.setReadAheadPaused(false);
    await tester.pump(const Duration(milliseconds: 400));
    expect(starts.last, 12);
    cache.dispose();
  });

  testWidgets('reversing direction cancels unrelated forward speculation', (
    tester,
  ) async {
    final cache = create(pending: {9});
    cache.focus([8]);
    await tester.pump();
    cache.focus([7], backwards: true);
    await tester.pump();
    expect(tokens[9]!.isCancelled, isTrue);
    expect(starts, [8, 9, 7, 6]);
    await tester.pump(const Duration(seconds: 2));
    expect(starts, [8, 9, 7, 6, 5, 4, 3]);
    expect(cache.cachedPage(9), isNull);
    cache.dispose();
  });

  for (final event in ['trim', 'dispose', 'range error']) {
    testWidgets('$event abandons idle expansion', (tester) async {
      final cache = create(failure: event == 'range error' ? 1 : null);
      cache.focus([0]);
      await tester.pump();
      if (event == 'trim') cache.trimMemory();
      if (event == 'dispose') cache.dispose();
      await tester.pump(const Duration(seconds: 10));
      expect(starts, [0, 1]);
    });
  }

  testWidgets('early neighbor failure stops expansion after adoption', (
    tester,
  ) async {
    sizes[1] = sizes[2] = 128 * kib;
    rate = 2 * mib;
    final gate = Completer<Uint8List>();
    final cache = create(pending: {1}, failure: 2, gate: gate);
    cache.focus([0]);
    await tester.pump();
    cache.focus([1]);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(starts, [0, 1, 2]);
    gate.complete(Uint8List(1));
    await tester.pump(const Duration(seconds: 8));
    expect(starts, [0, 1, 2]);
    await expectLater(cache.get(2), throwsStateError);
    expect(starts, [0, 1, 2, 2]);
  });

  for (final shared in [false, true]) {
    testWidgets('foreground failure releases only idle work (shared=$shared)', (
      tester,
    ) async {
      sizes[1] = sizes[2] = 128 * kib;
      rate = 2 * mib;
      final gate = Completer<Uint8List>();
      final neighbor = Completer<Uint8List>();
      final cache = create(pending: {1}, gate: gate, neighbor: neighbor);
      cache.focus([0]);
      await tester.pump();
      cache.focus([1]);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(starts, [0, 1, 2]);
      final request = shared ? cache.request(2) : null;
      gate.completeError(StateError('foreground failed'));
      await tester.pump();
      expect(tokens[2]!.isCancelled, !shared);
      neighbor.complete(Uint8List.fromList([2]));
      await tester.pump(const Duration(seconds: 8));
      if (request != null) expect(await request.future, [2]);
      request?.dispose();
      expect(starts, [0, 1, 2]);
      expect(cache.cachedPage(2) != null, shared);
    });
  }
}
