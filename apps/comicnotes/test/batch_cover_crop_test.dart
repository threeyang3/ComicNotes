import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes/features/covers/batch_cover_crop.dart';
import 'package:comicnotes/features/covers/batch_cover_crop_dialog.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/covers/cover_crop.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('manjian-batch-cover-');
    addTearDown(() => temporary.delete(recursive: true));
  });

  test(
    'deduplicates publications and applies rules from original pixels',
    () async {
      final first = _entry('first', 'volume-1');
      final copy = _entry('copy', 'volume-1');
      final second = _entry('second', 'volume-2');
      final catalog = MemoryLibraryCatalog([first, copy, second]);
      final reads = <DocumentId>[];
      final source = _spread();
      for (final (preset, expected) in [
        (CoverCropPreset.rightHalf, [0, 0, 255]),
        (CoverCropPreset.leftHalf, [255, 0, 0]),
      ]) {
        final result = await cropPublicationCovers(
          catalog: catalog,
          entries: [first, copy, second],
          preset: preset,
          applicationSupport: temporary,
          loadOriginal: (entry) async {
            reads.add(entry.document.id);
            return source;
          },
        );
        expect(result.saved, 2);
        expect(result.failed, 0);
        expect(result.stopped, isFalse);
        expect(reads, [first.document.id, second.document.id]);
        reads.clear();
        final uri = catalog
            .browseDocument(first.document.id)!
            .publication
            .coverUri!;
        final image = img.decodePng(await File.fromUri(uri).readAsBytes())!;
        final pixel = image.getPixel(image.width ~/ 2, image.height ~/ 2);
        expect([pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()], expected);
        expect(image.width, 150);
        expect(image.height, 200);
        expect(
          catalog.browseDocument(copy.document.id)!.publication.coverUri,
          uri,
        );
        expect(
          catalog.browseDocument(first.document.id)!.document.id,
          first.document.id,
        );
      }
    },
  );

  test(
    'a shared standard frame saves the matching pixels across shapes',
    () async {
      final spread = _entry('spread', 'volume-1');
      final portrait = _entry('portrait', 'volume-2');
      final entries = [spread, portrait];
      final catalog = MemoryLibraryCatalog(entries);
      final frame = StandardCoverFrame.fromCrop(
        const Rect.fromLTWH(.69, .065, .20, .45),
        const Size(300, 200),
      );
      final portraitSource = img.Image(width: 200, height: 300);
      img.fill(portraitSource, color: img.ColorRgb8(255, 0, 0));
      img.fillRect(
        portraitSource,
        x1: 94,
        y1: 18,
        x2: 185,
        y2: 156,
        color: img.ColorRgb8(0, 0, 255),
      );
      final result = await cropPublicationCovers(
        catalog: catalog,
        entries: entries,
        preset: CoverCropPreset.standardCoverFrame,
        standardFrame: frame,
        applicationSupport: temporary,
        loadOriginal: (entry) async => entry.document.id == spread.document.id
            ? _spread()
            : img.encodePng(portraitSource),
      );
      expect(result.saved, 2);
      expect(result.failed, 0);
      for (final (entry, width, height) in [
        (spread, 60, 90),
        (portrait, 90, 135),
      ]) {
        final uri = catalog
            .browseDocument(entry.document.id)!
            .publication
            .coverUri!;
        final output = img.decodePng(await File.fromUri(uri).readAsBytes())!;
        expect((output.width, output.height), (width, height));
        for (final x in [2, width - 3]) {
          for (final y in [2, height - 3]) {
            final pixel = output.getPixel(x, y);
            expect((pixel.r, pixel.g, pixel.b), (0, 0, 255));
          }
        }
      }
    },
  );

  test(
    'stop retains completed covers and does not open remaining books',
    () async {
      final entries = [_entry('a', 'a'), _entry('b', 'b'), _entry('c', 'c')];
      final catalog = MemoryLibraryCatalog(entries);
      var stop = false;
      var reads = 0;
      final result = await cropPublicationCovers(
        catalog: catalog,
        entries: entries,
        preset: CoverCropPreset.portrait,
        applicationSupport: temporary,
        loadOriginal: (_) async {
          reads++;
          return _spread();
        },
        isCancelled: () => stop,
        onProgress: (_, _) => stop = true,
        parallelism: 1,
      );
      expect(reads, 1);
      expect(result.saved, 1);
      expect(result.remaining, 2);
      expect(result.stopped, isTrue);
      expect(
        catalog.browseDocument(entries.first.document.id)!.publication.coverUri,
        isNotNull,
      );
      expect(
        catalog.browseDocument(entries.last.document.id)!.publication.coverUri,
        isNull,
      );
    },
  );

  test('batch cover work overlaps at most two bounded source reads', () async {
    final entries = [
      for (var index = 0; index < 5; index++)
        _entry('parallel-$index', 'parallel-$index'),
    ];
    final catalog = MemoryLibraryCatalog(entries);
    var active = 0;
    var maximum = 0;
    final result = await cropPublicationCovers(
      catalog: catalog,
      entries: entries,
      preset: CoverCropPreset.portrait,
      applicationSupport: temporary,
      loadOriginal: (_) async {
        active++;
        maximum = math.max(maximum, active);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        active--;
        return _spread();
      },
    );
    expect(result.saved, 5);
    expect(result.failed, 0);
    expect(maximum, 2);
  });

  test(
    'failed saves discard new assets but preserve existing shared files',
    () async {
      final entry = _entry('a', 'a');
      final catalog = _FailingCatalog([entry]);
      Future<BatchCoverCropResult> run() => cropPublicationCovers(
        catalog: catalog,
        entries: [entry],
        preset: CoverCropPreset.leftHalf,
        applicationSupport: temporary,
        loadOriginal: (_) async => _spread(),
      );
      final failed = await run();
      expect(failed.saved, 0);
      expect(failed.failed, 1);
      expect(temporary.listSync(recursive: true).whereType<File>(), isEmpty);
      final image = await decodeCoverCropPreview(_spread());
      final existing = await saveCoverCrop(
        image,
        const Rect.fromLTWH(0, 0, .5, 1),
        temporary,
      );
      image.dispose();
      final bytes = await File.fromUri(existing).readAsBytes();
      expect((await run()).failed, 1);
      expect(await File.fromUri(existing).readAsBytes(), bytes);
      expect(
        catalog.browseDocument(entry.document.id)!.publication.coverUri,
        isNull,
      );
    },
  );

  test(
    'pending source reads honor cancellation and concurrent cover edits',
    () async {
      final entry = _entry('a', 'a');
      final catalog = MemoryLibraryCatalog([entry]);
      var stop = false;
      final pending = Completer<Uint8List>();
      final running = cropPublicationCovers(
        catalog: catalog,
        entries: [entry],
        preset: CoverCropPreset.rightHalf,
        applicationSupport: temporary,
        loadOriginal: (_) => pending.future,
        isCancelled: () => stop,
      );
      stop = true;
      pending.complete(_spread());
      expect((await running).remaining, 1);
      expect(temporary.listSync(recursive: true), isEmpty);
      final replacement = Uri.file('${temporary.path}/replacement.png');
      final result = await cropPublicationCovers(
        catalog: catalog,
        entries: [entry],
        preset: CoverCropPreset.square,
        applicationSupport: temporary,
        loadOriginal: (_) async {
          catalog.savePublicationCover(entry.publication.id, replacement);
          return _spread();
        },
      );
      expect(result.failed, 1);
      expect(result.failures.single.message, contains('已在其他位置修改'));
      expect(
        catalog.browseDocument(entry.document.id)!.publication.coverUri,
        replacement,
      );
      expect(temporary.listSync(recursive: true), isEmpty);
    },
  );

  test(
    'remote bulk reads avoid full downloads and allow explicit custom covers',
    () async {
      var opens = 0;
      var closes = 0;
      final source = _spread();
      final cache = CoverCache(
        directory: '${temporary.path}/cache',
        openDocument: (id) async {
          opens++;
          return _CoverDocument(id, source, () => closes++);
        },
      );
      addTearDown(cache.dispose);
      final custom = await File(
        '${temporary.path}/custom.png',
      ).writeAsBytes(source);
      for (final format in [DocumentFormat.pdf, DocumentFormat.mobi]) {
        final entry = _entry(
          'remote',
          'remote',
          format: format,
          remote: true,
          cover: custom.uri,
        );
        expect(
          () => readBatchCoverCropSource(cache, entry),
          throwsFormatException,
        );
        expect(
          () => readBatchCoverCropSource(
            cache,
            entry,
            preferCachedThumbnail: false,
          ),
          throwsFormatException,
        );
        expect(
          await readBatchCoverCropSource(cache, entry, useCurrentCover: true),
          source,
        );
        expect(opens, 0);
      }
      final remote = _entry('range', 'range', remote: true);
      expect(await readBatchCoverCropSource(cache, remote), source);
      expect(opens, 1);
      expect(closes, 1);
      final local = _entry('local', 'range');
      expect(
        batchCoverEntries(
          [remote, local],
          availableLocalDocuments: {local.document.id},
        ).single.document.id,
        local.document.id,
      );
    },
  );

  test(
    'batch covers reuse a cached thumbnail instead of reopening the comic',
    () async {
      var opens = 0;
      final source = _spread();
      final cache = CoverCache(
        directory: '${temporary.path}/cache',
        openDocument: (id) async {
          opens++;
          return _CoverDocument(id, source, () {});
        },
      );
      addTearDown(cache.dispose);
      final entry = _entry('cached', 'cached');
      expect(
        await cache.load(entry.document, priority: CoverPriority.foreground),
        isNotNull,
      );
      expect(opens, 1);
      expect(await readBatchCoverCropSource(cache, entry), isNotEmpty);
      expect(opens, 1);
      expect(
        await readBatchCoverCropSource(
          cache,
          entry,
          preferCachedThumbnail: false,
        ),
        source,
      );
      expect(opens, 2);
    },
  );

  testWidgets(
    'narrow batch dialog previews rules and saves explicit current cover',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final custom = await tester.runAsync(
        () => File('${temporary.path}/custom.png').writeAsBytes(_spread()),
      );
      final entry = _entry('a', 'a', cover: custom!.uri);
      final catalog = MemoryLibraryCatalog([entry]);
      var opens = 0;
      var closes = 0;
      final cache = CoverCache(
        directory: '${temporary.path}/cache',
        openDocument: (id) async {
          opens++;
          return _CoverDocument(id, _spread(), () => closes++);
        },
      );
      addTearDown(cache.dispose);
      BatchCoverCropResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showBatchCoverCropDialog(
                    context,
                    catalog: catalog,
                    covers: cache,
                    entries: [entry],
                    applicationSupport: temporary,
                  );
                },
                child: const Text('裁剪'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('裁剪'));
      await _settle(tester);
      expect(opens, 1);
      expect(closes, 1);
      await tester.ensureVisible(find.text('当前封面'));
      await tester.tap(find.text('当前封面'));
      await _settle(tester);
      expect(opens, 1);

      final standard = find.byKey(
        const ValueKey('batch-cover-standardCoverFrame'),
      );
      await tester.ensureVisible(standard);
      await tester.tap(standard);
      await _settle(tester);
      final frame = find.byKey(const ValueKey('cover-crop-selection'));
      await tester.ensureVisible(frame);
      final beforeDrag = tester.getCenter(frame);
      await tester.drag(frame, const Offset(44, 0));
      await tester.pump();
      expect(tester.getCenter(frame).dx, greaterThan(beforeDrag.dx));
      expect(
        catalog.browseDocument(entry.document.id)!.publication.coverUri,
        custom.uri,
      );

      final left = find.byKey(const ValueKey('batch-cover-leftHalf'));
      await tester.ensureVisible(left);
      await tester.tap(left);
      await _settle(tester);
      final apply = find.byKey(const ValueKey('batch-cover-apply'));
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await _settle(tester, complete: () => result != null);
      expect(result!.saved, 1);
      expect(opens, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

LibraryEntry _entry(
  String document,
  String publication, {
  DocumentFormat format = DocumentFormat.cbz,
  bool remote = false,
  Uri? cover,
}) => LibraryEntry(
  series: Series(id: const SeriesId('series'), title: '测试系列'),
  publication: Publication(
    id: PublicationId(publication),
    seriesId: const SeriesId('series'),
    title: publication,
    coverUri: cover,
  ),
  document: Document(id: DocumentId(document), format: format, pageCount: 1),
  replica: remote
      ? DocumentReplica(
          id: DocumentReplicaId(document),
          documentId: DocumentId(document),
          sourceId: const SourceId('remote'),
          locator: SourceLocator(document),
          kind: DocumentReplicaKind.remote,
        )
      : null,
);

Uint8List _spread() {
  final image = img.Image(width: 300, height: 200);
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: 149,
    y2: 199,
    color: img.ColorRgb8(255, 0, 0),
  );
  img.fillRect(
    image,
    x1: 150,
    y1: 0,
    x2: 299,
    y2: 199,
    color: img.ColorRgb8(0, 0, 255),
  );
  return Uint8List.fromList(img.encodePng(image));
}

class _FailingCatalog extends MemoryLibraryCatalog {
  _FailingCatalog(super.entries);

  @override
  void savePublicationCover(PublicationId id, Uri? coverUri) =>
      throw StateError('save failed');
}

class _CoverDocument extends ComicDocument {
  _CoverDocument(this.id, this.bytes, this.onClose);
  @override
  final DocumentId id;
  final Uint8List bytes;
  final void Function() onClose;
  @override
  String get fingerprint => 'cover';
  @override
  int get pageCount => 1;
  @override
  List<ComicPage> get pages => const [];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  Future<Uint8List> readPage(int index) async => bytes;
  @override
  void close() => onClose();
}

Future<void> _settle(WidgetTester tester, {bool Function()? complete}) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        (complete?.call() ?? true)) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Image work did not finish');
}
