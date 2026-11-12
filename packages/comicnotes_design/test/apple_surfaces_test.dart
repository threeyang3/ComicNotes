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

  testWidgets(
    'iPad retains Cupertino menus and confirmations without activity leaks',
    (tester) async {
      var selected = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (context) => CNPopupMenuButton<int>(
                tooltip: '操作',
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 0, enabled: false, child: Text('暂不可用')),
                  PopupMenuItem(value: 1, child: Text('确认删除')),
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
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoAlertDialog), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(selected, isTrue);
      expect(CNModalActivity.active.value, isFalse);
    },
  );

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
