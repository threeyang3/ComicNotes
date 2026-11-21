import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/landscape_cover_matte.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File source;
  late Document record;
  var opens = 0;
  Future<ComicDocument> open(DocumentId id) async {
    opens++;
    return CbzDocument.open(source.path, id: id);
  }

  CoverCache cache() =>
      CoverCache(directory: '${root.path}/covers', openDocument: open);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-cover-');
    source = await File(
      '${root.path}/comic.cbz',
    ).writeAsBytes(remoteArchive(count: 2));
    record = Document(
      id: const DocumentId('opaque/book/id'),
      format: DocumentFormat.cbz,
      pageCount: 2,
      fingerprint: 'edition-1',
    );
    opens = 0;
  });
  tearDown(() async => root.delete(recursive: true));

  for (final (width, height, thumbnailWidth, thumbnailHeight) in [
    (100, 10000, 7, 660),
    (1800, 100, 440, 24),
    (800, 1200, 440, 660),
    (24, 32, 24, 32),
  ]) {
    test('bounds $width x $height covers without upscaling', () async {
      final archive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'cover.png',
            img.encodePng(img.Image(width: width, height: height)),
          ),
        );
      await source.writeAsBytes(ZipEncoder().encode(archive));
      final covers = cache();
      addTearDown(covers.dispose);
      final file = (await covers.load(record))!;
      final thumbnail = img.decodePng(await file.readAsBytes())!;
      expect(
        [thumbnail.width, thumbnail.height],
        [thumbnailWidth, thumbnailHeight],
      );
      expect(opens, 1);
    });
  }

  test(
    'a versioned remote PDF cover fits in an atomic cache filename',
    () async {
      final covers = cache();
      addTearDown(covers.dispose);
      final fingerprint = 'pdf-range-v1:${'a' * 64}:${'b' * 64}';
      final document = Document(
        id: const DocumentId('f7172bcf-287c-4c86-ba3c-cdb0ee5ef5ef'),
        format: DocumentFormat.pdf,
        pageCount: 2,
        fingerprint: fingerprint,
      );
      final artwork = img.encodePng(img.Image(width: 30, height: 40));
      final file = await covers.storePrepared(
        document,
        artwork,
        expectedGeneration: covers.generation,
      );
      expect(file, isNotNull);
      expect(file!.uri.pathSegments.last.length, lessThan(100));
      expect(await file.exists(), isTrue);
      expect((await covers.load(document, cachedOnly: true))?.path, file.path);
      expect(opens, 0);
    },
  );

  test('catalog cover misses never prepare or open the comic body', () async {
    var preparations = 0;
    final covers = CoverCache(
      directory: '${root.path}/covers',
      openDocument: open,
      prepareDocument: (id) async {
        preparations++;
        return record;
      },
    );
    addTearDown(covers.dispose);
    for (final document in [
      Document(
        id: const DocumentId('opds-promoted-file'),
        format: DocumentFormat.cbz,
        pageCount: 2,
        fingerprint: 'file-observation-1',
      ),
      Document(
        id: const DocumentId('opds-unprepared-file'),
        format: DocumentFormat.cbz,
        pageCount: 0,
      ),
      Document(
        id: const DocumentId('typed-remote-pages'),
        format: DocumentFormat.remotePages,
        pageCount: 2,
        fingerprint: 'page-observation-1',
      ),
    ]) {
      final request = covers.request(
        document,
        priority: CoverPriority.foreground,
      );
      try {
        expect(
          await Future.wait([
            covers.load(document, priority: CoverPriority.foreground),
            request.future,
          ]),
          [null, null],
        );
      } finally {
        request.dispose();
      }
    }
    expect(preparations, 0);
    expect(opens, 0);
  });

  test(
    'catalog covers keep their existing local thumbnails readable',
    () async {
      final document = Document(
        id: const DocumentId('opds-cached-file'),
        format: DocumentFormat.cbz,
        pageCount: 2,
        fingerprint: 'file-observation-1',
      );
      final first = cache();
      final thumbnail = await first.storePrepared(
        document,
        img.encodePng(img.Image(width: 30, height: 40)),
        expectedGeneration: first.generation,
      );
      expect(thumbnail, isNotNull);
      await first.dispose();
      final restarted = cache();
      addTearDown(restarted.dispose);
      restarted.setSourceWorkPaused(true);
      final request = restarted.request(document);
      try {
        final files = await Future.wait([
          restarted.load(document, priority: CoverPriority.foreground),
          restarted.load(document, cachedOnly: true),
          request.future,
        ]);
        expect(files.map((file) => file?.path), [
          thumbnail!.path,
          thumbnail.path,
          thumbnail.path,
        ]);
        expect(opens, 0);
      } finally {
        request.dispose();
      }
    },
  );

  test('oversized cached covers are bounded locally while offline', () async {
    final first = cache();
    final file = (await first.load(record))!;
    first.dispose();
    // Previous versions only constrained width, leaving long strips very tall.
    await file.writeAsBytes(img.encodePng(img.Image(width: 44, height: 4400)));
    await source.rename('${source.path}.offline');
    final restarted = cache();
    addTearDown(restarted.dispose);
    final cached = await Future.wait([
      restarted.load(record, cachedOnly: true),
      restarted.load(record),
    ]);
    expect(cached.map((value) => value?.path), [file.path, file.path]);
    final thumbnail = img.decodePng(await file.readAsBytes())!;
    expect([thumbnail.width, thumbnail.height], [7, 660]);
    expect(opens, 1);
    expect(File('${file.path}.part').existsSync(), isFalse);
  });

  for (final seriesCover in [true, false]) {
    testWidgets(
      'cover decodes to physical display size and remains sharp after resize (seriesCover=$seriesCover)',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1000);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        late CoverCache covers;
        late File file;
        await tester.runAsync(() async {
          covers = cache();
          addTearDown(covers.dispose);
          if (!seriesCover) {
            final archive = Archive()
              ..addFile(
                ArchiveFile.bytes(
                  'cover.png',
                  img.encodePng(img.Image(width: 640, height: 640)),
                ),
              );
            await source.writeAsBytes(ZipEncoder().encode(archive));
          }
          file = seriesCover
              ? await File('${root.path}/online-cover.png').writeAsBytes(
                  img.encodePng(img.Image(width: 1600, height: 2400)),
                )
              : (await covers.load(record))!;
        });
        for (final width in [52.0, 164.0]) {
          await tester.runAsync(() async {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: width,
                      height: width * 1.5,
                      child: ComicCover(
                        document: record,
                        title: '测试封面',
                        cache: covers,
                        seriesCover: seriesCover ? file.uri : null,
                        centerLandscapeInFrame: true,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await _waitForImageWidget(tester);
            final image = find.byType(Image);
            await precacheImage(
              tester.widget<Image>(image).image,
              tester.element(image),
            );
          });
          await tester.pumpAndSettle();
          final renderImage = tester.renderObject<RenderImage>(
            find.byType(RawImage),
          );
          final image = renderImage.image!;
          // Nearby window sizes share a decode bucket; never undersample the
          // slot or allocate more than one bucket of additional pixels.
          expect(
            image.width,
            inInclusiveRange((width * 2).round(), (width * 2).round() + 63),
          );
          expect(
            image.height,
            inInclusiveRange(
              seriesCover ? (width * 3).round() : (width * 2).round(),
              (seriesCover ? (width * 3).round() : (width * 2).round()) + 63,
            ),
          );
          expect(renderImage.fit, BoxFit.contain);
          expect(
            renderImage.alignment,
            seriesCover ? Alignment.center : Alignment.bottomCenter,
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a mounted cover finishes loading when the window returns', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final covers = cache();
      addTearDown(covers.dispose);
      covers.setWindowHidden(true);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 100,
              height: 150,
              child: ComicCover(
                document: record,
                title: '测试封面',
                cache: covers,
                centerInFrame: true,
              ),
            ),
          ),
        ),
      );

      final pending = covers.load(record);
      var completed = false;
      unawaited(pending.then<void>((_) => completed = true));
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      expect(opens, 0);
      expect(find.byType(CNPosterPlaceholder), findsOneWidget);

      covers.setWindowHidden(false);
      expect(await pending, isNotNull);
    });

    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(opens, 1);
  });

  testWidgets('switching documents clears the previous cover while loading', (
    tester,
  ) async {
    final next = Document(
      id: const DocumentId('next'),
      format: DocumentFormat.cbz,
      pageCount: 2,
    );
    late Completer<void> allowNext;
    late CoverCache covers;
    await tester.runAsync(() async {
      allowNext = Completer<void>();
      covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: (id) async {
          if (id == next.id) await allowNext.future;
          return open(id);
        },
      );
      addTearDown(covers.dispose);
      expect(await covers.load(record), isNotNull);
    });

    Widget preview(Document document) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 100,
          height: 150,
          child: ComicCover(
            document: document,
            title: document.id.value,
            cache: covers,
            centerInFrame: true,
          ),
        ),
      ),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(preview(record));
      await tester.pump();
      final image = find.byType(Image);
      await precacheImage(
        tester.widget<Image>(image).image,
        tester.element(image),
      );
    });
    await tester.pumpAndSettle();
    expect(
      tester.renderObject<RenderImage>(find.byType(RawImage)).image,
      isNotNull,
    );

    await tester.runAsync(() async {
      try {
        await tester.pumpWidget(preview(next));
        expect(find.byType(Image), findsNothing);
        expect(find.byType(CNPosterPlaceholder), findsOneWidget);
      } finally {
        allowNext.complete();
        expect(await covers.load(next), isNotNull);
      }
    });
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
  });

  for (final customCover in [true, false]) {
    testWidgets(
      'landscape matte extends each edge without tinting the cover (custom=$customCover)',
      (tester) async {
        const frameKey = ValueKey('landscape frame');
        late CoverCache covers;
        late File file;
        await tester.runAsync(() async {
          covers = cache();
          addTearDown(covers.dispose);
          final cover = img.Image(width: 320, height: 160);
          img.fill(cover, color: img.ColorRgb8(0, 255, 0));
          img.fillRect(
            cover,
            x1: 0,
            y1: 0,
            x2: 319,
            y2: 39,
            color: img.ColorRgb8(255, 0, 0),
          );
          img.fillRect(
            cover,
            x1: 0,
            y1: 120,
            x2: 319,
            y2: 159,
            color: img.ColorRgb8(0, 0, 255),
          );
          final bytes = img.encodePng(cover);
          if (customCover) {
            file = await File('${root.path}/landscape.png').writeAsBytes(bytes);
          } else {
            final archive = Archive()
              ..addFile(ArchiveFile.bytes('cover.png', bytes));
            await source.writeAsBytes(ZipEncoder().encode(archive));
            file = (await covers.load(record))!;
          }
        });

        for (final (theme, width) in [
          (CNTheme.light(), 120.0),
          (CNTheme.dark(), 80.0),
        ]) {
          final slot = Size(width, width * 1.5);
          await tester.runAsync(() async {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: Center(
                    child: SizedBox.fromSize(
                      size: slot,
                      child: RepaintBoundary(
                        key: frameKey,
                        child: ComicCover(
                          document: record,
                          title: '横向封面',
                          cache: covers,
                          seriesCover: customCover ? file.uri : null,
                          centerLandscapeInFrame: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await _waitForImageWidget(tester);
            final image = find.byType(Image);
            await precacheImage(
              tester.widget<Image>(image).image,
              tester.element(image),
            );
          });
          await tester.pumpAndSettle();

          final rawImage = find.byType(RawImage);
          final artwork = tester.renderObject<RenderImage>(rawImage);
          final decoded = artwork.image!;
          final source = Size(
            decoded.width.toDouble(),
            decoded.height.toDouble(),
          );
          expect(artwork.size, slot);
          final fit = applyBoxFit(artwork.fit!, source, slot);
          expect(fit.source, source);
          expect(fit.destination, Size(width, width / 2));
          expect(artwork.alignment, Alignment.center);

          final matte = find.descendant(
            of: find.byKey(frameKey),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.painter is LandscapeCoverMatte,
            ),
          );
          await tester.runAsync(() async {
            // Color readback completes asynchronously after the cover decodes.
            for (
              var tries = 0;
              tries < 100 && matte.evaluate().isEmpty;
              tries++
            ) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump();
            }
            expect(matte, findsOneWidget);
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(frameKey),
            );
            final frame = await boundary.toImage();
            try {
              final pixels = (await frame.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final centerX = frame.width ~/ 2;
              Color pixelAt(int y) {
                final index = (y * frame.width + centerX) * 4;
                return Color.fromARGB(
                  pixels.getUint8(index + 3),
                  pixels.getUint8(index),
                  pixels.getUint8(index + 1),
                  pixels.getUint8(index + 2),
                );
              }

              final bandHeight = (width / 2).round();
              final topNear = pixelAt(bandHeight - 3);
              final bottomNear = pixelAt(frame.height - bandHeight + 2);
              final topFar = pixelAt(2);
              final bottomFar = pixelAt(frame.height - 3);
              expect(topNear.r - topNear.b, greaterThan(.1));
              expect(bottomNear.b - bottomNear.r, greaterThan(.1));
              expect(topFar.r - topFar.b, lessThan(topNear.r - topNear.b));
              expect(
                bottomFar.b - bottomFar.r,
                lessThan(bottomNear.b - bottomNear.r),
              );
              expect(pixelAt(frame.height ~/ 2), const Color(0xff00ff00));
            } finally {
              frame.dispose();
            }
          });
        }

        expect(opens, customCover ? 0 : 1);
        // Removing the last visible image after eviction can dispose the
        // stream before the matte widget's own disposal runs.
        tester.binding.imageCache.clear();
        tester.binding.imageCache.clearLiveImages();
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'landscape page fills the detail width and centers in its thumbnail',
    (tester) async {
      const detailKey = ValueKey('detail-cover');
      const thumbnailKey = ValueKey('volume-cover');
      await tester.runAsync(() async {
        final covers = cache();
        addTearDown(covers.dispose);
        final archive = Archive()
          ..addFile(
            ArchiveFile.bytes(
              'cover.png',
              img.encodePng(img.Image(width: 320, height: 160)),
            ),
          );
        await source.writeAsBytes(ZipEncoder().encode(archive));
        expect(await covers.load(record), isNotNull);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 160,
                    child: ComicCover(
                      key: detailKey,
                      document: record,
                      title: '横向封面',
                      cache: covers,
                      adaptiveHeight: true,
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    height: 60,
                    child: ComicCover(
                      key: thumbnailKey,
                      document: record,
                      title: '卷册缩略图',
                      cache: covers,
                      centerInFrame: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        for (final key in [detailKey, thumbnailKey]) {
          final image = find.descendant(
            of: find.byKey(key),
            matching: find.byType(Image),
          );
          await precacheImage(
            tester.widget<Image>(image).image,
            tester.element(image),
          );
        }
      });
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(detailKey)), const Size(160, 80));
      expect(tester.getSize(find.byKey(thumbnailKey)), const Size(40, 60));
      final thumbnail = tester.renderObject<RenderImage>(
        find.descendant(
          of: find.byKey(thumbnailKey),
          matching: find.byType(RawImage),
        ),
      );
      expect(thumbnail.fit, BoxFit.contain);
      expect(thumbnail.alignment, Alignment.center);
      expect(opens, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'existing book gets a real thumbnail; concurrent and restarted reads reuse disk',
    () async {
      final first = cache();
      final results = await Future.wait([
        first.load(record),
        first.load(record),
      ]);
      expect(opens, 1);
      expect(results[0]!.path, results[1]!.path);
      final thumbnail = img.decodePng(await results.first!.readAsBytes())!;
      expect(thumbnail.width, 256);
      first.dispose();
      // Source can be offline after restart and the cover remains available.
      await source.rename('${source.path}.offline');
      final second = cache();
      expect((await second.load(record))!.path, results.first!.path);
      expect(opens, 1);
      second.dispose();
    },
  );

  test(
    'corrupt cache is repaired and new edition receives a different thumbnail',
    () async {
      final first = cache();
      final image = (await first.load(record))!;
      first.dispose();
      await image.writeAsBytes([1, 2, 3]);
      final second = cache();
      expect(await second.load(record), isNotNull);
      expect(img.decodePng(await image.readAsBytes()), isNotNull);
      final changed = Document(
        id: record.id,
        format: record.format,
        pageCount: 2,
        fingerprint: 'edition-2',
      );
      expect((await second.load(changed))!.path, isNot(image.path));
      expect(opens, 3);
      second.dispose();
    },
  );

  test('cache-only covers never open or repair a comic', () async {
    final covers = cache();
    addTearDown(covers.dispose);
    expect(await covers.load(record, cachedOnly: true), isNull);
    expect(opens, 0);

    final cached = (await covers.load(record))!;
    expect(opens, 1);
    expect((await covers.load(record, cachedOnly: true))?.path, cached.path);

    const broken = [1, 2, 3];
    await cached.writeAsBytes(broken);
    expect(await covers.load(record, cachedOnly: true), isNull);
    expect(await cached.readAsBytes(), broken);
    expect(opens, 1);
  });

  test(
    'repeated cache-only probes reuse validation until the local file changes',
    () async {
      final writer = cache();
      final file = (await writer.load(record))!;
      await writer.dispose();
      final original = await file.readAsBytes();
      final covers = cache();
      addTearDown(covers.dispose);
      var reads = 0;
      await IOOverrides.runWithIOOverrides(() async {
        for (var index = 0; index < 5; index++) {
          expect(
            (await covers.load(record, cachedOnly: true))?.path,
            file.path,
          );
        }
        expect(reads, 1);
        // Preserve length so size alone cannot disguise changed contents.
        await file.writeAsBytes(Uint8List(original.length));
        await file.setLastModified(DateTime.utc(2001));
        expect(await covers.load(record, cachedOnly: true), isNull);
        expect(reads, 2);
        await file.writeAsBytes(original);
        expect((await covers.load(record, cachedOnly: true))?.path, file.path);
        expect(reads, 3);
        await file.delete();
        expect(await covers.load(record, cachedOnly: true), isNull);
        expect(reads, 3);
        await file.writeAsBytes(original);
        expect((await covers.load(record, cachedOnly: true))?.path, file.path);
        expect(reads, 4);
      }, _CoverReadOverrides(file.path, () => reads++));
      expect(opens, 1);
    },
  );

  test(
    'thumbnail validation records evict the oldest at the existing 128 limit',
    () async {
      final writer = cache();
      final artwork = img.encodePng(img.Image(width: 24, height: 32));
      final books = [
        for (var index = 0; index < 129; index++)
          Document(
            id: DocumentId('validation-$index'),
            format: record.format,
            pageCount: 2,
            fingerprint: 'same-revision',
          ),
      ];
      File? first;
      for (final book in books) {
        final stored = await writer.storePrepared(
          book,
          artwork,
          expectedGeneration: writer.generation,
        );
        expect(stored, isNotNull);
        first ??= stored;
      }
      await writer.dispose();
      final covers = cache();
      addTearDown(covers.dispose);
      var reads = 0;
      await IOOverrides.runWithIOOverrides(() async {
        for (final book in books.take(128)) {
          expect(await covers.load(book, cachedOnly: true), isNotNull);
        }
        expect(reads, 1);
        await covers.load(books.first, cachedOnly: true); // Promote the oldest.
        expect(reads, 1);
        await covers.load(books.last, cachedOnly: true);
        await covers.load(books.first, cachedOnly: true);
        expect(reads, 1);
        // Touch the other 128 records, leaving the observed entry oldest.
        for (final book in books.skip(1)) {
          await covers.load(book, cachedOnly: true);
        }
        await covers.load(books.first, cachedOnly: true);
        expect(reads, 2);
      }, _CoverReadOverrides(first!.path, () => reads++));
      expect(opens, 0);
    },
  );

  test(
    'shared thumbnail validation cannot revive across cleanup generations',
    () async {
      final writer = cache();
      final file = (await writer.load(record))!;
      await writer.dispose();
      final activity = _CleanupAfterReadActivity();
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: open,
        cacheActivity: activity,
      );
      addTearDown(covers.dispose);
      final entered = Completer<void>(), resume = Completer<void>();
      var reads = 0;
      await IOOverrides.runWithIOOverrides(
        () async {
          final first = covers.load(record, cachedOnly: true);
          await entered.future;
          final second = covers.load(record, cachedOnly: true);
          final request = covers.request(record, cachedOnly: true);
          expect(activity.beginCleanup(), isNull);
          activity.cleanupOnRelease = true;
          resume.complete();
          try {
            final files = await Future.wait([first, second, request.future]);
            expect(
              files.map((result) => result?.path),
              everyElement(file.path),
            );
            expect(reads, 1);
            expect(activity.generation, 1);
            // Cleanup advanced after the final lease released, before the old
            // asynchronous result reached its caller. The unchanged path still
            // needs a new validation under the new generation.
            expect(
              (await covers.load(record, cachedOnly: true))?.path,
              file.path,
            );
            expect(reads, 2);
            await covers.load(record, cachedOnly: true);
            expect(reads, 2);
          } finally {
            request.dispose();
          }
        },
        _CoverReadOverrides(
          file.path,
          () => reads++,
          beforeRead: () async {
            if (reads == 1) {
              entered.complete();
              await resume.future;
            }
          },
        ),
      );
      expect(opens, 1);
    },
  );

  test('disk hits bypass an unrelated blocked source open', () async {
    final first = cache();
    final file = (await first.load(record))!;
    first.dispose();
    final entered = Completer<void>(), release = Completer<void>();
    final requested = <DocumentId>[];
    final covers = CoverCache(
      directory: '${root.path}/covers',
      openDocument: (id) async {
        requested.add(id);
        entered.complete();
        await release.future;
        return open(id);
      },
    );
    addTearDown(covers.dispose);
    final slow = covers.load(
      Document(
        id: const DocumentId('slow-book'),
        format: record.format,
        pageCount: 2,
      ),
    );
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      final cached = await covers
          .load(record)
          .timeout(const Duration(seconds: 5));
      expect(cached?.path, file.path);
      expect(requested, [const DocumentId('slow-book')]);
      expect(opens, 1); // Only the initial cache creation has read a source.
    } finally {
      release.complete();
      await slow;
    }
  });

  test('reading pauses source extraction while cached covers pass', () async {
    final initial = cache();
    final thumbnail = (await initial.load(record))!;
    await initial.dispose();
    final covers = cache();
    addTearDown(covers.dispose);
    covers.setSourceWorkPaused(true);
    final next = Document(
      id: const DocumentId('queued-while-reading'),
      format: record.format,
      pageCount: 2,
    );
    final request = covers.request(next);
    var completed = false;
    unawaited(request.future.then((_) => completed = true));
    expect((await covers.load(record))?.path, thumbnail.path);
    await covers.load(next, cachedOnly: true);
    expect(completed, isFalse);
    expect(opens, 1);
    covers.setSourceWorkPaused(false);
    expect(await request.future, isNotNull);
    expect(opens, 2);
    request.dispose();
  });

  test(
    'disposing a reader-paused queue does not open a source or hang',
    () async {
      final covers = cache();
      covers.setSourceWorkPaused(true);
      final request = covers.request(record);
      await covers.load(record, cachedOnly: true);
      await covers.dispose();
      expect(await request.future, isNull);
      expect(opens, 0);
      request.dispose();
    },
  );

  test(
    'a detail request promotes a queued thumbnail without duplicating it',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      final requested = <DocumentId>[];
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: (id) async {
          requested.add(id);
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
          return open(id);
        },
      );
      addTearDown(covers.dispose);
      final active = covers.load(record);
      await entered.future.timeout(const Duration(seconds: 5));
      final books = [
        for (var i = 0; i < 12; i++)
          Document(
            id: DocumentId('queued-$i'),
            format: record.format,
            pageCount: 2,
          ),
      ];
      final queued = books.map(covers.load).toList();
      try {
        // Join the cache probes while the source worker remains blocked.
        await Future.wait(
          books.map((book) => covers.load(book, cachedOnly: true)),
        );
        await Future<void>.delayed(Duration.zero);
        final foreground = covers.load(
          books.last,
          priority: CoverPriority.foreground,
        );
        expect(foreground, same(queued.last));
      } finally {
        release.complete();
        await Future.wait([active, ...queued]);
      }
      expect(requested[1], books.last.id);
      expect(requested.toSet(), {record.id, ...books.map((book) => book.id)});
      expect(opens, 13);
    },
  );

  test('releasing the last cover view withdraws queued source work', () async {
    final entered = Completer<void>(), release = Completer<void>();
    final requested = <DocumentId>[];
    final covers = CoverCache(
      directory: '${root.path}/covers',
      openDocument: (id) async {
        requested.add(id);
        if (!entered.isCompleted) {
          entered.complete();
          await release.future;
        }
        return open(id);
      },
    );
    addTearDown(covers.dispose);
    final active = covers.load(record);
    await entered.future;
    final next = Document(
      id: const DocumentId('scrolled-away'),
      format: record.format,
      pageCount: 2,
    );
    final abandoned = covers.request(next);
    try {
      await covers.load(next, cachedOnly: true);
      abandoned.dispose();
      abandoned.dispose();
      expect(await abandoned.future, isNull);
    } finally {
      release.complete();
      await active;
      await covers.dispose();
    }
    expect(requested, [record.id]);
    expect(opens, 1);
  });

  for (final persistent in [false, true]) {
    test(
      'one released view preserves shared demand (persistent=$persistent)',
      () async {
        final covers = cache();
        addTearDown(covers.dispose);
        covers.setWindowHidden(true);
        final first = covers.request(record);
        final second = persistent ? null : covers.request(record);
        final retained = second?.future ?? covers.load(record);
        expect(retained, same(first.future));
        first.dispose();
        covers.setWindowHidden(false);
        expect(await retained, isNotNull);
        second?.dispose();
        expect(opens, 1);
      },
    );
  }

  test(
    'leaving a detail removes its priority without cancelling a grid cover',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      final requested = <DocumentId>[];
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: (id) async {
          requested.add(id);
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
          return open(id);
        },
      );
      addTearDown(covers.dispose);
      final active = covers.load(record);
      await entered.future;
      final books = [
        for (final name in ['first-visible', 'former-detail'])
          Document(id: DocumentId(name), format: record.format, pageCount: 2),
      ];
      final first = covers.request(books.first);
      // Complete the first disk probe before queuing the second cover.
      await covers.load(books.first, cachedOnly: true);
      final second = covers.request(books.last);
      await covers.load(books.last, cachedOnly: true);
      final detail = covers.request(
        books.last,
        priority: CoverPriority.foreground,
      );
      expect(detail.future, same(second.future));
      detail.dispose();
      try {
        release.complete();
        expect(await active, isNotNull);
        expect(await first.future, isNotNull);
        expect(await second.future, isNotNull);
        expect(requested, [record.id, books.first.id, books.last.id]);
      } finally {
        if (!release.isCompleted) release.complete();
        first.dispose();
        second.dispose();
        await covers.dispose();
      }
    },
  );

  test(
    'abandoning an in-flight open skips page read and awaits source close',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      var reads = 0, closes = 0;
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: (id) async {
          entered.complete();
          await release.future;
          return _ObservedCoverDocument(
            await open(id),
            onRead: () => reads++,
            onClose: () => closes++,
          );
        },
      );
      addTearDown(covers.dispose);
      final request = covers.request(record);
      await entered.future;
      request.dispose();
      expect(await request.future, isNull);
      var finished = false;
      final disposal = covers.dispose().then((_) => finished = true);
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      release.complete();
      await disposal;
      expect(reads, 0);
      expect(closes, 1);
      expect(Directory('${root.path}/covers').existsSync(), isFalse);
    },
  );

  testWidgets('removing a cover widget releases its queued extraction', (
    tester,
  ) async {
    final covers = cache();
    addTearDown(covers.dispose);
    covers.setWindowHidden(true);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 100,
          height: 150,
          child: ComicCover(document: record, title: '离开书架', cache: covers),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      covers.setWindowHidden(false);
      await covers.dispose();
    });
    expect(opens, 0);
    expect(tester.takeException(), isNull);
  });

  test(
    'a removed disk thumbnail can reload in the same cache instance',
    () async {
      final covers = cache();
      addTearDown(covers.dispose);
      final first = (await covers.load(record))!;
      await first.delete();
      expect(await covers.load(record, cachedOnly: true), isNull);
      final second = (await covers.load(record))!;
      expect(second.path, first.path);
      expect(await second.exists(), isTrue);
      expect(opens, 2);
    },
  );

  test('warm cover results evict the oldest after 128 entries', () async {
    final covers = cache();
    addTearDown(covers.dispose);
    final first = (await covers.load(record))!;
    for (var i = 0; i < 128; i++) {
      final book = Document(
        id: DocumentId('warm-$i'),
        format: record.format,
        pageCount: 2,
      );
      expect(await covers.load(book), isNotNull);
    }
    expect(opens, 129);
    // This lookup must probe disk again after LRU eviction, rather than return
    // the original completed result forever. It then repairs the missing file.
    await first.delete();
    expect(await (await covers.load(record))!.exists(), isTrue);
    expect(opens, 130);
  });

  test(
    'pending detail preparations are bounded and abandoned on disposal',
    () async {
      final pending = Document(
        id: record.id,
        format: record.format,
        pageCount: 0,
      );
      final entered = Completer<void>(), release = Completer<void>();
      final prepared = <DocumentId>[];
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: open,
        prepareDocument: (id) async {
          prepared.add(id);
          entered.complete();
          await release.future;
          return record;
        },
      );
      addTearDown(covers.dispose);
      expect(await covers.load(pending), isNull);
      expect(
        await covers.load(
          pending,
          cachedOnly: true,
          priority: CoverPriority.foreground,
        ),
        isNull,
      );
      expect(prepared, isEmpty);
      final loading = covers.load(pending, priority: CoverPriority.foreground);
      await entered.future;
      final next = covers.load(
        Document(
          id: const DocumentId('second-detail'),
          format: record.format,
          pageCount: 0,
        ),
        priority: CoverPriority.foreground,
      );
      expect(prepared, [record.id]);
      covers.dispose();
      release.complete();
      expect(await loading, isNull);
      expect(await next, isNull);
      expect(prepared, [record.id]);
      expect(opens, 0);
    },
  );

  test('cache cleanup invalidates bytes from an older preparation', () async {
    final activity = DiskCacheActivity();
    final covers = CoverCache(
      directory: '${root.path}/covers',
      openDocument: open,
      cacheActivity: activity,
    );
    addTearDown(covers.dispose);
    final before = covers.generation;
    activity.beginCleanup()!();
    expect(
      await covers.storePrepared(
        record,
        img.encodePng(img.Image(width: 24, height: 32)),
        expectedGeneration: before,
      ),
      isNull,
    );
    expect(await covers.load(record, cachedOnly: true), isNull);
    expect(opens, 0);
  });

  testWidgets(
    'a pending detail displays its completed cover before a catalog rebuild',
    (tester) async {
      final pending = Document(
        id: record.id,
        format: record.format,
        pageCount: 0,
      );
      var preparations = 0;
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: open,
        prepareDocument: (_) async {
          preparations++;
          return record;
        },
      );
      addTearDown(covers.dispose);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 100,
              height: 150,
              child: ComicCover(
                document: pending,
                title: '新导入漫画',
                cache: covers,
                priority: CoverPriority.foreground,
              ),
            ),
          ),
        );
        expect(
          await covers.load(pending, priority: CoverPriority.foreground),
          isNotNull,
        );
      });
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('正在准备'), findsNothing);
      expect(preparations, 1);
      expect(opens, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'cleanup skips queued covers and invalidates completed cover loads',
    () async {
      final activity = DiskCacheActivity();
      final entered = Completer<void>();
      final allowOpen = Completer<void>();
      final covers = CoverCache(
        directory: '${root.path}/covers',
        openDocument: (id) async {
          if (!entered.isCompleted) entered.complete();
          await allowOpen.future;
          return open(id);
        },
        cacheActivity: activity,
      );
      addTearDown(covers.dispose);
      final loading = covers.load(record);
      await entered.future;
      try {
        expect(activity.beginCleanup(), isNull);
      } finally {
        allowOpen.complete();
      }
      final thumbnail = (await loading)!;

      final next = Document(
        id: const DocumentId('pending-cover'),
        format: DocumentFormat.cbz,
        pageCount: 2,
      );
      covers.setWindowHidden(true);
      final queued = covers.load(next);
      final finish = activity.beginCleanup()!;
      try {
        await thumbnail.delete();
      } finally {
        finish();
      }
      covers.setWindowHidden(false);
      expect(await queued, isNull);
      expect(opens, 1);
      expect(await covers.load(record, cachedOnly: true), isNull);
      expect((await covers.load(record))!.path, thumbnail.path);
      expect(opens, 2);
    },
  );

  test(
    'unavailable source fails softly and can retry when available',
    () async {
      final first = cache();
      final original = await source.readAsBytes();
      await source.delete();
      expect(await first.load(record), isNull);
      await source.writeAsBytes(original);
      expect(await first.load(record), isNotNull);
      first.dispose();
    },
  );
  test(
    'remote cover reads bounded ranges and restart makes no source calls',
    () async {
      final remote = RemoteFixture(remoteArchive(count: 12));
      Future<ComicDocument> remoteOpen(DocumentId id) async =>
          CbzDocument.openSource(
            await remote.openRandomAccess(candidate.locator),
            id: id,
          );
      final first = CoverCache(
        directory: '${root.path}/remote-covers',
        openDocument: remoteOpen,
      );
      expect(await first.load(record), isNotNull);
      expect(remote.transferred, lessThan(remote.bytes.length ~/ 2));
      expect(remote.closes, 1);
      final reads = remote.reads;
      first.dispose();
      remote.readError = StateError('offline');
      final restarted = CoverCache(
        directory: '${root.path}/remote-covers',
        openDocument: remoteOpen,
      );
      expect(await restarted.load(record), isNotNull);
      expect(remote.reads, reads);
      expect(remote.opens, 1);
      restarted.dispose();
    },
  );
}

