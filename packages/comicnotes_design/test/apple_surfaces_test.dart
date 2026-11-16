import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

enum _Command { first, second }

void main() {
  const menu = MethodChannel('comicnotes/context-menu');
  const forms = MethodChannel('comicnotes/forms');
  setUpAll(() async {
    final fontPath = Platform.environment['MANJIAN_UI_ACCEPTANCE_FONT'];
    if (fontPath != null) {
      final font = FontLoader('.AppleSystemUIFont')
        ..addFont(
          File(
            fontPath,
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await font.load();
    }
  });

  testWidgets(
    'context menu rejects overlap and releases its route owner on cancel',
    (tester) async {
      var nativeCalls = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(menu, (
        _,
      ) async {
        nativeCalls++;
        throw StateError('Application menus must not enter native tracking');
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          menu,
          null,
        ),
      );
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: Builder(
              builder: (value) {
                context = value;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      Future<int?> open() => cnShowMenu<int>(
        context: context,
        items: const [PopupMenuItem(value: 7, child: Text('查看笔记'))],
      );
      final first = open();
      expect(await open(), isNull);
      await tester.pumpAndSettle();
      expect(find.text('查看笔记'), findsOneWidget);
      expect(CNModalActivity.active.value, isTrue);
      await tester.tap(find.text('查看笔记'));
      await tester.pumpAndSettle();
      expect(await first, 7);
      expect(CNModalActivity.active.value, isFalse);
      final cancelled = open();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
      expect(CNModalActivity.active.value, isFalse);
      final reopened = open();
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看笔记'));
      await tester.pumpAndSettle();
      expect(await reopened, 7);
      expect(nativeCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'macOS routed menu preserves typed values, disabled entries and cancellation',
    (tester) async {
      var opened = 0, cancelled = 0, tapped = 0;
      _Command? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: CNPopupMenuButton<_Command>(
              tooltip: '作品菜单',
              onOpened: () => opened++,
              onCanceled: () => cancelled++,
              onSelected: (value) => selected = value,
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: _Command.first,
                  enabled: false,
                  child: Text('同名作品'),
                ),
                PopupMenuItem(
                  value: _Command.second,
                  onTap: () => tapped++,
                  child: const Text('同名作品'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('作品菜单'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.byType(AppKitView), findsNothing);
      final options = find.byType(PopupMenuItem<_Command>);
      await tester.tap(options.first);
      await tester.pump();
      expect(selected, isNull);
      expect(CNModalActivity.active.value, isTrue);
      await tester.tap(options.last);
      await tester.pumpAndSettle();
      expect(selected, _Command.second);
      expect(tapped, 1);
      expect(CNModalActivity.active.value, isFalse);
      await tester.tap(find.byTooltip('作品菜单'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      expect(tapped, 1);
      expect(CNModalActivity.active.value, isFalse);
    },
  );

  testWidgets(
    'macOS menu mounts one backdrop and keeps input after fallback and dismissal',
    (tester) async {
      final previous = CNNativeGlass.available;
      final allowed = CNNativeGlass.systemAllowsGlass;
      final previousAllowed = allowed.value;
      CNNativeGlass.available = true;
      allowed.value = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = previous;
        allowed.value = previousAllowed;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(350, 360);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      late BuildContext context;
      var callbacks = 0;
      final preference = ValueNotifier(false);
      addTearDown(preference.dispose);
      final theme = CNTheme.dark().copyWith(platform: TargetPlatform.macOS);
      final oldBackground = theme.popupMenuTheme.color;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: preference,
            child: child,
            builder: (_, enabled, child) =>
                CNLiquidGlassScope(enabled: enabled, child: child!),
          ),
          home: Scaffold(
            body: Builder(
              builder: (owner) {
                context = owner;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      Future<int?> open() => cnShowMenu<int>(
        context: context,
        globalPosition: const Offset(340, 345),
        initialValue: 18,
        items: [
          for (var index = 0; index < 20; index++)
            PopupMenuItem(
              value: index,
              onTap: () => callbacks++,
              child: Text('卷册 $index'),
            ),
        ],
      );

      final selected = open();
      await tester.pumpAndSettle();
      final glass = find.byType(AppKitView);
      final oldSurface = find.byWidgetPredicate(
        (widget) => widget is Material && widget.color == oldBackground,
      );
      expect(glass, findsNothing);
      expect(oldSurface, findsOneWidget);
      final oldBounds = tester.getRect(oldSurface);
      preference.value = true;
      await tester.pumpAndSettle();
      expect(glass, findsOneWidget);
      expect(oldSurface, findsNothing);
      final bounds = tester.getRect(glass);
      expect(bounds, oldBounds);
      expect(bounds.right, lessThanOrEqualTo(342));
      expect(bounds.bottom, lessThanOrEqualTo(352));
      final item = find.text('卷册 18').hitTestable();
      expect(item, findsOneWidget);
      allowed.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(oldSurface, findsOneWidget);
      expect(tester.getRect(oldSurface), oldBounds);
      allowed.value = true;
      await tester.pumpAndSettle();
      preference.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(oldSurface, findsOneWidget);
      expect(item, findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(await selected, 18);
      expect(callbacks, 1);

      preference.value = true;
      final cancelled = open();
      await tester.pumpAndSettle();
      expect(glass, findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
      expect(glass, findsNothing);
      expect(callbacks, 1);
      expect(CNModalActivity.active.value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'open macOS dialog restores its original fill and retains the focused draft',
    (tester) async {
      final available = CNNativeGlass.available;
      final allowed = CNNativeGlass.systemAllowsGlass;
      final previousAllowed = allowed.value;
      CNNativeGlass.available = true;
      allowed.value = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = available;
        allowed.value = previousAllowed;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final preference = ValueNotifier(true);
      addTearDown(preference.dispose);
      late BuildContext owner;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: preference,
            child: child,
            builder: (_, enabled, child) =>
                CNLiquidGlassScope(enabled: enabled, child: child!),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                owner = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      final result = showDialog<void>(
        context: owner,
        builder: (context) => CNDialog(
          title: const Text('编辑资料'),
          content: const TextField(autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final frame = find.byType(CNDialogFrame);
      final glass = find.descendant(
        of: frame,
        matching: find.byType(AppKitView),
      );
      expect(glass, findsOneWidget);
      final bounds = tester.getRect(frame);
      await tester.enterText(find.byType(TextField), '未提交的内容');
      final focus = FocusManager.instance.primaryFocus;
      preference.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(tester.getRect(frame), bounds);
      final fill = find.descendant(
        of: frame,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  const Color(0xFF252527),
        ),
      );
      expect(fill, findsOneWidget);
      expect(find.text('未提交的内容'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(focus));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await result;
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'native alert preserves false results and releases activity on errors',
    (tester) async {
      final requests = <Completer<int?>>[];
      Map? payload;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(forms, (
        call,
      ) {
        expect(call.method, 'alert');
        payload = call.arguments as Map;
        final request = Completer<int?>();
        requests.add(request);
        return request.future;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          forms,
          null,
        ),
      );
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (value) {
              context = value;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      final result = cnAlert<bool>(
        context,
        title: '删除书签',
        actions: const [
          CNAlertAction(value: false, label: '取消', isCancel: true),
          CNAlertAction(value: true, label: '删除', destructive: true),
        ],
      );
      await tester.pump();
      expect(CNModalActivity.active.value, isTrue);
      expect((payload!['actions'] as List)[1]['destructive'], isTrue);
      requests.last.complete(0);
      await tester.pump();
      expect(await result, isFalse);
      expect(CNModalActivity.active.value, isFalse);
      final failure = cnAlert<void>(
        context,
        title: '测试',
        actions: const [CNAlertAction(label: '好')],
      );
      final failed = expectLater(failure, throwsA(isA<PlatformException>()));
      await tester.pump();
      requests.last.completeError(PlatformException(code: 'sheet_open'));
      await tester.pump();
      await failed;
      expect(CNModalActivity.active.value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('narrow iOS retains Cupertino menus and confirmations', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var selected = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: Builder(
            builder: (context) => CNPopupMenuButton<int>(
              tooltip: '操作',
              itemBuilder: (_) => [
                CNCheckedMenuItem(
                  value: 0,
                  enabled: false,
                  checked: true,
                  child: const Text('已选且暂不可用'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 1, child: Text('确认删除')),
              ],
              onSelected: (_) async => selected = await cnConfirm(
                context,
                title: '删除？',
                message: '保留阅读记录。',
                confirm: '删除',
                destructive: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('操作'));
    await tester.pumpAndSettle();
    final sheet = tester.widget<CupertinoActionSheet>(
      find.byType(CupertinoActionSheet),
    );
    expect(sheet.actions, hasLength(3));
    expect(sheet.actions![1], isA<ExcludeSemantics>());
    expect((sheet.actions!.first as Semantics).properties.checked, isTrue);
    expect(find.byIcon(CupertinoIcons.checkmark), findsOneWidget);
    await tester.tap(find.text('已选且暂不可用'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoActionSheet), findsOneWidget);
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(selected, isTrue);
    expect(CNModalActivity.active.value, isFalse);
  });

  testWidgets('a regular iPad menu stays by its trigger with touch rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(810, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const trigger = ValueKey('menu-trigger');
    const checked = ValueKey('checked-choice');
    const disabled = ValueKey('disabled-choice');
    const enabled = ValueKey('enabled-choice');
    int? selected;
    var itemTaps = 0;
    var cancellations = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: Align(
            alignment: const Alignment(.8, -.65),
            child: CNPopupMenuButton<int>(
              key: trigger,
              tooltip: '阅读布局',
              onSelected: (value) => selected = value,
              onCanceled: () => cancellations++,
              itemBuilder: (_) => [
                CNCheckedMenuItem(
                  key: checked,
                  value: 0,
                  checked: true,
                  child: const Text('单页'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  key: disabled,
                  value: 1,
                  enabled: false,
                  height: 32,
                  child: Text('不可用'),
                ),
                PopupMenuItem(
                  key: enabled,
                  value: 2,
                  height: 32,
                  onTap: () => itemTaps++,
                  child: const Row(
                    children: [Icon(CupertinoIcons.book), Text('双页')],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final anchor = tester.getRect(find.byKey(trigger));
    await tester.tap(find.byKey(trigger));
    await tester.pumpAndSettle();
    final firstRow = tester.getRect(find.byKey(checked));
    expect(find.byType(CupertinoActionSheet), findsNothing);
    expect(find.byType(PopupMenuDivider), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.checkmark), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.book), findsOneWidget);
    expect(firstRow.top, inInclusiveRange(anchor.bottom, anchor.bottom + 8));
    expect(firstRow.right, closeTo(anchor.right, 1));
    for (final row in [checked, disabled, enabled]) {
      final size = tester.getSize(find.byKey(row));
      expect(size.width, lessThanOrEqualTo(300));
      expect(size.height, greaterThanOrEqualTo(44));
    }
    expect(CNModalActivity.active.value, isTrue);
    await tester.tap(find.byKey(disabled));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(CNModalActivity.active.value, isTrue);
    await tester.tap(find.byKey(enabled));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(itemTaps, 1);
    expect(cancellations, 0);
    expect(CNModalActivity.active.value, isFalse);

    await tester.tap(find.byKey(trigger));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(cancellations, 1);
    expect(itemTaps, 1);
    expect(CNModalActivity.active.value, isFalse);
  });

  testWidgets('iPad dialog keeps 44 point actions above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(810, 1080);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 380);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    late BuildContext owner;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              owner = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    const details = ValueKey('storage-details');
    var resetCalls = 0;
    final result = showDialog<bool>(
      context: owner,
      builder: (context) => CNDialog(
        title: const Text('本机存储'),
        content: SizedBox(
          key: details,
          width: 560,
          child: Column(
            children: [
              for (var index = 1; index <= 60; index++) Text('第 $index 卷'),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => resetCalls++,
            child: const Text('清理旧的缓存文件…'),
          ),
          CNDialogAction.primary(
            onPressed: () => Navigator.pop(context, true),
            autofocus: true,
            child: const Text('完成'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    for (final button in [find.byType(FilledButton), find.byType(TextButton)]) {
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    }
    final footer = tester.getRect(find.widgetWithText(TextButton, '完成'));
    expect(footer.bottom, lessThanOrEqualTo(700));
    expect(tester.getSize(find.byKey(details)).width, lessThan(560));
    final contents = find.byType(SingleChildScrollView);
    final firstVolume = tester.getTopLeft(find.text('第 1 卷'));
    await tester.drag(contents, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('第 1 卷')).dy, lessThan(firstVolume.dy));
    expect(tester.getRect(find.widgetWithText(TextButton, '完成')), footer);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(resetCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('routed dropdown distinguishes null selection from dismissal', (
    tester,
  ) async {
    final form = GlobalKey<FormState>();
    String? value = 'existing';
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: Form(
            key: form,
            child: CNDropdownButtonFormField<String>(
              initialValue: 'existing',
              decoration: const InputDecoration(labelText: '目标系列'),
              items: const [
                DropdownMenuItem(value: null, child: Text('新建系列')),
                DropdownMenuItem(value: 'existing', child: Text('已有系列')),
              ],
              validator: (value) => value == null ? '填写新系列名称' : null,
              onChanged: (next) {
                value = next;
                changes++;
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(CNPopupMenuButton<int>));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(changes, 0);
    expect(value, 'existing');
    await tester.tap(find.byType(CNPopupMenuButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建系列'));
    await tester.pumpAndSettle();
    expect(changes, 1);
    expect(value, isNull);
    expect(form.currentState!.validate(), isFalse);
    await tester.pump();
    expect(find.text('填写新系列名称'), findsOneWidget);
  });

  testWidgets('Apple choices retain row selection and keyboard navigation', (
    tester,
  ) async {
    var check = false, radio = 0, segment = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, refresh) => Column(
              children: [
                CNCheckboxListTile(
                  value: check,
                  title: const Text('保留原文件'),
                  onChanged: (value) => refresh(() => check = value!),
                ),
                RadioGroup<int>(
                  groupValue: radio,
                  onChanged: (value) => refresh(() => radio = value!),
                  child: const Column(
                    children: [
                      CNRadioListTile(value: 0, title: Text('本机')),
                      CNRadioListTile(value: 1, title: Text('网盘')),
                    ],
                  ),
                ),
                CNSegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('系列')),
                    ButtonSegment(value: 1, label: Text('单本')),
                  ],
                  selected: {segment},
                  onSelectionChanged: (value) =>
                      refresh(() => segment = value.single),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(CupertinoCheckbox), findsOneWidget);
    await tester.tap(find.text('保留原文件'));
    await tester.pump();
    expect(check, isTrue);
    await tester.tap(find.text('网盘'));
    await tester.pump();
    expect(radio, 1);
    await tester.tap(find.byType(CupertinoRadio<int>).first);
    await tester.pump();
    expect(radio, 0);
    tester
        .widget<RawRadio<int>>(find.byType(RawRadio<int>).first)
        .focusNode
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(radio, 1);
    await tester.tap(find.text('单本'));
    await tester.pumpAndSettle();
    expect(segment, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'macOS sheet wraps actions and only activates the focused choice',
    (tester) async {
      tester.view.physicalSize = const Size(380, 450);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var cleanupCalls = 0;
      late BuildContext owner;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.35)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                owner = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      final result = showDialog<bool>(
        context: owner,
        builder: (context) => CNDialog(
          title: const Text('本机存储'),
          content: Column(
            children: [
              for (var index = 0; index < 45; index++) Text('漫画 $index'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => cleanupCalls++,
              child: const Text('清理旧的缓存文件…'),
            ),
            TextButton(onPressed: null, child: const Text('扫描本机存储…')),
            CNDialogAction.primary(
              onPressed: () => Navigator.pop(context, true),
              autofocus: true,
              child: const Text('完成'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final cleanup = tester.getRect(find.text('清理旧的缓存文件…'));
      final done = tester.getRect(find.text('完成'));
      expect(done.top, greaterThan(cleanup.bottom));
      expect(done.bottom, lessThan(450));
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await result, isTrue);
      expect(cleanupCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'Apple rich panel keeps its footer visible with keyboard, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 640);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
              platform: TargetPlatform.macOS,
            ),
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(
                body: CNDialog(
                  scrollable: false,
                  title: const Text('添加作品到书架'),
                  content: SizedBox(
                    height: 540,
                    child: ListView.builder(
                      itemCount: 40,
                      itemBuilder: (_, index) => CNCheckboxListTile(
                        value: index.isEven,
                        onChanged: (_) {},
                        title: Text('作品 ${index + 1}'),
                        subtitle: const Text('连载中 · 漫画作者'),
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(onPressed: () {}, child: const Text('取消')),
                    FilledButton(onPressed: () {}, child: const Text('添加')),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.getRect(find.text('添加')).bottom, lessThan(460));
        expect(find.text('作品 40'), findsNothing);
        expect(tester.takeException(), isNull);
        final destination = Platform.environment['MANJIAN_UI_ACCEPTANCE_TMP'];
        if (destination != null) {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage().timeout(
              const Duration(seconds: 10),
            );
            try {
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '$destination/panel-${dark ? 'dark' : 'light'}.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
      },
    );
  }
}
