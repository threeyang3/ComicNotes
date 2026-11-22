import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => CNNativeGlass.available = true);
  tearDown(() => CNNativeGlass.available = false);

  testWidgets(
    'iPad glass keeps Flutter input and respects accessibility',
    (tester) async {
      final allowed = CNNativeGlass.systemAllowsGlass;
      final originalPermission = allowed.value;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        allowed.value = originalPermission;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      var taps = 0;
      Future<void> show({bool enabled = true, bool highContrast = false}) =>
          tester.pumpWidget(
            MaterialApp(
              theme: CNTheme.light(),
              home: MediaQuery(
                data: MediaQueryData(highContrast: highContrast),
                child: Scaffold(
                  body: CNLiquidGlassScope(
                    enabled: enabled,
                    child: CNLiquidGlass(
                      radius: 18,
                      child: CNGlass(
                        background: false,
                        child: IconButton(
                          tooltip: '搜索',
                          onPressed: () => taps++,
                          icon: const Icon(Icons.search),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

      allowed.value = true;
      await show();
      final view = find.byType(UiKitView);
      expect(
        tester.widget<UiKitView>(view).viewType,
        'comicnotes/ipad-native-glass',
      );
      expect(tester.widget<UiKitView>(view).creationParams, {'radius': 18.0});
      expect(find.byType(AppKitView), findsNothing);
      await tester.tap(find.byTooltip('搜索'));

      allowed.value = false;
      await tester.pump();
      expect(view, findsNothing);
      await tester.tap(find.byTooltip('搜索'));
      expect(taps, 2);

      allowed.value = true;
      await show(highContrast: true);
      expect(view, findsNothing);
      await show(enabled: false);
      expect(view, findsNothing);
      await show();
      expect(view, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('glass never converts typed popup menus into native tracking', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: CNGlass(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '普通操作',
                  onPressed: () {},
                  icon: const Icon(Icons.add),
                ),
                CNPopupMenuButton<int>(
                  tooltip: '卷册操作',
                  onSelected: selections.add,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 7, child: Text('编辑本卷')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(AppKitView), findsNothing);
    await tester.tap(find.byTooltip('卷册操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑本卷'));
    await tester.pumpAndSettle();
    expect(selections, [7]);
    expect(CNModalActivity.active.value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plain PopupMenuButton also keeps its Flutter typed callback', (
    tester,
  ) async {
    String? selection;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: CNGlass(
            background: false,
            child: PopupMenuButton<String>(
              tooltip: '排序',
              onSelected: (value) => selection = value,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'title', child: Text('按书名')),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(AppKitView), findsNothing);
    await tester.tap(find.byTooltip('排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按书名'));
    await tester.pumpAndSettle();
    expect(selection, 'title');
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu values and callbacks stay paired across a rebuild', (
    tester,
  ) async {
    late StateSetter refresh;
    var revision = 0;
    final selections = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              final openedRevision = revision;
              return CNGlass(
                child: CNPopupMenuButton<String>(
                  tooltip: '书架',
                  onSelected: (value) =>
                      selections.add('$openedRevision:$value'),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'shelf-$openedRevision',
                      child: Text('书架 $openedRevision'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('书架'));
    await tester.pumpAndSettle();
    refresh(() => revision = 1);
    await tester.pump();
    expect(find.text('书架 0'), findsOneWidget);
    await tester.tap(find.text('书架 0'));
    await tester.pumpAndSettle();
    expect(selections, ['0:shelf-0']);
    await tester.tap(find.byTooltip('书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书架 1'));
    await tester.pumpAndSettle();
    expect(selections, ['0:shelf-0', '1:shelf-1']);
    expect(CNModalActivity.active.value, isFalse);
  });

  testWidgets(
    'pure native buttons retain SF Symbols, state and dispatch',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      var clicks = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CNGlass(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '查看整页',
                    onPressed: () => clicks++,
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
                    icon: const CNSystemSymbol(
                      'note.text',
                      fallback: CupertinoIcons.doc_text,
                      size: 20,
                    ),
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
                  const IconButton(
                    tooltip: '暂不可用',
                    onPressed: null,
                    icon: Icon(CupertinoIcons.square_stack),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      final items = (view.creationParams! as Map)['items'] as List;
      expect(
        [for (final item in items) item['symbol']],
        [
          'viewfinder',
          'photo.on.rectangle',
          'note.text',
          'eye',
          'checklist',
          'xmark',
          'square.stack',
        ],
      );
      expect(items[2]['fallbackSymbol'], 'doc.text');
      expect(items[2]['symbolSize'], 20);
      expect(items[5]['selected'], isTrue);
      expect(items[6]['enabled'], isFalse);
      view.onPlatformViewCreated!(123);
      await _send(tester, 'comicnotes/native-glass/123', 'action', {'id': '0'});
      expect(clicks, 1);
      await _send(tester, 'comicnotes/native-glass/123', 'action', {'id': '6'});
      expect(clicks, 1);
      // Menu lifecycle messages no longer acquire a global modal lock.
      await _send(tester, 'comicnotes/native-glass/123', 'menuOpened', {
        'id': '0',
        'session': 1,
      });
      expect(CNModalActivity.active.value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'native preview slider keeps preview separate from committing',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      final previews = <double?>[],
          changed = <double>[],
          committed = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CNGlass(
              child: CNPreviewSlider(
                value: .5,
                onChanged: changed.add,
                onChangeEnd: committed.add,
                onPreview: previews.add,
              ),
            ),
          ),
        ),
      );
      tester.widget<AppKitView>(find.byType(AppKitView)).onPlatformViewCreated!(
        124,
      );
      await _send(tester, 'comicnotes/native-glass/124', 'action', {
        'id': '0:preview',
        'value': .8,
      });
      expect(previews, [.8]);
      expect(changed, isEmpty);
      await _send(tester, 'comicnotes/native-glass/124', 'action', {
        'id': '0',
        'value': .8,
      });
      expect(changed, [.8]);
      expect(committed, [.8]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<void> _send(
  WidgetTester tester,
  String channel,
  String method,
  Object args,
) async {
  // ignore: deprecated_member_use
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    channel,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
    (reply) {
      if (reply != null) const StandardMethodCodec().decodeEnvelope(reply);
    },
  );
  await tester.pump();
}
