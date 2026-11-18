import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/series_background_store.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

// These are actual application captures, with an isolated in-memory library.
// To export them, set MANJIAN_UI_CAPTURE_DIR to a caller-owned temporary folder.
// Normal test runs create no screenshots or checked-in golden files.
const _mainTitle = '山海来信';
const _mainAuthor = '林间绘舍';
const _description =
    '从北方的群山出发，沿着海岸线送出一封迟到的信。'
    '年轻的邮差和守灯人穿过四季，在陌生的小城里收集关于故乡的故事。'
    '每一次停留，都是一次新的相遇。';
const _captureSize = Size(1400, 1000);
const _fontFamily = '.AppleSystemUIFont';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadPreviewFonts);

  for (final (theme, label) in [
    (ThemeMode.dark, 'dark'),
    (ThemeMode.light, 'light'),
  ]) {
    testWidgets(
      '$label cinematic detail renders the real series route',
      (tester) async {
        final fixture = await _mount(tester, theme);
        await _tap(tester, find.text('媒体库'));
        await _tap(
          tester,
          find.byKey(const ValueKey('media-poster-preview-0')),
        );
        await _settleCovers(tester);

        expect(find.byType(SeriesCinematicHero), findsOneWidget);
        expect(find.byType(SeriesVolumeRail), findsOneWidget);
        expect(
          tester
              .widget<SeriesDetailHeader>(find.byType(SeriesDetailHeader))
              .summary
              .series
              .author,
          _mainAuthor,
        );
        expect(
          find.descendant(
            of: find.byType(SeriesDetailHeader),
            matching: find.textContaining('第 84 / 180 页'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('从北方的群山出发'), findsOneWidget);
        expect(
          tester
              .widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail))
              .itemCount,
          10,
        );
        expect(fixture.openCount, 0);
        expect(fixture.metadata.calls, 0);
        expect(tester.takeException(), isNull);
        await _capture(tester, fixture.boundary, 'series-cinematic-$label.png');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      '$label detail restores a separate landscape background without changing its cover',
      (tester) async {
        final fixture = await _mount(tester, theme, withCustomBackground: true);
        final originalCover = fixture.catalog
            .findSeries(const SeriesId('preview-0'))!
            .coverUri;
        await _tap(tester, find.text('媒体库'));
        Future<void> openSeries() async {
          await _tap(
            tester,
            find.byKey(const ValueKey('media-poster-preview-0')),
          );
          await tester.runAsync(() async {
            for (var attempt = 0; attempt < 100; attempt++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await tester.pump();
              if (tester
                      .widget<SeriesCinematicHero>(
                        find.byType(SeriesCinematicHero),
                      )
                      .backgroundUri !=
                  null) {
                return;
              }
            }
          });
          await _settleCovers(tester);
          expect(
            tester
                .widget<SeriesCinematicHero>(find.byType(SeriesCinematicHero))
                .backgroundUri,
            fixture.backgroundUri,
          );
        }

        await openSeries();
        expect(
          fixture.catalog.findSeries(const SeriesId('preview-0'))!.coverUri,
          originalCover,
        );
        await _capture(
          tester,
          fixture.boundary,
          'series-custom-background-$label.png',
        );

        if (theme == ThemeMode.dark) {
          // Close and reopen the real route: the preference must be restored
          // from the series store rather than an in-memory route field.
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.byType(MediaLibraryScreen), findsOneWidget);
          await openSeries();
          await _tap(tester, find.text('作品资料'));
          await _tap(
            tester,
            find.ancestor(
              of: find.text('作品背景…'),
              matching: find.byWidgetPredicate(
                (widget) => widget is PopupMenuItem<Object?>,
              ),
            ),
          );
          expect(find.text('恢复自动'), findsOneWidget);
          await tester.tap(find.text('恢复自动'));
          await tester.runAsync(() async {
            for (var attempt = 0; attempt < 200; attempt++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              // Advance the dialog's reverse transition as well as real I/O.
              await tester.pump(const Duration(milliseconds: 16));
              if (find.text('恢复自动').evaluate().isEmpty) return;
            }
            fail('The background reset did not complete');
          });
          await _settleCovers(tester);
          expect(
            tester
                .widget<SeriesCinematicHero>(find.byType(SeriesCinematicHero))
                .backgroundUri,
            isNull,
          );
          final saved = await tester.runAsync(() async {
            final store = SeriesBackgroundStore(fixture.directory);
            try {
              return await store.load(const SeriesId('preview-0'));
            } finally {
              await store.dispose();
            }
          });
          expect(saved, isNull);
        }
        expect(
          fixture.catalog.findSeries(const SeriesId('preview-0'))!.coverUri,
          originalCover,
        );
        expect(fixture.openCount, 0);
        expect(fixture.metadata.calls, 0);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'the original home remains a separate destination from the media library',
    (tester) async {
      final fixture = await _mount(
        tester,
        ThemeMode.light,
        startupPage: AppStartupPage.home,
      );
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(find.text('继续阅读'), findsWidgets);
      expect(find.text('最近加入'), findsOneWidget);
      await _settleCovers(tester);
      await _capture(tester, fixture.boundary, 'home-light.png');

      await _tap(tester, find.text('媒体库'));
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.byType(LibraryHome), findsNothing);
      await _tap(tester, find.text('主页'));
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(fixture.openCount, 0);
      expect(fixture.metadata.calls, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'light media library renders real filters and poster cards',
    (tester) async {
      final fixture = await _mount(tester, ThemeMode.light);
      await _tap(tester, find.text('媒体库'));
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.text('12 部作品'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('media-tag-奇幻')));
      expect(find.text('5 部作品'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('media-clear-filters')));
      await _tap(tester, find.byKey(const ValueKey('media-sort-rating')));
      // ensureVisible scrolls each tapped control into view; the capture should
      // show the complete search/category/filter header from its initial offset.
      tester
          .widget<CustomScrollView>(
            find.byKey(const ValueKey('media-library-scroll')),
          )
          .controller!
          .jumpTo(0);
      await _settleCovers(tester);

      expect(find.text('12 部作品'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('media-search')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('media-category-all')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('media-year-2026')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('media-status-ongoing')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('media-poster-preview-0')),
        findsOneWidget,
      );
      expect(fixture.openCount, 0);
      expect(fixture.metadata.calls, 0);
      expect(tester.takeException(), isNull);
      await _capture(tester, fixture.boundary, 'media-library-light.png');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<_VisualFixture> _mount(
  WidgetTester tester,
  ThemeMode theme, {
  AppStartupPage startupPage = AppStartupPage.library,
  bool withCustomBackground = false,
}) async {
  tester.view.physicalSize = _captureSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final directory = Directory.systemTemp.createTempSync('manjian-ui-preview-');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  final fixture = _VisualFixture(directory, theme);
  fixture.preferences.setStartupPage(startupPage);
  addTearDown(fixture.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
  await tester.runAsync(fixture.seed);
  if (withCustomBackground) await tester.runAsync(fixture.seedBackground);
  await tester.pumpWidget(
    RepaintBoundary(
      key: fixture.boundary,
      child: ComicNotesApp(
        documentsDirectory: withCustomBackground
            ? '${directory.path}/documents'
            : null,
        catalog: fixture.catalog,
        sources: fixture.sources,
        appPreferences: fixture.preferences,
        openDocument: (id) async {
          fixture.openCount++;
          throw const ComicDocumentException(
            'Preview navigation must not read document contents',
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _settleCovers(WidgetTester tester) async {
  // File reads and codec callbacks need real async time under widget tests.
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 120; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      final images = find
          .byType(RawImage)
          .evaluate()
          .map((element) => element.renderObject);
      final covers = find.byType(ComicCover).evaluate().length;
      if (covers >= 5 &&
          images.length >= covers &&
          images.every(
            (image) => image is RenderImage && image.image != null,
          )) {
        return;
      }
    }
    fail('The preview covers did not finish decoding');
  });
  await tester.pumpAndSettle();
  await _applySystemFontFallback(tester);
}

Future<void> _applySystemFontFallback(WidgetTester tester) async {
  // In native apps, a null font family uses the system font. The widget-test
  // engine instead resolves it to its built-in Ahem face, which registering
  // another font under the same name cannot replace. Supply only that missing
  // fallback on the real paragraphs, then lay out the actual UI again. Child
  // spans retain their own explicit families (including icon fonts), styles,
  // recognizers and semantics; no text or application widget is substituted.
  for (final paragraph
      in tester.allRenderObjects.whereType<RenderParagraph>()) {
    final span = paragraph.text;
    if (span is! TextSpan || span.style?.fontFamily != null) continue;
    paragraph.text = TextSpan(
      text: span.text,
      children: span.children,
      style: (span.style ?? const TextStyle()).copyWith(
        fontFamily: _fontFamily,
      ),
      recognizer: span.recognizer,
      mouseCursor: span.mouseCursor,
      onEnter: span.onEnter,
      onExit: span.onExit,
      semanticsLabel: span.semanticsLabel,
      semanticsIdentifier: span.semanticsIdentifier,
      locale: span.locale,
      spellOut: span.spellOut,
    );
  }
  await tester.pump();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final destination = Platform.environment['MANJIAN_UI_CAPTURE_DIR'];
  if (destination == null || destination.trim().isEmpty) return;
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(destination)..createSync(recursive: true);
      File('${directory.path}${Platform.pathSeparator}$name').writeAsBytesSync(
        bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadPreviewFonts() async {
  final custom = Platform.environment['MANJIAN_UI_FONT_PATH'];
  final candidates = [
    if (custom != null && custom.trim().isNotEmpty) custom,
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/System/Library/Fonts/PingFang.ttc',
    '/System/Library/Fonts/STHeiti Light.ttc',
    r'C:\Windows\Fonts\msyh.ttc',
  ];
  final path = candidates.where((path) => File(path).existsSync()).firstOrNull;
  if (path == null) {
    final capture = Platform.environment['MANJIAN_UI_CAPTURE_DIR'];
    if (capture != null && capture.trim().isNotEmpty) {
      fail('Set MANJIAN_UI_FONT_PATH to a Chinese font before exporting PNGs');
    }
  } else {
    final bytes = ByteData.sublistView(File(path).readAsBytesSync());
    // Load the actual Material, Linux, design-system and Cupertino families.
    // Fontless native controls receive the same family during the final render
    // pass because the engine's built-in Ahem default cannot be re-registered.
    for (final family in [
      _fontFamily,
      'Roboto',
      'sans-serif',
      'Arial',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ]) {
      final font = FontLoader(family)..addFont(Future.value(bytes));
      await font.load();
    }
  }
  for (final asset in {
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    'packages/cupertino_icons/CupertinoIcons':
        'packages/cupertino_icons/assets/CupertinoIcons.ttf',
  }.entries) {
    await (FontLoader(asset.key)..addFont(rootBundle.load(asset.value))).load();
  }
}

class _VisualFixture {
  _VisualFixture(this.directory, ThemeMode theme) {
    final database = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(database);
    store = DiscoveryStore(database);
    final registry = SourceRegistry([const LocalStorageSource()]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: (_) async {},
    );
    sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: importer,
      describeSources: () => const [],
      discovery: ComicDiscovery(
        store: store,
        registry: registry,
        catalog: catalog,
        importer: importer,
        metadata: metadata,
      ),
    );
    preferences
      ..setTheme(theme)
      ..setLiquidGlass(false)
      ..setStartupPage(AppStartupPage.library)
      ..setSeriesDetailStyle(SeriesDetailStyle.cinematic)
      ..setSeriesCinematicVolumeLayout(SeriesVolumeLayout.galleryMedium)
      ..setSeriesDescriptionPosition(SeriesInfoPosition.aboveVolumes)
      ..setSeriesResourceOverviewPosition(SeriesInfoPosition.belowVolumes)
      ..setMediaLibraryCoverWidth(160);
  }

  final Directory directory;
  final GlobalKey boundary = GlobalKey();
  final AppPreferencesStore preferences = AppPreferencesStore();
  final _NoNetworkMetadata metadata = _NoNetworkMetadata();
  late final SqliteLibraryCatalog catalog;
  late final DiscoveryStore store;
  late final SourcesController sources;
  int openCount = 0;
  Uri? backgroundUri;

  Future<void> seedBackground() async {
    await Directory('${directory.path}/documents').create();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const size = Size(1600, 900);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 900), [
          const Color(0xFF9DB9B2),
          const Color(0xFF264F5B),
        ]),
    );
    canvas.drawCircle(
      const Offset(1260, 205),
      84,
      Paint()..color = const Color(0xFFF0D2A0),
    );
    for (var layer = 0; layer < 4; layer++) {
      final base = 450.0 + layer * 115;
      final mountain = Path()..moveTo(0, base);
      for (var point = 0; point <= 8; point++) {
        mountain.lineTo(
          point * 240,
          base - 130 + ((point + layer * 2) % 3) * 100,
        );
      }
      mountain
        ..lineTo(1600, 900)
        ..lineTo(0, 900)
        ..close();
      canvas.drawPath(
        mountain,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF80A6A3),
            const Color(0xFF1D424D),
            layer / 3,
          )!,
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(1600, 900);
    final backgrounds = SeriesBackgroundStore(directory);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      backgroundUri = await backgrounds.importBytes(
        const SeriesId('preview-0'),
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      await backgrounds.dispose();
      image.dispose();
      picture.dispose();
    }
  }

  Future<void> seed() async {
    const titles = [
      _mainTitle,
      '长夜邮局',
      '星河旅人',
      '雨巷拾光',
      '风起海岸',
      '迷雾列车',
      '青空书店',
      '月下航线',
      '旧城新梦',
      '远方日记',
      '林间回声',
      '冬日灯塔',
    ];
    const tags = [
      ['奇幻', '冒险', '治愈'],
      ['悬疑', '日常'],
      ['科幻', '奇幻', '冒险'],
      ['青春', '日常'],
      ['旅行', '治愈'],
      ['奇幻', '悬疑'],
      ['日常', '治愈'],
      ['奇幻', '旅行'],
      ['青春', '城市'],
      ['旅行', '日常'],
      ['奇幻', '自然'],
      ['治愈', '城市'],
    ];
    for (var index = 0; index < titles.length; index++) {
      final id = SeriesId('preview-$index');
      final volumeCount = index == 0 ? 10 : 1;
      final covers = <Uri>[];
      for (var volume = 1; volume <= volumeCount; volume++) {
        final cover = File('${directory.path}/cover-$index-$volume.png');
        await _drawCover(cover, titles[index], index, volume);
        covers.add(cover.uri);
      }
      final date = DateTime.utc(2026, 11, 18 - index);
      final series = Series(
        id: id,
        title: titles[index],
        author: index == 0 ? _mainAuthor : const ['浅川', '青禾', '小舟'][index % 3],
        description: index == 0 ? _description : '一段关于相遇、远行与日常微光的原创故事。',
        coverUri: covers.first,
        publicationStatus: index % 3 == 1
            ? PublicationStatus.completed
            : PublicationStatus.ongoing,
        createdAt: date,
        updatedAt: date,
      );
      for (var volume = 1; volume <= volumeCount; volume++) {
        final documentId = DocumentId('preview-$index-volume-$volume');
        final read = index == 0 && volume <= 2 || index == 4 || index == 8;
        final reading = index == 0 && volume == 3 || index == 2 || index == 6;
        catalog.add(
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId(documentId.value),
              seriesId: id,
              title: '第 $volume 卷',
              number: volume,
              sortOrder: volume,
              releaseDate: DateTime.utc(2026 - index % 7, 3, volume),
              coverUri: covers[volume - 1],
            ),
            document: Document(
              id: documentId,
              format: DocumentFormat.cbz,
              title: '${titles[index]} · 第 $volume 卷',
              pageCount: 180,
              createdAt: date,
              updatedAt: date,
            ),
            edition: '简体中文版',
            editionIsManual: true,
            progress: read || reading
                ? DocumentProgress(
                    documentId: documentId,
                    pageIndex: read ? 179 : 83,
                    completed: read,
                    updatedAt: DateTime.utc(2026, 11, read ? 15 : 18),
                  )
                : null,
          ),
        );
      }
      // Use the same explicit local status edit as a real user. Otherwise
      // metadata without serialization evidence correctly adopts "unknown".
      catalog.saveSeries(series, lockFields: const {'publication_status'});
      store.applyMetadata(id.value, {
        'id': 910000 + index,
        'name': series.title,
        'name_cn': series.title,
        'author': series.author,
        'summary': series.description,
        'aliases': <String>[],
        'tags': tags[index],
        'score': 9.2 - index * .13,
        'votes': 1280 + index * 83,
        'releaseDate': '${2026 - index % 7}-03-01',
        'publisher': '青岸书房',
      });
      expect(
        catalog.findSeries(id)?.publicationStatus,
        series.publicationStatus,
      );
      if (index == 0 || index == 5 || index == 9) {
        catalog.setWantToRead(id, true);
      }
    }
  }

  void dispose() {
    sources.dispose();
    preferences.dispose();
    catalog.close();
  }
}

class _NoNetworkMetadata implements SeriesMetadataProvider {
  int calls = 0;

  Never _unexpected() {
    calls++;
    throw StateError('Visual fixtures must only use saved metadata');
  }

  @override
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false}) =>
      _unexpected();
  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) =>
      _unexpected();
  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) => _unexpected();
}

