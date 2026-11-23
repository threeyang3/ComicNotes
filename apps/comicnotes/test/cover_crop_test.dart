import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:archive/archive.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/covers/cover_crop.dart';
import 'package:comicnotes/features/covers/cover_crop_dialog.dart';
import 'package:comicnotes/features/library/series_cover.dart';
import 'package:comicnotes/features/sync/organization_cover_assets.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> workspace() async {
    final root = await Directory.systemTemp.createTemp('manjian-crop-');
    addTearDown(() => root.delete(recursive: true));
    return root;
  }

  test(
    'ratio and half-page presets keep source coordinates inside the image',
    () {
      const size = Size(1200, 800);
      for (final preset in CoverCropPreset.values) {
        final crop = coverCropForPreset(preset, size);
        expect(crop.left, greaterThanOrEqualTo(0));
        expect(crop.top, greaterThanOrEqualTo(0));
        expect(crop.right, lessThanOrEqualTo(1));
        expect(crop.bottom, lessThanOrEqualTo(1));
        final ratio = coverCropAspectRatio(preset);
        if (ratio != null) {
          expect(
            crop.width * size.width / (crop.height * size.height),
            closeTo(ratio, 1e-9),
          );
        }
      }
      expect(
        coverCropForPreset(CoverCropPreset.leftHalf, size),
        const Rect.fromLTWH(0, 0, .5, 1),
      );
      expect(
        coverCropForPreset(CoverCropPreset.rightHalf, size),
        const Rect.fromLTWH(.5, 0, .5, 1),
      );
    },
  );

  test('moving and resizing remain bounded and preserve a locked ratio', () {
    const size = Size(1200, 800);
    final crop = coverCropForPreset(CoverCropPreset.portrait, size);
    final moved = moveCoverCrop(crop, const Offset(20, -20));
    expect(moved.right, 1);
    expect(moved.top, 0);
    expect(moved.size, crop.size);
    for (final fromLeft in [true, false]) {
      for (final fromTop in [true, false]) {
        for (final delta in [
          const Offset(20, 20),
          const Offset(-20, -20),
          const Offset(.05, -.1),
        ]) {
          final resized = resizeCoverCrop(
            crop,
            delta,
            fromLeft: fromLeft,
            fromTop: fromTop,
            imageSize: size,
            aspectRatio: 2 / 3,
          );
          expect(resized.left, greaterThanOrEqualTo(-1e-9));
          expect(resized.top, greaterThanOrEqualTo(-1e-9));
          expect(resized.right, lessThanOrEqualTo(1 + 1e-9));
          expect(resized.bottom, lessThanOrEqualTo(1 + 1e-9));
          expect(resized.isEmpty, isFalse);
          expect(
            resized.width * size.width / (resized.height * size.height),
            closeTo(2 / 3, 1e-9),
          );
        }
      }
    }
  });

  test(
    'series artwork prefers its own asset then the selected publication',
    () {
      final first = _entry('first', 1, cover: Uri.file('/covers/first.png'));
      final second = _entry('second', 2, cover: Uri.file('/covers/second.png'));
      SeriesSummary summary(Uri? cover) => SeriesSummary(
        series: Series(id: first.series.id, title: '裁剪作品', coverUri: cover),
        publications: [second, first],
        documents: [second, first],
      );
      expect(seriesArtworkUri(summary(null)), first.publication.coverUri);
      expect(
        seriesArtworkUri(summary(seriesCoverUri(second.document.id.value))),
        second.publication.coverUri,
      );
      final custom = Uri.file('/covers/series.png');
      expect(seriesArtworkUri(summary(custom)), custom);
    },
  );

  test(
    'left and right crops contain the selected pixels and sync as durable assets',
    () async {
      final root = await workspace();
      final original = _spread();
      final source = await File(
        '${root.path}/original.png',
      ).writeAsBytes(original);
      final image = await decodeCoverCropPreview(await source.readAsBytes());
      addTearDown(image.dispose);
      final assets = OrganizationCoverAssets(root);
      final secondDevice = Directory('${root.path}/second-device');
      final restored = OrganizationCoverAssets(secondDevice);
      for (final (preset, red, blue) in [
        (CoverCropPreset.leftHalf, 255, 0),
        (CoverCropPreset.rightHalf, 0, 255),
      ]) {
        final uri = await saveCoverCrop(
          image,
          coverCropForPreset(
            preset,
            Size(image.width.toDouble(), image.height.toDouble()),
          ),
          root,
        );
        final saved = img.decodePng(await File.fromUri(uri).readAsBytes())!;
        expect([saved.width, saved.height], [150, 200]);
        final center = saved.getPixel(75, 100);
        expect(
          [center.r.toInt(), center.g.toInt(), center.b.toInt()],
          [red, 0, blue],
        );
        final reference = assets.encode(uri.toString())!;
        expect(reference, startsWith('manjian-cover:'));
        final digest = reference.substring('manjian-cover:'.length);
        expect(restored.write(digest, assets.read(digest)!), isTrue);
        expect(
          await File.fromUri(
            Uri.parse(restored.decode(reference)),
          ).readAsBytes(),
          await File.fromUri(uri).readAsBytes(),
        );
      }
      expect(await source.readAsBytes(), original);
      expect(
        root
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.part')),
        isEmpty,
      );
    },
  );

  for (final (
        width,
        height,
        previewWidth,
        previewHeight,
        outputWidth,
        outputHeight,
      )
      in [
        (100, 10000, 16, 1600, 7, 660),
        (2400, 2400, 1600, 1600, 440, 440),
        (24, 32, 24, 32, 24, 32),
      ]) {
    test(
      'bounds $width x $height preview and exported crop without enlarging small images',
      () async {
        final image = await decodeCoverCropPreview(
          Uint8List.fromList(
            img.encodePng(img.Image(width: width, height: height)),
          ),
        );
        addTearDown(image.dispose);
        expect([image.width, image.height], [previewWidth, previewHeight]);
        final cropped = img.decodePng(
          await encodeCoverCrop(image, const Rect.fromLTWH(0, 0, 1, 1)),
        )!;
        expect([cropped.width, cropped.height], [outputWidth, outputHeight]);
      },
    );
  }

  test(
    'source reading reopens the original comic without altering its archive',
    () async {
      final root = await workspace();
      final original = _spread();
      final archive = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('cover.png', original)),
        ),
      );
      final file = await File('${root.path}/comic.cbz').writeAsBytes(archive);
      var opens = 0;
      final covers = CoverCache(
        directory: '${root.path}/cache',
        openDocument: (id) async {
          opens++;
          return CbzDocument.open(file.path, id: id);
        },
      );
      addTearDown(covers.dispose);
      expect(
        await readCoverCropSource(covers, const DocumentId('comic')),
        original,
      );
      final custom = await File('${root.path}/custom.png').writeAsBytes(
        Uint8List.fromList(img.encodePng(img.Image(width: 20, height: 30))),
      );
      expect(
        await readCoverCropSource(
          covers,
          const DocumentId('comic'),
          coverUri: custom.uri,
        ),
        await custom.readAsBytes(),
      );
      expect(opens, 1);
      expect(await file.readAsBytes(), archive);
    },
  );

  test(
    'source reading closes a remote document even when its cover read fails',
    () async {
      final root = await workspace();
      final document = _FailingCoverDocument();
      final covers = CoverCache(
        directory: root.path,
        openDocument: (_) async => document,
      );
      addTearDown(covers.dispose);
      await expectLater(
        readCoverCropSource(covers, document.id),
        throwsStateError,
      );
      expect(document.closed, isTrue);
    },
  );

  testWidgets(
    'crop editor drags, resizes, previews, resets, and cancels without a file',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      Uri? result;
      var finished = false;
      await _openEditor(
        tester,
        root,
        onResult: (value) {
          result = value;
          finished = true;
        },
      );
      final selection = find.byKey(const ValueKey('cover-crop-selection'));
      final full = tester.getRect(selection);
      await _choosePreset(tester, 'square');
      await tester.pump();
      final square = tester.getRect(selection);
      expect(square.width, closeTo(square.height, .01));
      await tester.drag(selection, const Offset(20, 0));
      await tester.pump();
      final moved = tester.getRect(selection);
      expect(moved.left, greaterThan(square.left));
      expect(moved.width, closeTo(square.width, 1e-9));
      expect(moved.height, closeTo(square.height, 1e-9));
      await tester.drag(
        find.byKey(const ValueKey('cover-crop-handle-false-false')),
        const Offset(-36, -36),
      );
      await tester.pump();
      final resized = tester.getRect(selection);
      expect(resized.width, lessThan(moved.width));
      expect(resized.width, closeTo(resized.height, .01));
      await _choosePreset(tester, 'free');
      await tester.pump();
      expect(tester.getRect(selection), resized);
      await tester.drag(
        find.byKey(const ValueKey('cover-crop-handle-false-false')),
        const Offset(-30, 0),
      );
      await tester.pump();
      final free = tester.getRect(selection);
      expect(free.width, lessThan(resized.width));
      expect(free.height, closeTo(resized.height, .01));
      await tester.tap(find.byKey(const ValueKey('cover-crop-original')));
      await tester.pump();
      expect(selection, findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cover-crop-reset')));
      await tester.pump();
      expect(tester.getRect(selection), full);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(result, isNull);
      expect(root.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standard frame saves an off-center front cover without the wraparound',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      final wraparound = img.Image(width: 390, height: 210);
      img.fill(wraparound, color: img.ColorRgb8(220, 25, 30));
      img.fillRect(
        wraparound,
        x1: 212,
        y1: 13,
        x2: 337,
        y2: 196,
        color: img.ColorRgb8(25, 50, 220),
      );
      Uri? result;
      await _openEditor(
        tester,
        root,
        source: () async => Uint8List.fromList(img.encodePng(wraparound)),
        onResult: (value) => result = value,
      );
      await _choosePreset(tester, 'standardCoverFrame');
      final selection = find.byKey(const ValueKey('cover-crop-selection'));
      final original = tester.getRect(find.byType(RawImage));
      final initial = tester.getRect(selection);
      final target = Offset(
        original.left + original.width * (275 / 390),
        original.center.dy,
      );
      await tester.drag(selection, target - initial.center);
      await tester.pump();
      expect(tester.getRect(selection).center.dx, closeTo(target.dx, .01));
      await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
      await _settleImageWork(tester);

      expect(result, isNotNull);
      final saved = img.decodePng(File.fromUri(result!).readAsBytesSync())!;
      expect(
        saved.width / saved.height,
        closeTo(standardCoverAspectRatio, .005),
      );
      for (final (x, y) in [
        (0, 0),
        (0, saved.height - 1),
        (saved.width - 1, 0),
        (saved.width - 1, saved.height - 1),
      ]) {
        expect(saved.getPixel(x, y).b, 220);
      }
    },
  );

  testWidgets(
    'editor can return to the original comic and save a selected half',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      Uri? result;
      var originalReads = 0;
      final current = Uint8List.fromList(
        img.encodePng(img.Image(width: 30, height: 40)),
      );
      await _openEditor(
        tester,
        root,
        source: () async => current,
        comicOriginal: () async {
          originalReads++;
          return _spread();
        },
        onResult: (value) => result = value,
      );
      await tester.tap(find.text('原漫画封面'));
      await _settleImageWork(tester);
      expect(originalReads, 1);
      await _choosePreset(tester, 'rightHalf');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
      await _settleImageWork(tester);
      expect(result, isNotNull);
      final saved = img.decodePng(File.fromUri(result!).readAsBytesSync())!;
      expect([saved.width, saved.height], [150, 200]);
      expect(saved.getPixel(75, 100).b.toInt(), 255);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'save failure retains the crop and permits retry without reopening the source',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      final support = Directory('${root.path}/support');
      final blocker = File(support.path)
        ..writeAsStringSync('temporary blocker');
      var reads = 0;
      Uri? result;
      await _openEditor(
        tester,
        support,
        source: () async {
          reads++;
          return _spread();
        },
        onResult: (value) => result = value,
      );
      await _choosePreset(tester, 'rightHalf');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
      await _settleImageWork(tester);
      expect(find.textContaining('封面保存失败'), findsOneWidget);
      expect(result, isNull);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('cover-crop-save')))
            .onPressed,
        isNotNull,
      );
      blocker.deleteSync();
      await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
      await _settleImageWork(tester);
      final saved = img.decodePng(File.fromUri(result!).readAsBytesSync())!;
      expect([saved.width, saved.height], [150, 200]);
      expect(saved.getPixel(75, 100).b.toInt(), 255);
      expect(reads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'load failure can be retried and a narrow editor has no overflow',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var attempts = 0;
      await _openEditor(
        tester,
        root,
        source: () async {
          if (attempts++ == 0) throw StateError('offline');
          return _spread();
        },
      );
      expect(find.textContaining('无法读取封面'), findsOneWidget);
      await tester.ensureVisible(find.text('重新载入'));
      await tester.tap(find.text('重新载入'));
      await _settleImageWork(tester);
      expect(find.byType(RawImage), findsOneWidget);
      expect(attempts, 2);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('cancel remains available while the original is loading', (
    tester,
  ) async {
    final root = (await tester.runAsync(workspace))!;
    final pending = Completer<Uint8List>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCoverCropDialog(
              context,
              title: '加载中',
              loadOriginal: () => pending.future,
              applicationSupport: root,
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(CoverCropDialog), findsNothing);
    pending.complete(_spread());
    await tester.pumpAndSettle();
    expect(root.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('series cover picker saves a managed copy of a local picture', (
    tester,
  ) async {
    final root = (await tester.runAsync(workspace))!;
    final documents = Directory('${root.path}/documents')..createSync();
    final source = File('${root.path}/cover.png')..writeAsBytesSync(_spread());
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(catalog.close);
    final book = _entry('original', 1);
    catalog.add(book);

    const picker = MethodChannel('plugins.flutter.io/file_selector');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'openFile');
      expect(call.arguments['multiple'], isFalse);
      return [source.path];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

    await tester.pumpWidget(
      ComicNotesApp(catalog: catalog, documentsDirectory: documents.path),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text(book.series.title));
    await tester.pumpAndSettle();
    final coverAction = find.byTooltip('系列封面');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(coverAction));
    try {
      await tester.pumpAndSettle();
      expect(coverAction.hitTestable(), findsOneWidget);
      await tester.tap(coverAction);
    } finally {
      await mouse.removePointer();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择系列封面…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选取图片…'));
    await _settleImageWork(tester, until: find.byType(RawImage));
    await _choosePreset(tester, 'rightHalf');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
    await _settleImageWork(tester);
    final saved = catalog.findSeries(book.series.id)!.coverUri!;
    expect(saved, isNot(source.uri));
    expect(
      OrganizationCoverAssets(root).encode(saved.toString()),
      startsWith('manjian-cover:'),
    );
    source.deleteSync();
    final image = img.decodePng(File.fromUri(saved).readAsBytesSync())!;
    expect(image.getPixel(75, 100).b.toInt(), 255);
    expect(
      catalog.browseDocument(book.document.id)!.publication.coverUri,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'single-book menu saves, updates automatic series artwork, syncs, and restores the original',
    (tester) async {
      final root = (await tester.runAsync(workspace))!;
      tester.view.physicalSize = const Size(1000, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final documents = Directory('${root.path}/documents')..createSync();
      final archive = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile.bytes('cover.png', _spread(width: 400))),
        ),
      );
      final source = File('${documents.path}/original.cbz')
        ..writeAsBytesSync(archive);
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final entry = _entry('integrated', 1);
      catalog.add(entry);
      var notifications = 0;
      final subscription = catalog.organizationChanges.listen(
        (_) => notifications++,
      );
      addTearDown(subscription.cancel);
      final assets = OrganizationCoverAssets(root);
      const device = '11111111-1111-4111-8111-111111111111';
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: documents.path,
          openDocument: (id) => CbzDocument.open(source.path, id: id),
        ),
      );
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(ComicCover));
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('裁剪单本封面…'));
      await _settleImageWork(tester, until: find.byType(CoverCropDialog));
      expect(find.byType(CoverCropDialog), findsOneWidget);
      await _choosePreset(tester, 'rightHalf');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cover-crop-save')));
      await _settleImageWork(tester);
      final saved = catalog
          .browseDocument(entry.document.id)!
          .publication
          .coverUri!;
      expect(
        tester.widget<ComicCover>(find.byType(ComicCover)).seriesCover,
        saved,
      );
      expect(File.fromUri(saved).existsSync(), isTrue);
      final pixels = img.decodePng(File.fromUri(saved).readAsBytesSync())!;
      expect([pixels.width, pixels.height], [200, 200]);
      expect(pixels.getPixel(100, 100).b.toInt(), 255);
      final artwork = find.descendant(
        of: find.byType(ComicCover),
        matching: find.byType(Image),
      );
      // A square selected area must remain complete in the 2:3 poster frame.
      expect(tester.widget<Image>(artwork).fit, BoxFit.contain);
      expect(notifications, greaterThanOrEqualTo(1));
      final reference = assets.encode(saved.toString())!;
      expect(
        catalog.organization
            .capture(device, encodeCover: assets.encode)
            .coverDigests,
        contains(reference.substring('manjian-cover:'.length)),
      );
      await tester.tap(find.byTooltip('切换到系列'));
      await _settleImageWork(tester, until: artwork);
      expect(
        tester.widget<ComicCover>(find.byType(ComicCover)).seriesCover,
        saved,
      );
      expect(tester.widget<Image>(artwork).fit, BoxFit.contain);
      expect(catalog.findSeries(entry.series.id)!.coverUri, isNull);
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(ComicCover));
      await tester.pumpAndSettle();
      await tester.tap(find.text('整理卷册…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复原漫画封面'));
      await tester.pumpAndSettle();
      expect(
        catalog.browseDocument(entry.document.id)!.publication.coverUri,
        isNull,
      );
      expect(
        tester.widget<ComicCover>(find.byType(ComicCover)).seriesCover,
        isNull,
      );
      expect(
        catalog.organization
            .capture(device, encodeCover: assets.encode)
            .coverDigests,
        isEmpty,
      );
      expect(notifications, greaterThanOrEqualTo(2));
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ComicCover>(find.byType(ComicCover)).seriesCover,
        isNull,
      );
      expect(source.readAsBytesSync(), archive);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}

