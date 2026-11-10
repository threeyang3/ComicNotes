import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'stale native close cannot end a reopened menu session',
    (tester) async {
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      const channel = MethodChannel('comicnotes/native-glass/992');
      final updates = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'update') updates.add(call.arguments as Map);
        return null;
      });
      addTearDown(() {
        CNNativeGlass.available = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      late StateSetter refresh;
      var revision = 0;
      final selections = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                final current = revision;
                return CNGlass(
                  child: CNPopupMenuButton<int>(
                    onSelected: selections.add,
                    itemBuilder: (_) => [
                      PopupMenuItem(value: current, child: Text('笔记 $current')),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      tester.widget<AppKitView>(find.byType(AppKitView)).onPlatformViewCreated!(
        992,
      );
      Future<void> send(String method, Map<String, Object?> args) =>
          messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, args),
            ),
            (_) {},
          );
      await send('menuOpened', {'id': '0', 'session': 1});
      refresh(() => revision = 1);
      await tester.pump();
      await send('menuOpened', {'id': '0', 'session': 2});
      await send('menuClosed', {'id': '0', 'session': 1});
      final activeAfterStaleClose = CNModalActivity.active.value;
      final updatesAfterStaleClose = updates.length;
      await send('action', {'id': '0:0', 'menuId': '0', 'session': 1});
      final staleSelections = selections.length;
      await send('action', {'id': '0:0', 'menuId': '0', 'session': 2});
      await send('menuClosed', {'id': '0', 'session': 2, 'selected': true});
      expect(activeAfterStaleClose, isTrue);
      expect(updatesAfterStaleClose, 0);
      expect(staleSelections, 0);
      // Native controls have not received the deferred item replacement yet.
      expect(selections, [0]);
      expect(updates, hasLength(1));
      expect(CNModalActivity.active.value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'tracked native menu keeps its identity through rebuild and always releases activity',
    (tester) async {
      CNNativeGlass.available = true;
      addTearDown(() => CNNativeGlass.available = false);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      const channel = MethodChannel('comicnotes/native-glass/991');
      final updates = <Map>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'update') updates.add(call.arguments as Map);
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      late StateSetter refresh;
      var revision = 0, cancelled = 0;
      var throwOnCancel = false;
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                final current = revision;
                return CNGlass(
                  child: CNPopupMenuButton<String>(
                    tooltip: '书架',
                    onSelected: (value) => selected = '$current:$value',
                    onCanceled: () {
                      cancelled++;
                      if (throwOnCancel) throw StateError('cancel handler');
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'shelf-$current',
                        child: Row(
                          children: [Flexible(child: Text('书架 $current'))],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      expect(
        ((view.creationParams! as Map)['items'] as List)
            .single['options'][0]['label'],
        '书架 0',
      );
      view.onPlatformViewCreated!(991);
      Future<void> send(String method, Map<String, Object?> args) async {
        Object? error;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          ),
          (reply) {
            if (reply != null) {
              try {
                const StandardMethodCodec().decodeEnvelope(reply);
              } catch (value) {
                error = value;
              }
            }
          },
        );
        if (error != null) throw error!;
      }

      await send('menuOpened', {'id': '0'});
      expect(CNModalActivity.active.value, isTrue);
      refresh(() => revision = 1);
      await tester.pump();
      expect(updates, isEmpty);
      await send('action', {'id': '0:0'});
      expect(selected, '0:shelf-0');
      await send('menuClosed', {'id': '0', 'selected': true});
      expect(CNModalActivity.active.value, isFalse);
      expect(cancelled, 0);
      expect(updates, hasLength(1));
      expect(
        ((updates.single['items'] as List).single['options'] as List)
            .single['label'],
        '书架 1',
      );

      await send('menuOpened', {'id': '0'});
      refresh(() => revision = 2);
      await tester.pump();
      throwOnCancel = true;
      await expectLater(
        send('menuClosed', {'id': '0', 'selected': false}),
        throwsA(isA<PlatformException>()),
      );
      expect(CNModalActivity.active.value, isFalse);
      expect(cancelled, 1);
      expect(updates, hasLength(2));
      await send('menuOpened', {'id': '0'});
      expect(CNModalActivity.active.value, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(CNModalActivity.active.value, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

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
                IconButton(
                  tooltip: '返回笔记',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.square_stack),
                ),
                IconButton(
                  tooltip: '更多操作',
                  onPressed: () {},
                  icon: const Icon(CupertinoIcons.ellipsis_circle),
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
        'square.stack',
        'ellipsis.circle',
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
