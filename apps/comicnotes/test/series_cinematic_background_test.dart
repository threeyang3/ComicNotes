import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_background_selection.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _boundaryKey = ValueKey('cinematic-background-capture');

void main() {
  testWidgets('fixed portrait fills the column above its reading controls', (
    tester,
  ) async {
    _viewport(tester, 1);
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-fixed-poster-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await directory.delete(recursive: true);
    });
    final file = (await tester.runAsync(
      () => File('${directory.path}/cover.png').writeAsBytes(_artworkBytes()),
    ))!;
    const controls = ValueKey('fixed-poster-controls');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 310,
            height: 820,
            child: SeriesPosterColumn(
              summary: _summary(cover: file.uri),
              controls: const SizedBox(key: controls, height: 135),
            ),
          ),
        ),
      ),
    );
    await _waitForImages(tester, count: 1);

    final artwork = _foreground();
    final mask = find.byKey(const ValueKey('series-poster-artwork-feather'));
    expect(tester.getSize(artwork), const Size(310, 685));
    expect(tester.getRect(mask), tester.getRect(artwork));
    expect(tester.getSize(find.byKey(controls)), const Size(310, 135));
    expect(
      tester.getTopLeft(find.byKey(controls)).dy,
      tester.getBottomLeft(mask).dy,
    );
    final image = _image(tester, artwork);
    expect(image.fit, BoxFit.cover);
    expect(image.alignment, Alignment.topCenter);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('blurred cover tints the viewport under the poster ($dark)', (
      tester,
    ) async {
      _viewport(tester, 1);
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-blurred-cover-'),
      ))!;
      addTearDown(() async {
        await _unmount(tester);
        await directory.delete(recursive: true);
      });
      final file = (await tester.runAsync(
        () => File('${directory.path}/cover.png').writeAsBytes(_artworkBytes()),
      ))!;
      await tester.pumpWidget(
        _host(
          _summary(cover: file.uri),
          dark: dark,
          posterLayout: true,
          backgroundSelection: const SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.blurredCover,
          ),
        ),
      );
      await _waitForImages(tester);

      final blur = find.byKey(
        const ValueKey('series-blurred-cover-background'),
      );
      expect(blur, findsOneWidget);
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.byKey(const ValueKey('series-poster-ambient-glow')),
        findsNothing,
      );
      expect(_image(tester, blur).image!.width, lessThanOrEqualTo(128));
      expect(_image(tester, _foreground()).fit, BoxFit.contain);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_boundaryKey),
      );
      expect(tester.getSize(blur), boundary.size);
      final canvas = CNPalette.of(tester.element(blur)).canvas;
      await tester.runAsync(() async {
        final picture = await boundary.toImage();
        try {
          final bytes = (await picture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          int distance(double x, double y) => _pixelDistance(
            bytes,
            picture.width,
            (picture.width * x).floor(),
            (picture.height * y).floor(),
            canvas,
          );
          expect(distance(.2, .5), greaterThan(distance(.8, .5)));
          expect(distance(.2, .88), greaterThan(12));
        } finally {
          picture.dispose();
        }
      });

      await tester.pumpWidget(
        _host(
          _summary(cover: file.uri),
          dark: dark,
          posterLayout: true,
          windowGlass: true,
          backgroundSelection: const SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.blurredCover,
          ),
        ),
      );
      await _waitForImages(tester);
      await tester.runAsync(() async {
        final picture = await boundary.toImage();
        try {
          final bytes = (await picture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          final x = (picture.width * .92).floor();
          final y = (picture.height * .88).floor();
          final alpha = bytes[(y * picture.width + x) * 4 + 3];
          // The artwork and washes must leave the native glass visible.
          expect(alpha, inInclusiveRange(80, 125));
        } finally {
          picture.dispose();
        }
      });
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('blurred backdrop never opens a book to fetch its cover', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-blurred-cover-miss-'),
    ))!;
    var opens = 0;
    final covers = CoverCache(
      directory: directory.path,
      openDocument: (_) async {
        opens++;
        throw StateError('The backdrop must stay cache-only');
      },
    );
    addTearDown(() async {
      await _unmount(tester);
      await covers.dispose();
      await directory.delete(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SeriesReadingBackdrop(
          summary: _summary(),
          covers: covers,
          backgroundSelection: const SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.blurredCover,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
    expect(
      tester.widget<ComicCover>(find.byType(ComicCover)).cachedOnly,
      isTrue,
    );
    await tester.runAsync(() async {
      for (var frame = 0; frame < 3; frame++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(opens, 0);
    expect(find.byType(RawImage), findsNothing);
    expect(
      find.byKey(const ValueKey('series-blurred-cover-background')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    for (final ratio in [1.0, 2.0]) {
      testWidgets(
        'cover crop fills the reading viewport with a gradual wash ($dark, DPR $ratio)',
        (tester) async {
          _viewport(tester, ratio);
          final dir = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('manjian-backdrop-'),
          ))!;
          addTearDown(() async {
            await _unmount(tester);
            await dir.delete(recursive: true);
          });
          final file = (await tester.runAsync(
            () => File('${dir.path}/artwork.png').writeAsBytes(_artworkBytes()),
          ))!;
          await tester.pumpWidget(_host(_summary(cover: file.uri), dark: dark));
          await _waitForImages(tester);

          final front = _image(tester, _foreground());
          final back = _image(tester, _background());
          expect(back.image!.isCloneOf(front.image!), isTrue);
          expect(front.fit, BoxFit.contain);
          expect(back.fit, BoxFit.contain);
          expect(front.image!.width, lessThanOrEqualTo(ratio == 1 ? 256 : 448));
          expect(
            front.image!.height,
            lessThanOrEqualTo(ratio == 1 ? 384 : 640),
          );
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.byType(ImageFiltered), findsNothing);

          // Verify actual pixels: the right side shows artwork, the text area
          // remains subdued, and artwork still reaches the bottom behind the content.
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(_boundaryKey),
          );
          final artwork = MatrixUtils.transformRect(
            back.getTransformTo(boundary),
            Offset.zero & back.size,
          );
          expect(artwork.left, closeTo(0, .01));
          expect(artwork.right, closeTo(boundary.size.width, .01));
          expect(artwork.top, lessThan(0));
          expect(artwork.bottom, greaterThan(boundary.size.height));
          // More of the cover is clipped below the header than above it.
          expect(
            artwork.bottom - boundary.size.height,
            greaterThan(-artwork.top),
          );
          await tester.runAsync(() async {
            final picture = await boundary.toImage(pixelRatio: 1);
            try {
              final bytes = (await picture.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!.buffer.asUint8List();
              final canvas = CNPalette.of(
                tester.element(find.byType(SeriesCinematicHero)),
              ).canvas;
              final artworkCenter = _pixelDistance(
                bytes,
                picture.width,
                (picture.width * .92).floor(),
                (picture.height * .45).floor(),
                canvas,
              );
              final textArea = _pixelDistance(
                bytes,
                picture.width,
                (picture.width * .45).floor(),
                (picture.height * .5).floor(),
                canvas,
              );
              final bottom = _pixelDistance(
                bytes,
                picture.width,
                (picture.width * .92).floor(),
                picture.height - 2,
                canvas,
              );
              expect(artworkCenter, greaterThan(40));
              expect(textArea, lessThan(55));
              expect(bottom, inInclusiveRange(13, artworkCenter));
            } finally {
              picture.dispose();
            }
          });
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('a first cover load fills both layers with one source request', (
    tester,
  ) async {
    _viewport(tester, 1);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-backdrop-first-load-'),
    ))!;
    final allowSource = Completer<void>();
    var opens = 0, reads = 0, closes = 0;
    final cache = CoverCache(
      directory: '${dir.path}/covers',
      openDocument: (id) async {
        opens++;
        await allowSource.future;
        return _CoverDocument(
          id,
          _artworkBytes(),
          onRead: () => reads++,
          onClose: () => closes++,
        );
      },
    );
    addTearDown(() async {
      if (!allowSource.isCompleted) allowSource.complete();
      await _unmount(tester);
      await cache.dispose();
      await dir.delete(recursive: true);
    });
    await tester.pumpWidget(_host(_summary(), covers: cache));
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 100 && opens == 0; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
    });
    expect(opens, 1);
    expect(find.byType(RawImage), findsNothing);
    allowSource.complete();
    await _waitForImages(tester);
    expect(opens, 1);
    expect(reads, 1);
    expect(closes, 1);
    expect(
      _image(
        tester,
        _background(),
      ).image!.isCloneOf(_image(tester, _foreground()).image!),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a landscape background is independent of the complete cover', (
    tester,
  ) async {
    _viewport(tester, 2);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-custom-background-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await dir.delete(recursive: true);
    });
    final files = (await tester.runAsync(() async {
      final cover = await File(
        '${dir.path}/cover.png',
      ).writeAsBytes(_artworkBytes());
      final landscape = img.fill(
        img.Image(width: 1600, height: 900),
        color: img.ColorRgb8(220, 150, 70),
      );
      final background = await File(
        '${dir.path}/landscape.png',
      ).writeAsBytes(img.encodePng(landscape));
      return (cover, background);
    }))!;
    final summary = _summary(cover: files.$1.uri);
    await tester.pumpWidget(_host(summary, backgroundUri: files.$2.uri));
    await _waitForImages(tester);
    final front = _image(tester, _foreground());
    final back = _image(tester, _background());
    expect(front.fit, BoxFit.contain);
    expect(back.fit, BoxFit.cover);
    expect(back.size, tester.getSize(_background()));
    expect(front.image!.width / front.image!.height, closeTo(2 / 3, .01));
    expect(back.image!.width / back.image!.height, closeTo(16 / 9, .01));
    expect(back.image!.width, 1024);
    expect(back.image!.height, 576);
    expect(back.image!.isCloneOf(front.image!), isFalse);
    expect(summary.series.coverUri, files.$1.uri);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone artwork is visible above the title and quiets on scroll', (
    tester,
  ) async {
    _viewport(tester, 1);
    tester.view.physicalSize = const Size(375, 700);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-phone-backdrop-'),
    ))!;
    final scroll = ScrollController();
    addTearDown(() async {
      await _unmount(tester);
      scroll.dispose();
      await dir.delete(recursive: true);
    });
    final cover = (await tester.runAsync(
      () => File('${dir.path}/cover.png').writeAsBytes(_artworkBytes()),
    ))!;
    final landscape = (await tester.runAsync(() {
      final art = img.fill(
        img.Image(width: 640, height: 360),
        color: img.ColorRgb8(40, 86, 146),
      );
      return File(
        '${dir.path}/background.png',
      ).writeAsBytes(img.encodePng(art));
    }))!;
    final summary = _summary(cover: cover.uri);
    const opening = 110.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: RepaintBoundary(
            key: _boundaryKey,
            child: SeriesReadingBackdrop(
              summary: summary,
              phone: true,
              backgroundSelection: SeriesBackgroundSelection(
                mode: SeriesBackgroundMode.image,
                uri: landscape.uri,
              ),
              artworkOpening: opening,
              scrollController: scroll,
              child: ListView(
                padding: EdgeInsets.zero,
                controller: scroll,
                children: [
                  const SizedBox(height: opening),
                  SeriesCinematicHero(
                    summary: summary,
                    header: const Text('作品与继续阅读'),
                  ),
                  const SizedBox(height: 900),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await _waitForImages(tester);
    final foreground = _image(tester, _foreground());
    final background = _image(tester, _background());
    final backgroundImage = background.image;
    expect(foreground.fit, BoxFit.contain);
    expect(background.fit, BoxFit.cover);
    expect(tester.getTopLeft(find.text('作品与继续阅读')).dy, greaterThan(opening));

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundaryKey),
    );
    final canvas = CNPalette.of(
      tester.element(find.byType(SeriesCinematicHero)),
    ).canvas;
    Future<List<int>> artworkContrast() async =>
        (await tester.runAsync(() async {
          final picture = await boundary.toImage();
          try {
            final pixels = (await picture.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!.buffer.asUint8List();
            return [
              for (final y in [36, 140])
                _pixelDistance(
                  pixels,
                  picture.width,
                  picture.width - 3,
                  y,
                  canvas,
                ),
            ];
          } finally {
            picture.dispose();
          }
        }))!;

    final before = await artworkContrast();
    expect(before.first, greaterThan(150));
    expect(before.last, lessThan(45));
    scroll.jumpTo(opening + 20);
    await tester.pump();
    final after = await artworkContrast();
    expect(after.first, lessThan(45));
    expect(_image(tester, _background()).image, same(backgroundImage));
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('phone automatic cover blends into the canvas (dark=$dark)', (
      tester,
    ) async {
      _viewport(tester, 3);
      tester.view.physicalSize = const Size(1170, 2100);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-phone-cover-wash-'),
      ))!;
      final scroll = ScrollController();
      addTearDown(() async {
        await _unmount(tester);
        scroll.dispose();
        await dir.delete(recursive: true);
      });
      final cover = (await tester.runAsync(
        () => File('${dir.path}/cover.png').writeAsBytes(_artworkBytes()),
      ))!;
      final summary = _summary(cover: cover.uri);
      const opening = 46.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
            platform: TargetPlatform.iOS,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => RepaintBoundary(
                key: _boundaryKey,
                child: ColoredBox(
                  color: CNPalette.of(context).canvas,
                  child: SeriesReadingBackdrop(
                    summary: summary,
                    phone: true,
                    artworkOpening: opening,
                    scrollController: scroll,
                    child: ListView(
                      padding: EdgeInsets.zero,
                      controller: scroll,
                      children: [
                        const SizedBox(height: opening),
                        SeriesCinematicHero(
                          summary: summary,
                          showArtwork: false,
                          header: const Text('作品与继续阅读'),
                        ),
                        const SizedBox(height: 900),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _waitForImages(tester, count: 1);
      expect(_foreground(), findsNothing);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_boundaryKey),
      );
      final artwork = _image(tester, _background());
      final decoded = artwork.image!;
      final bounds = MatrixUtils.transformRect(
        artwork.getTransformTo(boundary),
        Offset.zero & artwork.size,
      );
      expect(artwork.fit, BoxFit.contain);
      expect(bounds.size.aspectRatio, closeTo(2 / 3, .01));
      expect(bounds.right, closeTo(boundary.size.width, .01));
      expect(bounds.left, greaterThan(boundary.size.width * .25));
      expect(bounds.bottom, lessThan(boundary.size.height * .66));
      expect(decoded.width, greaterThan(bounds.width * 2));

      final canvas = CNPalette.of(
        tester.element(find.byType(SeriesCinematicHero)),
      ).canvas;
      Future<List<int>> samples() async => (await tester.runAsync(() async {
        final picture = await boundary.toImage();
        try {
          final pixels = (await picture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          final middleX = (bounds.left + bounds.width * .72).floor();
          final upperY = (bounds.height * .10).floor();
          return [
            for (final (x, y) in [
              (bounds.left.ceil() + 1, upperY),
              (picture.width - 2, upperY),
              (middleX, upperY),
              (middleX, bounds.bottom.floor() - 1),
            ])
              _pixelDistance(pixels, picture.width, x, y, canvas),
          ];
        } finally {
          picture.dispose();
        }
      }))!;

      final initial = await samples();
      expect(initial[0], lessThan(18));
      expect(initial[1], lessThan(18));
      expect(initial[2], greaterThan(110));
      expect(initial[3], lessThan(18));
      scroll.jumpTo(opening + 96);
      await tester.pump();
      expect((await samples())[2], lessThan(18));
      expect(_image(tester, _background()).image, same(decoded));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an unsaved image uses the same framing as the saved overview', (
    tester,
  ) async {
    _viewport(tester, 1);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-background-draft-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await dir.delete(recursive: true);
    });
    final bytes = img.encodePng(
      img.fill(
        img.Image(width: 960, height: 240),
        color: img.ColorRgb8(80, 30, 180),
      ),
    );
    final files = (await tester.runAsync(() async {
      final cover = await File(
        '${dir.path}/cover.png',
      ).writeAsBytes(_artworkBytes());
      final background = await File(
        '${dir.path}/background.png',
      ).writeAsBytes(bytes);
      return (cover, background);
    }))!;
    final summary = _summary(cover: files.$1.uri);
    const draft = SeriesBackgroundSelection(
      mode: SeriesBackgroundMode.image,
      settings: SeriesBackgroundSettings(
        fit: SeriesBackgroundFit.contain,
        focalX: .5,
        focalY: -1,
        zoomPercent: 125,
      ),
    );
    await tester.pumpWidget(
      _host(summary, backgroundSelection: draft, backgroundBytes: bytes),
    );
    await _waitForImages(tester);
    final previewImage = _image(tester, _background());
    final before = (
      previewImage.fit,
      previewImage.alignment,
      previewImage.image!.width,
      previewImage.image!.height,
    );
    expect(before.$1, BoxFit.contain);
    expect(before.$2, const Alignment(.5, -1));
    final previewSize = tester.getSize(_background());
    final zoom = draft.settings.zoomPercent / 100;
    final previewPixels = await _seamSamples(tester, previewImage, zoom);
    expect(_colorDistance(previewPixels[1], previewPixels[2]), lessThan(12));
    expect(_colorDistance(previewPixels[0], previewPixels[2]), greaterThan(40));
    await tester.pumpWidget(
      _host(summary, backgroundSelection: draft.copyWith(uri: files.$2.uri)),
    );
    await _waitForImages(tester);
    final savedImage = _image(tester, _background());
    expect((
      savedImage.fit,
      savedImage.alignment,
      savedImage.image!.width,
      savedImage.image!.height,
    ), before);
    expect(tester.getSize(_background()), previewSize);
    final savedPixels = await _seamSamples(tester, savedImage, zoom);
    for (var index = 0; index < previewPixels.length; index++) {
      expect(
        _colorDistance(savedPixels[index], previewPixels[index]),
        lessThan(5),
      );
    }
    expect(_image(tester, _foreground()).fit, BoxFit.contain);
    expect(summary.series.coverUri, files.$1.uri);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cache-only overview previews never open an uncached document', (
    tester,
  ) async {
    _viewport(tester, 1);
    final dir = (await tester.runAsync(
      () =>
          Directory.systemTemp.createTemp('manjian-background-preview-cache-'),
    ))!;
    var opens = 0;
    final cache = CoverCache(
      directory: '${dir.path}/covers',
      openDocument: (_) async {
        opens++;
        throw StateError('Preview must not open a book');
      },
    );
    addTearDown(() async {
      await _unmount(tester);
      await cache.dispose();
      await dir.delete(recursive: true);
    });
    final summary = _summary();
    for (final mode in [
      SeriesBackgroundMode.automatic,
      SeriesBackgroundMode.gradient,
      SeriesBackgroundMode.blurredCover,
    ]) {
      await tester.pumpWidget(
        _host(
          summary,
          covers: cache,
          cachedOnly: true,
          backgroundSelection: SeriesBackgroundSelection(mode: mode),
        ),
      );
      await tester.runAsync(() async {
        for (var frame = 0; frame < 3; frame++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(opens, 0);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a missing custom background falls back to the selected cover', (
    tester,
  ) async {
    _viewport(tester, 1);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-background-fallback-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await dir.delete(recursive: true);
    });
    final file = (await tester.runAsync(
      () => File('${dir.path}/cover.png').writeAsBytes(_artworkBytes()),
    ))!;
    await tester.pumpWidget(
      _host(
        _summary(cover: file.uri),
        backgroundUri: File('${dir.path}/missing.png').uri,
      ),
    );
    await _waitForImages(tester);
    expect(
      _image(
        tester,
        _background(),
      ).image!.isCloneOf(_image(tester, _foreground()).image!),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom artwork can render without a comic cover document', (
    tester,
  ) async {
    _viewport(tester, 1);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-background-no-document-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await dir.delete(recursive: true);
    });
    final file = (await tester.runAsync(
      () => File('${dir.path}/artwork.png').writeAsBytes(_artworkBytes()),
    ))!;
    await tester.pumpWidget(
      _host(
        SeriesSummary(
          series: Series(id: const SeriesId('no-document'), title: '作品'),
          publications: const [],
          documents: const [],
        ),
        backgroundUri: file.uri,
      ),
    );
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 200; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
        if (find.byType(RawImage).evaluate().isNotEmpty &&
            _image(tester, _background()).image != null) {
          break;
        }
      }
    });
    expect(_foreground(), findsNothing);
    expect(_image(tester, _background()).image, isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final missingImage in [false, true]) {
    testWidgets(
      'an explicit ${missingImage ? 'missing image' : 'gradient'} never enlarges the cover',
      (tester) async {
        _viewport(tester, 1);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('manjian-quiet-background-'),
        ))!;
        addTearDown(() async {
          await _unmount(tester);
          await dir.delete(recursive: true);
        });
        final cover = (await tester.runAsync(
          () => File('${dir.path}/cover.png').writeAsBytes(_artworkBytes()),
        ))!;
        await tester.pumpWidget(
          _host(
            _summary(cover: cover.uri),
            backgroundSelection: missingImage
                ? SeriesBackgroundSelection(
                    mode: SeriesBackgroundMode.image,
                    uri: File('${dir.path}/missing.png').uri,
                  )
                : const SeriesBackgroundSelection(
                    mode: SeriesBackgroundMode.gradient,
                  ),
          ),
        );
        await tester.runAsync(() async {
          for (var attempt = 0; attempt < 200; attempt++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            await tester.pump();
            final foreground = find.descendant(
              of: _foreground(),
              matching: find.byType(RawImage),
            );
            if (foreground.evaluate().isNotEmpty &&
                tester.renderObject<RenderImage>(foreground).image != null) {
              break;
            }
          }
        });
        await tester.pumpAndSettle();
        expect(_image(tester, _foreground()).image, isNotNull);
        expect(
          find.descendant(of: _background(), matching: find.byType(RawImage)),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('series-background-gradient')),
          findsOneWidget,
        );
        expect(find.text('作品名称与阅读操作'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a complete ultra-wide banner retains its edges and placement', (
    tester,
  ) async {
    _viewport(tester, 2);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-contained-background-'),
    ))!;
    addTearDown(() async {
      await _unmount(tester);
      await dir.delete(recursive: true);
    });
    final files = (await tester.runAsync(() async {
      final cover = await File(
        '${dir.path}/cover.png',
      ).writeAsBytes(_artworkBytes());
      final banner = img.fill(
        img.Image(width: 1680, height: 400),
        color: img.ColorRgb8(220, 150, 70),
      );
      final background = await File(
        '${dir.path}/banner.png',
      ).writeAsBytes(img.encodePng(banner));
      return (cover, background);
    }))!;
    final summary = _summary(cover: files.$1.uri);
    await tester.pumpWidget(
      _host(
        summary,
        backgroundSelection: SeriesBackgroundSelection(
          mode: SeriesBackgroundMode.image,
          uri: files.$2.uri,
          settings: const SeriesBackgroundSettings(
            fit: SeriesBackgroundFit.contain,
            focalX: .3,
            focalY: -1,
          ),
        ),
      ),
    );
    await _waitForImages(tester);
    final front = _image(tester, _foreground());
    final back = _image(tester, _background());
    expect(back.fit, BoxFit.contain);
    expect(back.alignment, const Alignment(.3, -1));
    expect(back.image!.width / back.image!.height, closeTo(4.2, .02));
    expect(back.image!.width, lessThanOrEqualTo(1024));
    expect(back.image!.height, lessThanOrEqualTo(768));
    expect(front.fit, BoxFit.contain);
    expect(summary.series.coverUri, files.$1.uri);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty series can keep its explicit quiet background', (
    tester,
  ) async {
    _viewport(tester, 1);
    await tester.pumpWidget(
      _host(
        SeriesSummary(
          series: Series(id: const SeriesId('gradient-only'), title: '资料作品'),
          publications: const [],
          documents: const [],
        ),
        backgroundSelection: const SeriesBackgroundSelection(
          mode: SeriesBackgroundMode.gradient,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_background(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('series-background-gradient')),
      findsOneWidget,
    );
    expect(find.byType(RawImage), findsNothing);
    expect(find.text('作品名称与阅读操作'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  for (final error in [null, '解析失败']) {
    testWidgets('decoration omits placeholder and preparation text ($error)', (
      tester,
    ) async {
      _viewport(tester, 1);
      await tester.pumpWidget(
        _host(_summary(pageCount: 0, preparationError: error)),
      );
      await tester.pumpAndSettle();
      expect(find.text(error == null ? '正在准备' : '解析失败 · 点击重试'), findsOneWidget);
      expect(
        find.descendant(of: _background(), matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _background(),
          matching: find.byType(CNPosterPlaceholder),
        ),
        findsNothing,
      );
      expect(find.byType(RawImage), findsNothing);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });
  }
}

void _viewport(WidgetTester tester, double ratio) {
  tester.view.devicePixelRatio = ratio;
  tester.view.physicalSize = Size(1400 * ratio, 900 * ratio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _host(
  SeriesSummary summary, {
  bool dark = false,
  bool posterLayout = false,
  bool windowGlass = false,
  CoverCache? covers,
  bool cachedOnly = false,
  Uri? backgroundUri,
  SeriesBackgroundSelection? backgroundSelection,
  Uint8List? backgroundBytes,
}) => MaterialApp(
  theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
    platform: TargetPlatform.macOS,
  ),
  builder: (_, child) =>
      CNWindowGlassScope(enabled: windowGlass, child: child!),
  home: Scaffold(
    body: RepaintBoundary(
      key: _boundaryKey,
      child: SeriesReadingBackdrop(
        summary: summary,
        covers: covers,
        cachedOnly: cachedOnly,
        backgroundUri: backgroundUri,
        backgroundSelection: backgroundSelection,
        backgroundBytes: backgroundBytes,
        posterLayout: posterLayout,
        child: SingleChildScrollView(
          child: SeriesCinematicHero(
            summary: summary,
            covers: covers,
            cachedOnly: cachedOnly,
            header: const Text('作品名称与阅读操作'),
            synopsis: const Text('完整漫画封面保留，背景只承担静态装饰。'),
          ),
        ),
      ),
    ),
  ),
);

Finder _foreground() => find.byKey(const ValueKey('series-cinematic-artwork'));
Finder _background() =>
    find.byKey(const ValueKey('series-cinematic-background'));

RenderImage _image(WidgetTester tester, Finder scope) =>
    tester.renderObject<RenderImage>(
      find.descendant(of: scope, matching: find.byType(RawImage)),
    );

Future<void> _waitForImages(WidgetTester tester, {int count = 2}) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      final images = find.byType(RawImage);
      if (images.evaluate().length == count &&
          tester
              .renderObjectList<RenderImage>(images)
              .every((value) => value.image != null)) {
        return;
      }
    }
    fail('Foreground and backdrop did not finish loading');
  });
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  PaintingBinding.instance.imageCache.clear();
  PaintingBinding.instance.imageCache.clearLiveImages();
}

Uint8List _artworkBytes() => img.encodePng(
  img.fill(
    img.Image(width: 600, height: 900),
    color: img.ColorRgb8(30, 160, 200),
  ),
);

int _pixelDistance(Uint8List bytes, int width, int x, int y, Color other) {
  final offset = (y * width + x) * 4;
  final color = other.toARGB32();
  return (bytes[offset] - ((color >> 16) & 255)).abs() +
      (bytes[offset + 1] - ((color >> 8) & 255)).abs() +
      (bytes[offset + 2] - (color & 255)).abs();
}

Future<List<Color>> _seamSamples(
  WidgetTester tester,
  RenderImage artwork,
  double zoom,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundaryKey),
  );
  final ratio = artwork.image!.height / artwork.image!.width;
  return (await tester.runAsync(() async {
    final picture = await boundary.toImage();
    try {
      final pixels = (await picture.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final edge = (picture.width * ratio * zoom).floor();
      final x = (picture.width * .92).floor();
      return [
        for (final y in [edge - 48, edge - 1, edge])
          Color.fromARGB(
            255,
            pixels.getUint8((y * picture.width + x) * 4),
            pixels.getUint8((y * picture.width + x) * 4 + 1),
            pixels.getUint8((y * picture.width + x) * 4 + 2),
          ),
      ];
    } finally {
      picture.dispose();
    }
  }))!;
}

int _colorDistance(Color before, Color after) {
  final left = before.toARGB32();
  final right = after.toARGB32();
  return [0, 8, 16].fold(
    0,
    (distance, shift) =>
        distance + (((left >> shift) & 255) - ((right >> shift) & 255)).abs(),
  );
}

SeriesSummary _summary({
  Uri? cover,
  int pageCount = 1,
  String? preparationError,
}) => summarizeSeries([
  LibraryEntry(
    series: Series(
      id: const SeriesId('background-series'),
      title: '漫画背景',
      coverUri: cover,
    ),
    publication: const Publication(
      id: PublicationId('background-volume'),
      seriesId: SeriesId('background-series'),
      title: '第 1 卷',
    ),
    document: Document(
      id: const DocumentId('background-document'),
      format: DocumentFormat.cbz,
      pageCount: pageCount,
      preparationError: preparationError,
    ),
  ),
]).single;

class _CoverDocument extends ComicDocument {
  _CoverDocument(
    this.id,
    this.bytes, {
    required this.onRead,
    required this.onClose,
  });

  @override
  final DocumentId id;
  final Uint8List bytes;
  final VoidCallback onRead, onClose;
  @override
  String get fingerprint => 'background-fixture';
  @override
  List<ComicPage> get pages => [
    ComicPage(
      id: const PageId('background-page'),
      index: 0,
      locator: SourcePageLocator(
        entryName: 'cover.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: bytes.length,
        crc32: 0,
      ),
      size: bytes.length,
    ),
  ];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  Future<Uint8List> readPage(int index) async {
    onRead();
    return bytes;
  }

  @override
  void close() => onClose();
}
