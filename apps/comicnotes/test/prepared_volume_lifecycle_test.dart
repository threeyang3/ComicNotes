import 'dart:ui' show Size;
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/reader/reader_volume_preparation.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

const _spread = ReaderPreferences(doublePage: true, coverAlone: false);
final _cancelledRead = throwsA(
  isA<SourceException>().having(
    (error) => error.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a warm spread transfers finished bytes once and keeps pending reads',
    () async {
      final raw = _Document();
      final prepared = PreparedVolumeDocument.warming(
        raw,
        page: 0,
        preferences: _spread,
      );
      expect(prepared.takeInitialPages(), isEmpty);
      raw.pending[0]!.complete(_Document.bytes);
      await Future<void>.delayed(Duration.zero);
      final pages = prepared.takeInitialPages();
      expect(pages.keys, [0]);
      expect(pages[0], same(_Document.bytes));
      expect(prepared.takeInitialPages(), isEmpty);
      final pending = prepared.readPage(1);
      raw.pending[1]!.complete(_Document.bytes);
      expect(await pending, same(_Document.bytes));
      expect(prepared.takeInitialPages(), isEmpty);
      expect(raw.reads, [0, 1]);
      await prepared.close();
      expect(prepared.takeInitialPages, throwsStateError);
    },
  );

  test(
    'closing from another error zone drains an abandoned page read',
    () async {
      final raw = _Document();
      final prepared = PreparedVolumeDocument(raw, {});
      final uncaught = <Object>[];
      runZonedGuarded(() {
        prepared.readPage(1).ignore();
      }, (error, _) => uncaught.add(error));
      final closing = prepared.close();
      raw.pending[1]!.completeError(StateError('abandoned page'));
      await Future<void>.delayed(Duration.zero);
      expect(uncaught, isEmpty);
      await closing.timeout(const Duration(seconds: 1));
      expect(raw.closes, 1);
    },
  );

  for (final warming in [false, true]) {
    test(
      'prepared bytes respect source revocation (warming: $warming)',
      () async {
        final raw = _Document();
        final session = SourceSession();
        final inner = LeasedDocument(SessionDocument(raw, session), () {});
        final prepared = warming
            ? PreparedVolumeDocument.warming(
                inner,
                page: 0,
                preferences: const ReaderPreferences(),
              )
            : PreparedVolumeDocument(inner, {0: _Document.bytes});
        if (warming) {
          raw.releaseAll();
          await Future<void>.delayed(Duration.zero);
        }
        session.revoke();
        expect(prepared.takeInitialPages, throwsA(isA<SourceException>()));
        await expectLater(
          prepared.readPage(0),
          throwsA(isA<SourceException>()),
        );
        await expectLater(
          prepared.readCover(),
          throwsA(isA<SourceException>()),
        );
        await prepared.close();
        expect(raw.closes, 1);
        expect(raw.reads, warming ? [0] : isEmpty);
      },
    );
  }

  test(
    'warming reads only the visible spread and shares overlapping readers',
    () async {
      final inner = _Document();
      final prepared = PreparedVolumeDocument.warming(
        inner,
        page: 0,
        preferences: _spread,
      );
      final first = prepared.readPage(0);
      final second = prepared.readPage(0);
      final before = List<int>.of(inner.reads);
      inner.releaseAll();
      final bytes = await Future.wait([first, second]);
      await prepared.close();
      expect(before, [0, 1]);
      expect(inner.reads, [0, 1]);
      expect(bytes.first, bytes.last);
      expect(inner.pageListsBuilt, 0);
      expect(inner.closes, 1);
    },
  );

  test('a page-cache retry does not adopt a cancelled prepared read', () async {
    final source = _CancellableDocument();
    final prepared = PreparedVolumeDocument.warming(
      LeasedDocument(SessionDocument(source, SourceSession()), () {}),
      page: 0,
      preferences: const ReaderPreferences(),
    );
    addTearDown(() async {
      source.releaseAll();
      await prepared.close();
    });
    final cache = ReaderPageCache(
      pageCount: prepared.pageCount,
      readPage: prepared.readPage,
      readPageCancellable: prepared.cancellablePageRead,
    );
    addTearDown(cache.dispose);

    final preview = cache.request(1, priority: ReaderPagePriority.preview);
    final visible = cache.request(1);
    final abandoned = expectLater(visible.future, _cancelledRead);
    preview.dispose();
    final oldRead = source.cancellableReads.single;
    expect(oldRead.cancellation.isCancelled, isFalse);
    visible.dispose();
    expect(oldRead.cancellation.isCancelled, isTrue);

    final retry = cache.request(1);
    retry.future.ignore();
    expect(source.cancellableReads, hasLength(2));
    final newRead = source.cancellableReads.last;
    expect(newRead.cancellation.isCancelled, isFalse);
    oldRead.completion.complete(Uint8List.fromList([1]));
    await abandoned;
    newRead.completion.complete(Uint8List.fromList([2]));
    expect(await retry.future, [2]);
    retry.dispose();
    expect(await cache.get(1), [2]);
    expect(source.reads, [0, 1, 1]);
  });

  test('closing wrapped CBZ warm-up cancels its ZIP budget wait', () async {
    final encoded = ZipEncoder().encodeBytes(
      Archive()..addFile(ArchiveFile.bytes('page.jpg', Uint8List(4096))),
    );
    final bytes = ByteData.sublistView(encoded);
    final directory = bytes.getUint32(encoded.length - 6, Endian.little);
    expect(bytes.getUint16(directory + 10, Endian.little), 8);
    // Reserve two competing 48 MiB buffers without allocating either output.
    bytes.setUint32(directory + 24, 48 * 1024 * 1024, Endian.little);
    final holderSource = _ZipBudgetSource(encoded);
    final holder = await CbzDocument.openSource(
      holderSource,
      id: const DocumentId('zip-budget-holder'),
    );
    addTearDown(holder.close);
    final queuedSource = _ZipBudgetSource(encoded);
    final queued = await CbzDocument.openSource(
      queuedSource,
      id: const DocumentId('zip-budget-waiter'),
    );
    addTearDown(queued.close);
    holderSource.pauseNext = true;
    final active = expectLater(
      holder.readPage(0),
      throwsA(isA<ComicDocumentException>()),
    );
    try {
      await holderSource.started.future;
      final initialReads = queuedSource.reads;
      var leasesReleased = 0;
      final prepared = PreparedVolumeDocument.warming(
        LeasedDocument(
          SessionDocument(queued, SourceSession()),
          () => leasesReleased++,
        ),
        page: 0,
        preferences: const ReaderPreferences(),
      );
      addTearDown(prepared.close);
      final read = expectLater(prepared.readPage(0), _cancelledRead);
      await Future<void>.delayed(Duration.zero);
      expect(queuedSource.reads, initialReads);
      final closing = prepared.close();
      expect(prepared.close(), same(closing));
      await Future.wait([read, closing]).timeout(const Duration(seconds: 2));
      expect(holderSource.resumed.isCompleted, isFalse);
      expect(queuedSource.reads, initialReads);
      expect(queuedSource.closes, 1);
      expect(leasesReleased, 1);
    } finally {
      holderSource.resumed.complete();
      await active;
    }
  });

  test(
    'consumed warming still belongs to close until its IO has settled',
    () async {
      final inner = _Document();
      final prepared = PreparedVolumeDocument.warming(
        inner,
        page: 0,
        preferences: _spread,
      );
      final page = prepared.readPage(0);
      final rejected = expectLater(page, throwsStateError);
      final close = prepared.close();
      final again = prepared.close();
      final sameClose = identical(close, again);
      await Future<void>.delayed(Duration.zero);
      final closedBeforeReads = inner.closes;
      inner.releaseAll();
      await Future.wait([rejected, close, again]);
      expect(sameClose, isTrue);
      expect(closedBeforeReads, 0);
      expect(inner.closes, 1);
      expect(inner.reads, [0, 1]);
      await expectLater(prepared.readPage(2), throwsStateError);
      await expectLater(prepared.readCover(), throwsStateError);
      expect(inner.reads, [0, 1]);
    },
  );

  test(
    'unconsumed warming errors remain observable without uncaught errors',
    () async {
      final inner = _Document();
      final prepared = PreparedVolumeDocument.warming(
        inner,
        page: 0,
        preferences: const ReaderPreferences(),
      );
      inner.pending[0]!.completeError(
        const ComicDocumentException('synthetic failure'),
      );
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        prepared.readPage(0),
        throwsA(isA<ComicDocumentException>()),
      );
      await prepared.close();
      expect(inner.closes, 1);
    },
  );

  test(
    'all close callers observe the same cleanup failure without closing twice',
    () async {
      final inner = _Document()..failClose = true;
      final prepared = PreparedVolumeDocument(inner, {
        0: Uint8List.fromList([1]),
      });
      final first = prepared.close();
      final again = prepared.close();
      final sameClose = identical(first, again);
      await Future.wait([
        expectLater(first, throwsStateError),
        expectLater(again, throwsStateError),
      ]);
      expect(sameClose, isTrue);
      expect(inner.closes, 1);
      expect(inner.reads, isEmpty);
    },
  );

  test(
    'cancelled spread preparation joins both page reads before returning',
    () async {
      final inner = _Document();
      final cancel = CancellationController();
      final task = prepareVolumeFirstScreen(
        inner,
        page: 0,
        preferences: _spread,
        viewport: const Size(800, 600),
        devicePixelRatio: 1,
        cancellation: cancel.token,
      );
      var settled = false;
      task.then<void>(
        (_) => settled = true,
        onError: (Object _, StackTrace _) {
          settled = true;
        },
      );
      final rejected = expectLater(task, throwsA(isA<SourceException>()));
      final started = List<int>.of(inner.reads);
      cancel.cancel();
      inner.release(0);
      await Future<void>.delayed(Duration.zero);
      final returnedWhileSecondPending = settled;
      inner.releaseAll();
      await rejected;
      await inner.close();
      expect(started, [0, 1]);
      expect(returnedWhileSecondPending, isFalse);
      expect(inner.closes, 1);
    },
  );

  testWidgets('both visible pages start before decoding either page', (
    tester,
  ) async {
    final inner = _Document();
    final cancel = CancellationController();
    final result = await tester.runAsync(() async {
      final task = prepareVolumeFirstScreen(
        inner,
        page: 0,
        preferences: _spread,
        viewport: const Size(800, 600),
        devicePixelRatio: 1,
        cancellation: cancel.token,
      );
      final started = List<int>.of(inner.reads);
      inner.releaseAll();
      final values = await task;
      await inner.close();
      return (started: started, values: values);
    });
    expect(result!.started, [0, 1]);
    expect(result.values.keys, [0, 1]);
    expect(inner.pageListsBuilt, 0);
    expect(inner.closes, 1);
    expect(tester.takeException(), isNull);
  });

  test('pre-cancelled and invalid-page preparation start no reads', () async {
    final inner = _Document();
    final cancel = CancellationController()..cancel();
    await expectLater(
      prepareVolumeFirstScreen(
        inner,
        page: 0,
        preferences: _spread,
        viewport: const Size(800, 600),
        devicePixelRatio: 1,
        cancellation: cancel.token,
      ),
      throwsA(isA<SourceException>()),
    );
    await expectLater(
      prepareVolumeFirstScreen(
        inner,
        page: 5,
        preferences: _spread,
        viewport: const Size(800, 600),
        devicePixelRatio: 1,
        cancellation: CancellationController().token,
      ),
      throwsRangeError,
    );
    expect(inner.reads, isEmpty);
    await inner.close();
  });

  test(
    'continuous and cover-alone layouts do not prefetch an extra page',
    () async {
      for (final preferences in [
        const ReaderPreferences(layout: 'continuous', doublePage: true),
        const ReaderPreferences(doublePage: true, coverAlone: true),
      ]) {
        final inner = _Document();
        final prepared = PreparedVolumeDocument.warming(
          inner,
          page: 0,
          preferences: preferences,
        );
        final started = List<int>.of(inner.reads);
        inner.releaseAll();
        await prepared.readPage(0);
        await prepared.close();
        expect(started, [0]);
        expect(inner.reads, [0]);
      }
    },
  );

  test(
    'warming respects a known wide page and keeps source read order',
    () async {
      const preferences = ReaderPreferences(
        doublePage: true,
        coverAlone: false,
        direction: 'rightToLeft',
      );
      for (final (page, expected) in [
        (0, [0]),
        (1, [1]),
        (3, [2, 3]),
      ]) {
        final inner = _Document();
        final prepared = PreparedVolumeDocument.warming(
          inner,
          page: page,
          preferences: preferences,
          standalonePages: const [1],
        );
        inner.releaseAll();
        await prepared.close();
        expect(inner.reads, expected);
        expect(inner.pageListsBuilt, 0);
      }
    },
  );
}

