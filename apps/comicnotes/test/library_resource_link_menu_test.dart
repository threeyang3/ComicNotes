import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('library and detail menus copy stable links without reading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    final clipboard = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final series = Series(id: const SeriesId('series-id'), title: '作品 [A]');
    final volume = Publication(
      id: const PublicationId('volume-id'),
      seriesId: series.id,
      title: '第三卷',
      number: 3,
    );
    final catalog = MemoryLibraryCatalog([
      for (final (id, edition) in [('tw', '台版'), ('jp', '日版')])
        LibraryEntry(
          series: series,
          publication: volume,
          document: Document(
            id: DocumentId(id),
            format: DocumentFormat.cbz,
            pageCount: 4,
          ),
          edition: edition,
          editionIsManual: true,
        ),
    ]);
    final opened = <DocumentId>[];
    void expectMenuIcons() {
      final items = find.byWidgetPredicate((widget) => widget is PopupMenuItem);
      expect(items, findsWidgets);
      for (final item in tester.widgetList<PopupMenuItem<Object?>>(items)) {
        expect(
          find.descendant(of: find.byWidget(item), matching: find.byType(Icon)),
          findsOneWidget,
        );
      }
    }

    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        openDocument: (id) async {
          opened.add(id);
          throw StateError('Copying a resource link must not open the comic.');
        },
      ),
    );
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    final card = find.byType(CNPosterCard);
    expect(card, findsOneWidget);
    final menuGesture = await tester.startGesture(
      tester.getCenter(card),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await menuGesture.up();
    await tester.pumpAndSettle();
    expectMenuIcons();
    await tester.tap(find.text('复制作品链接'));
    await tester.pumpAndSettle();
    expect(clipboard.single, 'manjian://series?v=1&series=series-id');

    await tester.tap(find.text(series.title).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('作品更多操作'));
    await tester.pumpAndSettle();
    expectMenuIcons();
    await tester.tap(find.text('复制 Markdown 链接'));
    await tester.pumpAndSettle();
    expect(
      clipboard.last,
      r'[作品 \[A\] · 作品详情](<manjian://series?v=1&series=series-id>)',
    );

    for (final (id, option) in [('tw', '复制单本首页链接'), ('jp', '复制 Markdown 链接')]) {
      await tester.longPress(find.byKey(ValueKey(DocumentId(id))));
      await tester.pumpAndSettle();
      expectMenuIcons();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }
    expect(clipboard[2], 'manjian://document?v=1&document=tw&open=start');
    expect(
      clipboard[3],
      r'[作品 \[A\] · 第 3 卷 · 日版 · 从首页查阅](<manjian://document?v=1&document=jp&open=start>)',
    );
    expect(opened, isEmpty);
    expect(catalog.entries.every((entry) => entry.progress == null), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the macOS series toolbar dispatches the native menu choice',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final oldGlass = CNNativeGlass.available;
      final oldToolbar = CNCompactWindowToolbar.available;
      CNNativeGlass.available = true;
      CNCompactWindowToolbar.available = true;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        CNNativeGlass.available = oldGlass;
        CNCompactWindowToolbar.available = oldToolbar;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const seriesId = SeriesId('series-id');
      final series = Series(id: seriesId, title: '原生菜单测试作品');
      final catalog = MemoryLibraryCatalog([
        LibraryEntry(
          series: series,
          publication: const Publication(
            id: PublicationId('volume-id'),
            seriesId: seriesId,
            title: '第一卷',
            number: 1,
          ),
          document: Document(
            id: const DocumentId('file'),
            format: DocumentFormat.cbz,
            pageCount: 4,
          ),
        ),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(series.id.value)));
      await tester.pumpAndSettle();

      final menus = [
        for (final view in tester.widgetList<AppKitView>(
          find.byType(AppKitView),
        ))
          for (final item in (view.creationParams as Map)['items'] as List)
            if (item['kind'] == 'menu' && item['label'] == '作品更多操作')
              (view: view, options: item['options'] as List),
      ];
      final menu = menus.single;
      final copy = menu.options.singleWhere((o) => o['label'] == '复制作品链接');
      expect(copy['symbol'], 'link');
      expect(
        menu.options
            .where((item) => item['separator'] != true)
            .map((item) => item['symbol']),
        everyElement(allOf(isA<String>(), isNotEmpty)),
      );
      menu.view.onPlatformViewCreated!(832);
      await messenger.handlePlatformMessage(
        'comicnotes/native-glass/832',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': copy['id']}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(copied, 'manjian://series?v=1&series=series-id');
      expect(catalog.entries.single.progress, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
