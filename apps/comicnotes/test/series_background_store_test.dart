import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:comicnotes/features/library/series_background_store.dart';
import 'package:comicnotes/features/library/series_background_selection.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const first = SeriesId('background-series-one');
  const second = SeriesId('background-series-two');
  late Directory directory;
  late SeriesBackgroundStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('manjian-background-');
    store = SeriesBackgroundStore(directory);
    addTearDown(() async {
      await store.dispose();
      await directory.delete(recursive: true);
    });
  });

  test('unused series read without creating an appearance directory', () async {
    expect(await store.load(first), isNull);
    expect(await store.loadSelection(first), const SeriesBackgroundSelection());
    expect(
      await Directory(p.join(directory.path, 'series_backgrounds')).exists(),
      isFalse,
    );
  });

  test('framing and public attribution survive reopening the store', () async {
    const settings = SeriesBackgroundSettings(
      fit: SeriesBackgroundFit.contain,
      focalX: .7,
      focalY: -1,
      zoomPercent: 120,
    );
    final source = SeriesBackgroundSource(
      provider: 'Kitsu',
      title: 'Example manga',
      itemId: '38',
      pageUri: Uri.parse('https://kitsu.app/manga/38'),
      imageUri: Uri.parse(
        'https://media.kitsu.app/manga/38/cover_image/small.png',
      ),
    );
    final uri = await store.importBytes(
      first,
      _artwork(420, 100),
      settings: settings,
      source: source,
    );
    final asset = File.fromUri(uri);
    final bytes = await asset.readAsBytes();
    final modified = await asset.lastModified();
    final cropped = settings.copyWith(
      cropRect: const Rect.fromLTRB(.2, .1, .8, .9),
    );
    final selection = await store.updateSettings(first, cropped);
    expect(selection.uri, uri);
    expect(selection.settings, cropped);
    expect(selection.source, source);
    expect(await asset.readAsBytes(), bytes);
    expect(await asset.lastModified(), modified);
    await store.dispose();
    final reopened = SeriesBackgroundStore(directory);
    addTearDown(reopened.dispose);
    expect(
      await reopened.loadSelection(first),
      SeriesBackgroundSelection(
        mode: SeriesBackgroundMode.image,
        uri: uri,
        settings: cropped,
        source: source,
      ),
    );
    expect(await reopened.load(first), uri);
    expect(
      await reopened.loadSelection(second),
      const SeriesBackgroundSelection(),
    );
    final reset = await reopened.updateSettings(
      first,
      cropped.copyWith(clearCrop: true),
    );
    expect(reset.settings, settings);
    expect(reset.uri, uri);
    expect(reset.source, source);
    expect(await asset.readAsBytes(), bytes);
    expect(await asset.lastModified(), modified);
  });

  test('malformed crops fall back to the rest of the saved framing', () {
    for (final crop in [
      'invalid',
      {'top': 0, 'right': .8, 'bottom': .9},
      {'left': -.1, 'top': 0, 'right': .8, 'bottom': .9},
      {'left': .1, 'top': .2, 'right': .8, 'bottom': 1.1},
      {'left': .2, 'top': .2, 'right': .2, 'bottom': .9},
      {'left': .4, 'top': .2, 'right': .3, 'bottom': .9},
      {'left': 0, 'top': double.nan, 'right': .3, 'bottom': .9},
    ]) {
      final framing = SeriesBackgroundSettings.fromJson({
        'fit': 'contain',
        'focalX': .4,
        'zoomPercent': 120,
        'cropRect': crop,
      });
      expect(
        framing,
        const SeriesBackgroundSettings(
          fit: SeriesBackgroundFit.contain,
          focalX: .4,
          zoomPercent: 120,
        ),
      );
      expect(framing.toJson(), isNot(contains('cropRect')));
    }
  });

  test('legacy artwork gains framing without rewriting its image', () async {
    final uri = await store.importBytes(first, _artwork(160, 90));
    final image = File.fromUri(uri);
    final bytes = await image.readAsBytes();
    final modified = await image.lastModified();
    final manifest = File(p.join(image.parent.path, 'background.json'));
    await manifest.writeAsString(
      jsonEncode({'version': 1, 'asset': p.basename(image.path)}),
    );
    final legacy = await store.loadSelection(first);
    expect(legacy.mode, SeriesBackgroundMode.image);
    expect(legacy.settings, SeriesBackgroundSettings.legacy);
    expect(legacy.settings.zoomPercent, 100);
    expect(legacy.settings.cropRect, isNull);
    expect(legacy.source, isNull);

    final v2 = SeriesBackgroundManifest(
      mode: SeriesBackgroundMode.image,
      asset: p.basename(image.path),
      settings: SeriesBackgroundSettings.legacy,
    );
    await manifest.writeAsString(jsonEncode(v2.toJson()));
    expect((await store.loadSelection(first)).settings.zoomPercent, 100);

    const settings = SeriesBackgroundSettings(
      focalX: -1,
      focalY: 1,
      zoomPercent: 121,
    );
    final changed = await store.updateSettings(first, settings);
    expect(changed.uri, uri);
    expect(changed.settings, settings);
    expect(await image.readAsBytes(), bytes);
    expect(await image.lastModified(), modified);
    expect(await store.loadSelection(first), changed);
    final map = jsonDecode(await manifest.readAsString()) as Map;
    expect(map['version'], 2);
    expect((map['settings'] as Map)['zoomPercent'], 121);
  });

  test(
    'gradient choice persists without artwork and reset restores automatic',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      final other = await store.importBytes(second, _artwork(160, 90));
      const gradient = SeriesBackgroundSelection(
        mode: SeriesBackgroundMode.gradient,
      );
      expect(await store.useGradient(first), gradient);
      expect(await File.fromUri(old).exists(), isFalse);
      expect(await store.load(first), isNull);
      expect(await store.loadSelection(first), gradient);
      expect(await store.load(second), other);
      expect(
        _seriesDirectory(
          directory,
          first,
        ).listSync().map((file) => p.basename(file.path)),
        ['background.json'],
      );
      await expectLater(
        store.updateSettings(first, const SeriesBackgroundSettings()),
        throwsStateError,
      );
      expect(await store.loadSelection(first), gradient);
      await store.dispose();
      final reopened = SeriesBackgroundStore(directory);
      addTearDown(reopened.dispose);
      expect(await reopened.loadSelection(first), gradient);
      await reopened.reset(first);
      expect(
        await reopened.loadSelection(first),
        const SeriesBackgroundSelection(),
      );
      expect(await reopened.load(second), other);
    },
  );

  test('invalid attribution cannot replace a committed selection', () async {
    final old = await store.importBytes(first, _artwork(160, 90));
    for (final uri in [
      'file:///private/image.png',
      'http://example.org/image.png',
      'https://user:secret@example.org/image.png',
      'https://example.org/image.png?token=secret',
      'https://localhost/image.png',
      'https://127.0.0.1/image.png',
    ]) {
      await expectLater(
        store.importBytes(
          first,
          _artwork(160, 90),
          source: SeriesBackgroundSource(
            provider: 'Example',
            title: 'Image',
            imageUri: Uri.parse(uri),
          ),
        ),
        throwsFormatException,
      );
      expect(await store.load(first), old);
    }
    expect(_seriesDirectory(directory, first).listSync(), hasLength(2));
  });

  test(
    'malformed framing is bounded and unsafe source data is discarded',
    () async {
      final uri = await store.importBytes(first, _artwork(160, 90));
      final manifest = File(
        p.join(File.fromUri(uri).parent.path, 'background.json'),
      );
      await manifest.writeAsString(
        jsonEncode({
          'version': 2,
          'mode': 'image',
          'asset': p.basename(File.fromUri(uri).path),
          'settings': {
            'fit': 'unknown',
            'focalX': 400,
            'focalY': -400,
            'zoomPercent': 400,
          },
          'source': {
            'provider': 'Example',
            'title': 'Image',
            'pageUri': 'https://example.org/art?password=secret',
          },
        }),
      );
      final loaded = await store.loadSelection(first);
      expect(loaded.uri, uri);
      expect(loaded.settings.fit, SeriesBackgroundFit.cover);
      expect(loaded.settings.focalX, 1);
      expect(loaded.settings.focalY, -1);
      expect(loaded.settings.zoomPercent, 130);
      expect(loaded.source, isNull);
      final changed = await store.updateSettings(
        first,
        SeriesBackgroundSettings(focalX: double.nan, focalY: double.infinity),
      );
      expect(changed.settings, const SeriesBackgroundSettings());
      expect(await manifest.readAsString(), isNot(contains('secret')));
    },
  );

  test('a malformed gradient cannot reference or delete an image', () async {
    final uri = await store.importBytes(first, _artwork(160, 90));
    final file = File.fromUri(uri);
    final manifest = File(p.join(file.parent.path, 'background.json'));
    await manifest.writeAsString(
      jsonEncode({
        'version': 2,
        'mode': 'gradient',
        'asset': p.basename(file.path),
      }),
    );
    expect(await store.loadSelection(first), const SeriesBackgroundSelection());
    await store.reset(first);
    expect(await file.exists(), isTrue);
  });

  for (final (label, width, height, outputWidth, outputHeight) in [
    ('landscape', 2400, 1200, 1600, 800),
    ('portrait', 1200, 2400, 800, 1600),
    ('small landscape', 320, 180, 320, 180),
  ]) {
    test(
      '$label stays uncropped and persists without the original file',
      () async {
        final source = await File(
          p.join(directory.path, 'selected.png'),
        ).writeAsBytes(_artwork(width, height));
        final uri = await store.importFile(first, source);
        expect(uri, isNot(source.uri));
        final saved = img.decodePng(await File.fromUri(uri).readAsBytes())!;
        expect([saved.width, saved.height], [outputWidth, outputHeight]);
        // Contrasting edges survive, proving that the importer did not crop a
        // wide selection to a vertical cover or cut away the top/bottom.
        expect(saved.getPixel(0, 0).r.toInt(), greaterThan(200));
        expect(
          saved.getPixel(saved.width - 1, saved.height - 1).b.toInt(),
          greaterThan(200),
        );
        await source.delete();
        await store.dispose();
        final reopened = SeriesBackgroundStore(directory);
        addTearDown(reopened.dispose);
        expect(await reopened.load(first), uri);
        expect(await reopened.load(second), isNull);
      },
    );
  }

  test(
    'replacement and reset touch only that series managed artwork',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      final other = await store.importBytes(second, _artwork(160, 90));
      final replacement = await store.importBytes(first, _artwork(160, 90));
      expect(replacement, isNot(old));
      expect(await File.fromUri(old).exists(), isFalse);
      expect(await File.fromUri(replacement).exists(), isTrue);
      expect(await File.fromUri(other).exists(), isTrue);
      await store.reset(first);
      expect(await store.load(first), isNull);
      expect(await File.fromUri(replacement).exists(), isFalse);
      expect(await store.load(second), other);
      expect(await File.fromUri(other).exists(), isTrue);
    },
  );

  test(
    'invalid input and failed external reads preserve the previous choice',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      for (final invalid in [
        Uint8List(0),
        Uint8List.fromList([1, 2, 3]),
      ]) {
        await expectLater(store.importBytes(first, invalid), throwsA(anything));
        expect(await store.load(first), old);
      }
      await expectLater(
        store.importFile(first, File(p.join(directory.path, 'missing.png'))),
        throwsA(isA<FileSystemException>()),
      );
      expect(await store.load(first), old);
      expect(await File.fromUri(old).exists(), isTrue);
    },
  );

  test('oversized files are rejected before reading their contents', () async {
    final old = await store.importBytes(first, _artwork(160, 90));
    final file = File(p.join(directory.path, 'oversized.png'));
    final handle = await file.open(mode: FileMode.write);
    try {
      await handle.truncate(SeriesBackgroundStore.maxInputBytes + 1);
    } finally {
      await handle.close();
    }
    await expectLater(store.importFile(first, file), throwsFormatException);
    expect(await store.load(first), old);
  });

  test(
    'extreme source dimensions are rejected before decoding a frame',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      await expectLater(
        store.importBytes(
          first,
          _artwork(SeriesBackgroundStore.maxSourceEdge + 1, 1),
        ),
        throwsFormatException,
      );
      expect(await store.load(first), old);
    },
  );

  test(
    'corrupt manifests and external paths safely fall back without deleting outsiders',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      final seriesDirectory = _seriesDirectory(directory, first);
      final manifest = File(p.join(seriesDirectory.path, 'background.json'));
      final outside = await File(
        p.join(directory.path, 'outside.png'),
      ).writeAsBytes(_artwork(16, 9));
      for (final value in [
        '{bad json',
        jsonEncode({'version': 1, 'asset': outside.path}),
        jsonEncode({'version': 1, 'asset': '../../outside.png'}),
        jsonEncode({'version': 2, 'asset': p.basename(File.fromUri(old).path)}),
      ]) {
        await manifest.writeAsString(value);
        expect(await store.load(first), isNull);
      }
      await store.reset(first);
      expect(await outside.exists(), isTrue);
      expect(await File.fromUri(old).exists(), isTrue);
    },
  );

  test(
    'missing managed artwork falls back and a new choice repairs it',
    () async {
      final old = await store.importBytes(first, _artwork(160, 90));
      await File.fromUri(old).delete();
      expect(await store.load(first), isNull);
      final replacement = await store.importBytes(first, _artwork(180, 100));
      expect(await store.load(first), replacement);
    },
  );

  test(
    'managed asset symlinks do not read or delete external artwork',
    () async {
      final selected = await store.importBytes(first, _artwork(160, 90));
      final outside = await File(
        p.join(directory.path, 'external.png'),
      ).writeAsBytes(_artwork(16, 9));
      final selectedFile = File.fromUri(selected);
      await selectedFile.delete();
      await Link(selectedFile.path).create(outside.path);
      expect(await store.load(first), isNull);
      await store.reset(first);
      expect(await outside.exists(), isTrue);
    },
  );

  for (final linkRoot in [true, false]) {
    test(
      '${linkRoot ? 'background root' : 'series directory'} symlink blocks reads, writes and resets',
      () async {
        final selected = await store.importBytes(first, _artwork(160, 90));
        final original = linkRoot
            ? Directory(p.join(directory.path, 'series_backgrounds'))
            : _seriesDirectory(directory, first);
        final outside = Directory(
          p.join(directory.path, 'outside-backgrounds'),
        );
        final relativeAsset = p.relative(
          File.fromUri(selected).path,
          from: original.path,
        );
        await original.rename(outside.path);
        await Link(original.path).create(outside.path);
        final outsideAsset = File(p.join(outside.path, relativeAsset));
        final originalBytes = await outsideAsset.readAsBytes();
        final originalPaths = (await outside.list(recursive: true).toList())
            .map((entry) => entry.path)
            .toSet();
        expect(await store.load(first), isNull);
        await expectLater(
          store.importBytes(first, _artwork(180, 100)),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          store.reset(first),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          store.updateSettings(first, const SeriesBackgroundSettings()),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          store.useGradient(first),
          throwsA(isA<FileSystemException>()),
        );
        expect(await outsideAsset.readAsBytes(), originalBytes);
        expect(
          (await outside.list(recursive: true).toList())
              .map((entry) => entry.path)
              .toSet(),
          originalPaths,
        );
        await Link(original.path).delete();
        await outside.rename(original.path);
        expect(await store.load(first), selected);
      },
    );
  }

  test(
    'relative manifests survive moving the application support directory',
    () async {
      final original = await store.importBytes(first, _artwork(160, 90));
      await store.dispose();
      final moved = Directory(p.join(directory.path, 'relocated'));
      await moved.create();
      await Directory(
        p.join(directory.path, 'series_backgrounds'),
      ).rename(p.join(moved.path, 'series_backgrounds'));
      final reopened = SeriesBackgroundStore(moved);
      addTearDown(reopened.dispose);
      final restored = (await reopened.load(first))!;
      expect(restored, isNot(original));
      expect(await File.fromUri(restored).exists(), isTrue);
      expect(
        p.basename(File.fromUri(restored).path),
        p.basename(File.fromUri(original).path),
      );
    },
  );

  test(
    'queued imports and reset finish in order and dispose rejects new work',
    () async {
      final firstImport = store.importBytes(first, _artwork(160, 90));
      final secondImport = store.importBytes(first, _artwork(200, 100));
      final reset = store.reset(first);
      final closed = store.dispose();
      final firstUri = await firstImport;
      final secondUri = await secondImport;
      await reset;
      await closed;
      expect(await File.fromUri(firstUri).exists(), isFalse);
      expect(await File.fromUri(secondUri).exists(), isFalse);
      await expectLater(store.load(first), throwsStateError);
      await expectLater(
        store.importBytes(first, _artwork(16, 9)),
        throwsStateError,
      );
      await expectLater(store.reset(first), throwsStateError);
      await expectLater(store.loadSelection(first), throwsStateError);
      await expectLater(
        store.updateSettings(first, const SeriesBackgroundSettings()),
        throwsStateError,
      );
      await expectLater(store.useGradient(first), throwsStateError);
      final reopened = SeriesBackgroundStore(directory);
      addTearDown(reopened.dispose);
      expect(await reopened.load(first), isNull);
    },
  );
}

Directory _seriesDirectory(Directory root, SeriesId id) => Directory(
  p.join(
    root.path,
    'series_backgrounds',
    sha256.convert(utf8.encode(id.value)).toString(),
  ),
);

Uint8List _artwork(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(240, 30, 30));
  img.fillRect(
    image,
    x1: width ~/ 2,
    y1: height ~/ 2,
    x2: width - 1,
    y2: height - 1,
    color: img.ColorRgb8(30, 30, 240),
  );
  return img.encodePng(image);
}
