import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'plain native volume control uses SF Symbols and dispatches menu actions',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      CNNativeGlass.available = true;
      addTearDown(() {
        CNNativeGlass.available = false;
        debugDefaultTargetPlatformOverride = null;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        );
      });
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CNGlass(
              background: false,
              child: PopupMenuButton<String>(
                tooltip: '卷册操作',
                icon: const Icon(CupertinoIcons.ellipsis),
                onSelected: (value) => selected = value,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'edition',
                    child: Row(
                      children: [
                        Icon(CupertinoIcons.doc_on_doc),
                        Text('设置文件版本'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      final params = view.creationParams! as Map;
      expect(params['background'], isFalse);
      expect(tester.getSize(find.byType(AppKitView)), const Size(34, 34));
      final item = (params['items'] as List).single;
      expect(item['symbol'], 'ellipsis');
      final option = (item['options'] as List).single;
      expect(option['label'], '设置文件版本');
      expect(option['symbol'], 'doc.on.doc');
      view.onPlatformViewCreated!(124);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'comicnotes/native-glass/124',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': option['id']}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(selected, 'edition');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('native controls retain symbols, selection and disabled states', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    CNNativeGlass.available = true;
    addTearDown(() {
      CNNativeGlass.available = false;
      debugDefaultTargetPlatformOverride = null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CNGlass(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  tooltip: '排序',
                  onSelected: (value) => selected = value,
                  icon: const Icon(CupertinoIcons.arrow_up_arrow_down),
                  itemBuilder: (_) => [
                    CNCheckedMenuItem(
                      value: 'title',
                      checked: true,
                      child: const Text('书名'),
                    ),
                    const PopupMenuItem(
                      value: 'off',
                      enabled: false,
                      child: Text('不可用'),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: '查看整页',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.viewfinder),
                ),
                IconButton(
                  tooltip: '收藏画面',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.photo_on_rectangle),
                ),
                IconButton(
                  tooltip: '整页笔记',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.doc_text),
                ),
                IconButton(
                  tooltip: '沉浸阅读',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.eye),
                ),
                IconButton(
                  tooltip: '开启多选',
                  onPressed: () {},
                  icon: const Icon(Icons.checklist_rounded),
                ),
                IconButton(
                  tooltip: '退出多选',
                  onPressed: () {},
                  isSelected: true,
                  icon: const Icon(Icons.checklist_rounded),
                  selectedIcon: const Icon(CupertinoIcons.xmark),
                ),
                PopupMenuButton<String>(
                  tooltip: '筛选阅读状态',
                  itemBuilder: (_) => const [],
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Icon(CupertinoIcons.line_horizontal_3_decrease),
                        Text('全部'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final view = tester.widget<AppKitView>(find.byType(AppKitView));
    final params = view.creationParams! as Map;
    final items = params['items'] as List;
    expect(
      [for (final item in items) item['symbol']],
      [
        'arrow.up.arrow.down',
        'viewfinder',
        'photo.on.rectangle',
        'doc.text',
        'eye',
        'checklist',
        'xmark',
        'line.3.horizontal.decrease',
      ],
    );
    expect(items[6]['selected'], isTrue);
    final options = items.first['options'] as List;
    expect(options[0]['label'], '书名');
    expect(options[0]['checked'], true);
    expect(options[1]['enabled'], false);
    // Exercise the native-to-Dart action, not just menu serialization.
    view.onPlatformViewCreated!(123);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'comicnotes/native-glass/123',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('action', {'id': options[0]['id']}),
      ),
      (reply) {
        if (reply != null) const StandardMethodCodec().decodeEnvelope(reply);
      },
    );
    await tester.pump();
    expect(selected, 'title');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