/// Original geometric artwork for this test; no downloaded or product assets.
Future<void> _drawCover(File file, String title, int index, int volume) async {
  const palettes = [
    [Color(0xFF173D4C), Color(0xFF429D99), Color(0xFFF3D19B)],
    [Color(0xFF392E56), Color(0xFF907693), Color(0xFFE8B888)],
    [Color(0xFF102945), Color(0xFF5D6CA8), Color(0xFFDBB8D6)],
    [Color(0xFF2F4E53), Color(0xFF6A9F9D), Color(0xFFECDBC4)],
    [Color(0xFF234E66), Color(0xFF86BFC3), Color(0xFFF1D5A2)],
    [Color(0xFF45444D), Color(0xFF979987), Color(0xFFE4CAA0)],
  ];
  final palette = palettes[index % palettes.length];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const bounds = Rect.fromLTWH(0, 0, 480, 720);
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(420, 720), [
        palette[0],
        palette[1],
      ]),
  );
  final accent = Paint()..color = palette[2];
  canvas.drawCircle(Offset(325 - volume * 5, 132), 66, accent);

  if (index % 3 == 1) {
    for (var building = 0; building < 8; building++) {
      final height = 130.0 + (building * 47 + volume * 19) % 170;
      final left = building * 68.0 - 12;
      canvas.drawRect(
        Rect.fromLTWH(left, 390 - height, 54, height + 320),
        Paint()..color = Color.lerp(palette[0], palette[1], building / 14)!,
      );
      for (var row = 0; row < 6; row++) {
        for (var column = 0; column < 2; column++) {
          if ((row + column + building) % 3 == 0) continue;
          canvas.drawRect(
            Rect.fromLTWH(
              left + 11 + column * 23,
              408 - height + row * 28,
              8,
              12,
            ),
            Paint()..color = palette[2].withValues(alpha: .65),
          );
        }
      }
    }
  } else {
    for (var layer = 0; layer < 4; layer++) {
      final y = 190.0 + layer * 88;
      final path = Path()..moveTo(-30, y + 140);
      for (var peak = 0; peak < 6; peak++) {
        path.lineTo(
          peak * 110.0 - 30,
          y + ((peak + layer + volume) % 2 == 0 ? -45 : 65),
        );
      }
      path
        ..lineTo(510, 720)
        ..lineTo(-30, 720)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = Color.lerp(palette[1], palette[0], .18 + layer * .21)!,
      );
    }
    if (index % 3 == 2) {
      for (var star = 0; star < 34; star++) {
        final x = (star * 97 + 23) % 470 + 5.0;
        final y = (star * 59 + volume * 9) % 240 + 20.0;
        canvas.drawCircle(
          Offset(x, y),
          star % 4 == 0 ? 2 : 1,
          Paint()..color = Colors.white.withValues(alpha: .7),
        );
      }
      canvas.drawArc(
        const Rect.fromLTWH(120, 45, 310, 190),
        -.5,
        math.pi * 1.3,
        false,
        Paint()
          ..color = palette[2].withValues(alpha: .45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }
  canvas.drawRect(
    const Rect.fromLTWH(0, 430, 480, 290),
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 430),
        const Offset(0, 720),
        [palette[0].withValues(alpha: 0), palette[0]],
      ),
  );

  void label(String value, Offset position, double size, {double spacing = 0}) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontFamily: _fontFamily,
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: spacing,
          color: const Color(0xFFF4F1E6),
          height: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 400);
    painter.paint(canvas, position);
    painter.dispose();
  }

  label(title, const Offset(38, 508), 58, spacing: 2);
  label('一本关于远方与相遇的故事', const Offset(42, 593), 18, spacing: 2);
  canvas.drawLine(
    const Offset(42, 639),
    const Offset(438, 639),
    Paint()
      ..color = palette[2].withValues(alpha: .55)
      ..strokeWidth = 1,
  );
  label('青岸书房  /  原创绘本', const Offset(42, 656), 13, spacing: 2);
  label(volume.toString().padLeft(2, '0'), const Offset(382, 650), 28);

  final picture = recorder.endRecording();
  final image = await picture.toImage(480, 720);
  picture.dispose();
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await file.writeAsBytes(
      png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}