class _Document extends ComicDocument {
  final reads = <int>[];
  final pending = <int, Completer<Uint8List>>{};
  int pageListsBuilt = 0;
  int closes = 0;
  bool failClose = false;
  static final bytes = Uint8List.fromList(
    image.encodePng(image.Image(width: 8, height: 12)),
  );
  @override
  DocumentId get id => const DocumentId('prepared-fixture');
  @override
  String get fingerprint => 'prepared-fixture';
  @override
  int get pageCount => 4;
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('page-$index'),
    index: index,
    sourceName: '$index.png',
    size: bytes.length,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes.length,
      crc32: index,
    ),
  );
  @override
  List<ComicPage> get pages {
    pageListsBuilt++;
    return [for (var index = 0; index < pageCount; index++) pageAt(index)];
  }

  @override
  List<DocumentPage> get documentPages => [
    for (var i = 0; i < pageCount; i++)
      DocumentPage(
        id: pageAt(i).id,
        pageIndex: i,
        sourceName: '$i.png',
        locator: pageAt(i).locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) {
    reads.add(index);
    return pending.putIfAbsent(index, Completer<Uint8List>.new).future;
  }

  void release(int index) {
    final completion = pending[index];
    if (completion != null && !completion.isCompleted) {
      completion.complete(bytes);
    }
  }

  void releaseAll() {
    for (final index in pending.keys.toList()) {
      release(index);
    }
  }

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw StateError('Synthetic cleanup failure');
  }
}