LibraryEntry _entry(String id, int number, {Uri? cover}) => LibraryEntry(
  series: Series(id: const SeriesId('crop-series'), title: '裁剪作品'),
  publication: Publication(
    id: PublicationId(id),
    seriesId: const SeriesId('crop-series'),
    title: '第 $number 卷',
    number: number,
    coverUri: cover,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 1,
  ),
);

Uint8List _spread({int width = 300}) {
  final image = img.Image(width: width, height: 200);
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: width ~/ 2 - 1,
    y2: 199,
    color: img.ColorRgb8(255, 0, 0),
  );
  img.fillRect(
    image,
    x1: width ~/ 2,
    y1: 0,
    x2: width - 1,
    y2: 199,
    color: img.ColorRgb8(0, 0, 255),
  );
  return Uint8List.fromList(img.encodePng(image));
}

Future<void> _openEditor(
  WidgetTester tester,
  Directory root, {
  Future<Uint8List> Function()? source,
  Future<Uint8List> Function()? comicOriginal,
  void Function(Uri?)? onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            final result = await showCoverCropDialog(
              context,
              title: '测试漫画',
              loadOriginal: source ?? () async => _spread(),
              loadComicOriginal: comicOriginal,
              applicationSupport: root,
            );
            onResult?.call(result);
          },
          child: const Text('打开'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await _settleImageWork(tester);
}

Future<void> _choosePreset(WidgetTester tester, String preset) async {
  final menu = find.byKey(const ValueKey('cover-crop-preset-menu'));
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('cover-crop-$preset')));
  await tester.pumpAndSettle();
}

// Native image decoding/encoding finishes outside the fake clock. Let it run
// between frames instead of spinning pumpAndSettle on the loading indicator.
Future<void> _settleImageWork(WidgetTester tester, {Finder? until}) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        (until == null || until.evaluate().isNotEmpty)) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Native image work did not complete');
}

class _FailingCoverDocument extends ComicDocument {
  bool closed = false;
  @override
  DocumentId get id => const DocumentId('remote');
  @override
  String get fingerprint => 'original';
  @override
  int get pageCount => 1;
  @override
  List<ComicPage> get pages => const [];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  Future<Uint8List> readPage(int index) async =>
      throw StateError('read failed');
  @override
  void close() {
    closed = true;
  }
}