final class _CoverReadOverrides extends IOOverrides {
  _CoverReadOverrides(this.target, this.onRead, {this.beforeRead});
  final String target;
  final void Function() onRead;
  final Future<void> Function()? beforeRead;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path == target ? _ObservedCacheFile(file, onRead, beforeRead) : file;
  }
}

class _ObservedCacheFile implements File {
  _ObservedCacheFile(this.inner, this.onRead, this.beforeRead);
  final File inner;
  final void Function() onRead;
  final Future<void> Function()? beforeRead;

  @override
  String get path => inner.path;
  @override
  Future<bool> exists() => inner.exists();
  @override
  Future<FileStat> stat() => inner.stat();
  @override
  Future<Uint8List> readAsBytes() async {
    onRead();
    await beforeRead?.call();
    return inner.readAsBytes();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CleanupAfterReadActivity extends DiskCacheActivity {
  bool cleanupOnRelease = false;

  @override
  Future<void Function()> acquire() async {
    final release = await super.acquire();
    return () {
      release();
      if (cleanupOnRelease) {
        final finish = beginCleanup();
        if (finish != null) {
          cleanupOnRelease = false;
          finish();
        }
      }
    };
  }
}

Future<void> _waitForImageWidget(WidgetTester tester) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await tester.pump();
    if (find.byType(Image).evaluate().isNotEmpty) return;
  }
  fail('Cover file lookup did not finish');
}

class _ObservedCoverDocument extends ComicDocument
    implements ComicPresentation {
  _ObservedCoverDocument(
    this.document, {
    required this.onRead,
    required this.onClose,
  });

  final ComicDocument document;
  final void Function() onRead;
  final void Function() onClose;

  @override
  DocumentId get id => document.id;
  @override
  String get fingerprint => document.fingerprint;
  @override
  List<ComicPage> get pages => document.pages;
  @override
  List<DocumentPage> get documentPages => document.documentPages;
  @override
  bool get rightToLeft => document.prefersRightToLeft;
  @override
  Future<Uint8List> readPage(int index) => document.readPage(index);
  @override
  Future<Uint8List> readCover() {
    onRead();
    return document.coverBytes();
  }

  @override
  Future<void> close() async {
    await document.close();
    onClose();
  }
}