class _CancellableDocument extends _Document
    implements CancellableComicPageReads {
  final cancellableReads =
      <({CancellationToken cancellation, Completer<Uint8List> completion})>[];

  @override
  CancellableComicPageRead get cancellablePageRead => _readCancellable;

  Future<Uint8List> _readCancellable(
    int index,
    CancellationToken cancellation,
  ) async {
    reads.add(index);
    final completion = Completer<Uint8List>();
    cancellableReads.add((cancellation: cancellation, completion: completion));
    final bytes = await completion.future;
    cancellation.throwIfCancelled();
    return bytes;
  }

  @override
  void releaseAll() {
    super.releaseAll();
    for (final read in cancellableReads) {
      if (!read.completion.isCompleted) {
        read.completion.complete(_Document.bytes);
      }
    }
  }
}

final class _ZipBudgetSource implements RandomAccessDataSource {
  _ZipBudgetSource(this.bytes);

  final Uint8List bytes;
  final started = Completer<void>();
  final resumed = Completer<void>();
  bool pauseNext = false;
  int reads = 0;
  int closes = 0;

  @override
  String get identifier => 'zip-budget-fixture';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    reads++;
    if (pauseNext) {
      pauseNext = false;
      started.complete();
      await resumed.future;
      throw const ComicDocumentException('synthetic interrupted entry read');
    }
    return Uint8List.sublistView(
      bytes,
      offset,
      math.min(bytes.length, offset + maxLength),
    );
  }

  @override
  Future<void> close() async {
    closes++;
  }
}
