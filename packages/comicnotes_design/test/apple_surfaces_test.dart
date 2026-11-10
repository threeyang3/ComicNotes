import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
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

  testWidgets('native context menus reject overlapping tracking requests', (
    tester,
  ) async {
    final requests = <Completer<int?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(menu, (
      call,
    ) {
      final request = Completer<int?>();
      requests.add(request);
      return request.future;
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
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    Future<int?> open() => cnShowMenu<int>(
      context: context,
      items: const [PopupMenuItem(value: 7, child: Text('查看笔记'))],
    );
    final first = open();
    final duplicate = open();
    await tester.pump();
    final overlappingRequests = requests.length;
    expect(CNModalActivity.active.value, isTrue);
    for (final request in requests) {
      request.complete(0);
    }
    await tester.pump();
    final firstResult = await first;
    final duplicateResult = await duplicate;
    expect(CNModalActivity.active.value, isFalse);
    expect(overlappingRequests, 1);
    expect(firstResult, 7);
    expect(duplicateResult, isNull);

    final failed = open();
    final failure = expectLater(failed, throwsA(isA<PlatformException>()));
    await tester.pump();
    requests.last.completeError(PlatformException(code: 'window_closed'));
    await tester.pump();
    await failure;
    expect(CNModalActivity.active.value, isFalse);

    final reopened = open();
    await tester.pump();
    requests.last.complete(null);
    await tester.pump();
    expect(await reopened, isNull);
    expect(CNModalActivity.active.value, isFalse);
  });

  testWidgets(
    'macOS menu keeps typed identities, disabled entries and cancellation without glass',
    (tester) async {
      CNNativeGlass.available = false;
      final requests = <Completer<int?>>[];
      final payloads = <Map>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(menu, (
        call,
      ) {
        expect(call.method, 'show');
        payloads.add(call.arguments as Map);
        final request = Completer<int?>();
        requests.add(request);
        return request.future;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          menu,
          null,
        ),
      );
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
      await tester.pump();
      expect(CNModalActivity.active.value, isTrue);
      expect(opened, 1);
      expect(find.byType(AppKitView), findsNothing);
      final options = payloads.single['items'] as List;
      expect(options[0]['enabled'], isFalse);
      expect(options[1]['id'], 1);
      requests.last.complete(1);
      await tester.pumpAndSettle();
      expect(selected, _Command.second);
      expect(tapped, 1);
      expect(CNModalActivity.active.value, isFalse);
      await tester.tap(find.byTooltip('作品菜单'));
      await tester.pump();
      requests.last.complete(null);
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      expect(tapped, 1);
      expect(CNModalActivity.active.value, isFalse);
    },
  );

  testWidgets(
    'native alert preserves false results and releases activity on errors',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'iPad uses Cupertino menus and confirmation without native activity leaks',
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
      expect(find.text('暂不可用'), findsOneWidget);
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

  testWidgets(
    'native dropdown distinguishes a null selection from dismissal and keeps form validation',
    (tester) async {
      int? answer;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        menu,
        (_) async => answer,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          menu,
          null,
        ),
      );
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
      expect(changes, 0);
      expect(value, 'existing');
      answer = 0;
      await tester.tap(find.byType(CNPopupMenuButton<int>));
      await tester.pumpAndSettle();
      expect(changes, 1);
      expect(value, isNull);
      expect(form.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('填写新系列名称'), findsOneWidget);
    },
  );

  testWidgets(
    'Apple choices keep row selection and RadioGroup keyboard navigation',
    (tester) async {
      var check = false;
      var radio = 0;
      var segment = 0;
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
                    child: Column(
                      children: const [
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
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'Apple rich panel keeps footer visible with keyboard, dark=$dark',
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
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            await File(
              '$destination/panel-${dark ? 'dark' : 'light'}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
      },
    );
  }
}
