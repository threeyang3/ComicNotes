import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoCheckbox, CupertinoSearchTextField, CupertinoTextField;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => CNNativeGlass.available = false);

  test('workspace breakpoints keep phones compact through rotation', () {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      expect(CNBreakpoints.isCompactViewport(size), isTrue);
    }
    expect(CNBreakpoints.isCompactViewport(const Size(1024, 599)), isTrue);
    expect(CNBreakpoints.isCompactViewport(const Size(1024, 600)), isFalse);
    expect(CNBreakpoints.isCompactViewport(const Size(600, 1024)), isFalse);
  });

  testWidgets('skin controls keep readable foregrounds across appearances', (
    tester,
  ) async {
    double contrast(Color a, Color b) {
      final first = a.computeLuminance() + .05;
      final second = b.computeLuminance() + .05;
      return first >= second ? first / second : second / first;
    }

    Color textColor(String label) => tester
        .widget<RichText>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style!
        .color!;

    for (final skin in CNSkin.values) {
      for (final dark in [false, true]) {
        final theme = dark
            ? CNTheme.dark(skin: skin)
            : CNTheme.light(skin: skin);
        final palette = CNPalette.forSkin(skin, dark: dark);
        final reason = '${skin.name} ${theme.brightness.name}';
        void readable(String control, Color foreground, Color background) {
          expect(
            contrast(foreground, background),
            greaterThanOrEqualTo(4.5),
            reason: '$reason $control',
          );
          expect(
            contrast(
              Color(foreground.toARGB32()),
              Color(background.toARGB32()),
            ),
            greaterThanOrEqualTo(4.5),
            reason: '$reason $control on 8-bit displays',
          );
        }

        final scheme = theme.colorScheme;
        readable('primary', scheme.onPrimary, scheme.primary);
        readable('secondary', scheme.onSecondary, scheme.secondary);
        readable('error', scheme.onError, scheme.error);
        expect(scheme.error, palette.destructive, reason: reason);
        final snack = theme.snackBarTheme;
        readable(
          'snack bar',
          snack.contentTextStyle!.color!,
          snack.backgroundColor!,
        );
        readable(
          'snack action',
          snack.actionTextColor!,
          snack.backgroundColor!,
        );
        for (final bg in [palette.canvas, palette.sidebar]) {
          readable('textTertiary on $bg', palette.textTertiary, bg);
          readable(
            'small label on $bg',
            theme.textTheme.labelSmall!.color!,
            bg,
          );
          readable('accent on $bg', palette.accent, bg);
        }
        readable('accent on selection', palette.accent, palette.selected);
        readable(
          'selected chip checkmark',
          theme.chipTheme.checkmarkColor!,
          theme.chipTheme.selectedColor!,
        );
        readable(
          'floating label',
          theme.inputDecorationTheme.floatingLabelStyle!.color!,
          theme.inputDecorationTheme.fillColor!,
        );
        readable(
          'app bar title',
          theme.appBarTheme.titleTextStyle!.color!,
          theme.appBarTheme.backgroundColor!,
        );
        final checkbox = theme.checkboxTheme;
        const selected = {WidgetState.selected};
        readable(
          'check mark',
          checkbox.checkColor!.resolve(selected)!,
          checkbox.fillColor!.resolve(selected)!,
        );
        final outline = (checkbox.side! as WidgetStateBorderSide).resolve({})!;
        expect(
          contrast(outline.color, palette.surfaceElevated),
          greaterThanOrEqualTo(3),
          reason: '$reason checkbox outline',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(platform: TargetPlatform.macOS),
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              backgroundColor: palette.selected,
              body: Column(
                children: [
                  FilledButton(onPressed: () {}, child: const Text('Fill')),
                  TextButton(onPressed: () {}, child: const Text('Text')),
                  OutlinedButton(
                    onPressed: () {},
                    child: const Text('Outline'),
                  ),
                  const CNBadge(label: 'Badge'),
                  CNCheckboxListTile(value: true, onChanged: (_) {}),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final fill = tester.widget<Material>(
          find.descendant(
            of: find.byType(FilledButton),
            matching: find.byType(Material),
          ),
        );
        readable('filled button', textColor('Fill'), fill.color!);
        readable('text button', textColor('Text'), palette.selected);
        readable('outlined button', textColor('Outline'), palette.selected);
        final check = tester.widget<CupertinoCheckbox>(
          find.byType(CupertinoCheckbox),
        );
        readable('adaptive checkbox', check.checkColor!, check.activeColor!);
        final badge = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(CNBadge),
            matching: find.byType(DecoratedBox),
          ),
        );
        final background = (badge.decoration as BoxDecoration).color!;
        readable(
          'badge',
          textColor('Badge'),
          Color.alphaBlend(background, palette.selected),
        );
      }
    }
  });

  testWidgets(
    'touch controls keep their hit targets in dense and compact toolbars',
    (tester) async {
      final android = defaultTargetPlatform == TargetPlatform.android;
      var back = 0, add = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: android),
          home: Builder(
            builder: (context) => Scaffold(
              appBar: CNCompactWindowToolbar(
                onBack: () => back++,
                reserveWindowButtons: false,
                actions: [
                  IconButton(
                    style: CNCompactWindowToolbar.buttonStyle(context),
                    icon: const Icon(Icons.add),
                    onPressed: () => add++,
                  ),
                ],
              ),
              body: Column(
                children: [
                  FilledButton(onPressed: () {}, child: const Text('A')),
                  TextButton(onPressed: () {}, child: const Text('B')),
                  OutlinedButton(onPressed: () {}, child: const Text('C')),
                  CNDropdownButton<int>(
                    isDense: true,
                    value: 1,
                    items: const [DropdownMenuItem(value: 1, child: Text('D'))],
                    onChanged: (_) {},
                  ),
                  CNSegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('E')),
                      ButtonSegment(value: 2, label: Text('F')),
                    ],
                    selected: const {1},
                    onSelectionChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final icons = find.byType(IconButton);
      expect(icons, findsNWidgets(2));
      for (final icon in [icons.first, icons.last]) {
        final bounds = tester.getRect(icon);
        expect(bounds.shortestSide, greaterThanOrEqualTo(44));
        await tester.tapAt(bounds.topLeft + const Offset(3, 3));
      }
      expect([back, add], [1, 1]);
      expect(
        tester.getSize(find.byType(CNSegmentedButton<int>)).width,
        greaterThanOrEqualTo(2 * 44),
      );
      for (final type in [
        FilledButton,
        TextButton,
        OutlinedButton,
        CNDropdownButton<int>,
        CNSegmentedButton<int>,
      ]) {
        final control = find.byType(type);
        expect(
          tester.getSize(control).shortestSide,
          greaterThanOrEqualTo(44),
          reason: type.toString(),
        );
        expect(control.hitTestable(), findsOneWidget, reason: type.toString());
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'Japanese Android themes follow app language when rebuilt',
    (tester) async {
      final initial = AppLocale.current;
      addTearDown(() => AppLocale.current = initial);
      AppLocale.current = AppLanguage.ja;
      for (final theme in [
        CNTheme.light(androidTablet: true),
        CNTheme.dark(androidTablet: true),
      ]) {
        expect(
          theme.textTheme.bodyMedium!.fontFamilyFallback!.first,
          'Noto Sans CJK JP',
        );
        expect(
          theme.appBarTheme.titleTextStyle!.fontFamilyFallback!.first,
          'Noto Sans CJK JP',
        );
      }
      AppLocale.current = AppLanguage.zh;
      expect(
        CNTheme.light(
          androidTablet: true,
        ).textTheme.bodyMedium!.fontFamilyFallback,
        isEmpty,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android workspace uses the platform font in text and controls',
    (tester) async {
      for (final theme in [
        CNTheme.light(androidTablet: true),
        CNTheme.dark(androidTablet: true),
        CNTheme.light(skin: CNSkin.values.last, androidTablet: true),
      ]) {
        for (final style in [
          theme.textTheme.bodyMedium,
          theme.primaryTextTheme.titleMedium,
          theme.cupertinoOverrideTheme?.textTheme?.textStyle,
          theme.inputDecorationTheme.labelStyle,
          theme.dialogTheme.titleTextStyle,
          theme.popupMenuTheme.textStyle,
        ]) {
          expect(style?.fontFamily, 'sans-serif');
          expect(style?.fontFamilyFallback, isEmpty);
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Windows uses the installed system fonts for text, fields and controls',
    (tester) async {
      void expectWindowsFont(TextStyle? style) {
        expect(style?.fontFamily, 'Segoe UI');
        expect(style?.fontFamilyFallback?.first, 'Microsoft YaHei UI');
      }

      for (final theme in [
        CNTheme.light(),
        CNTheme.dark(),
        CNTheme.light(skin: CNSkin.values.last),
      ]) {
        expectWindowsFont(theme.textTheme.bodyMedium);
        expectWindowsFont(theme.primaryTextTheme.titleMedium);
        expectWindowsFont(theme.cupertinoOverrideTheme?.textTheme?.textStyle);
        expectWindowsFont(theme.inputDecorationTheme.labelStyle);
        expectWindowsFont(theme.dialogTheme.titleTextStyle);
        expectWindowsFont(theme.popupMenuTheme.textStyle);
        expectWindowsFont(theme.tooltipTheme.textStyle);
        expectWindowsFont(
          theme.filledButtonTheme.style?.textStyle?.resolve({}),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('打开'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => CNDialog(
                    title: const Text('资料库 Windows'),
                    content: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('中文与 English 123', style: CNTypography.body),
                        CupertinoTextField(placeholder: '输入备注'),
                        CupertinoSearchTextField(placeholder: '筛选漫画'),
                      ],
                    ),
                    actions: [
                      CNDialogAction.primary(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('确认'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final editors = tester.widgetList<EditableText>(
        find.byType(EditableText),
      );
      expect(editors, hasLength(2));
      for (final editor in editors) {
        expectWindowsFont(editor.style);
      }
      for (final label in [
        '资料库 Windows',
        '中文与 English 123',
        '确认',
        '输入备注',
        '筛选漫画',
      ]) {
        final richText = find.descendant(
          of: find.text(label),
          matching: find.byType(RichText),
        );
        expectWindowsFont(tester.widget<RichText>(richText).text.style);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  for (final dark in [false, true]) {
    testWidgets(
      'mixed toolbar uses one palette surface without live blur, dark=$dark',
      (tester) async {
        CNNativeGlass.available = true;
        await tester.pumpWidget(
          MaterialApp(
            theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
              platform: TargetPlatform.macOS,
            ),
            home: Scaffold(
              body: Center(
                child: CNGlass(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
                      CNPopupMenuButton<int>(
                        tooltip: '排列方式',
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 1, child: Text('网格')),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(AppKitView), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
        await tester.tap(find.byTooltip('排列方式'));
        await tester.pumpAndSettle();
        expect(find.text('网格'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(CNModalActivity.active.value, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'desktop plain and checked rows share minimum height and disabled state',
    (tester) async {
      late BuildContext owner;
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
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
      final selection = cnShowMenu<int>(
        context: owner,
        items: [
          PopupMenuItem(
            value: 1,
            onTap: () => calls++,
            child: const Text('普通操作'),
          ),
          const CheckedPopupMenuItem(
            value: 2,
            checked: true,
            enabled: false,
            child: Text('已选但不可用'),
          ),
          CNCheckedMenuItem(
            value: 3,
            checked: false,
            child: const Text('另一个选项'),
          ),
        ],
      );
      await tester.pumpAndSettle();
      final entries = tester
          .widgetList<PopupMenuItem<int>>(
            find.byWidgetPredicate((widget) => widget is PopupMenuItem<int>),
          )
          .toList();
      expect(entries.map((item) => item.height), everyElement(32));
      expect(entries.singleWhere((item) => item.value == 2).enabled, isFalse);
      await tester.tap(find.text('普通操作'));
      await tester.pumpAndSettle();
      expect(await selection, 1);
      expect(calls, 1);
      expect(CNModalActivity.active.value, isFalse);
    },
  );

  testWidgets('long checked labels fit narrow windows at large text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6),
            highContrast: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: CNPopupMenuButton<int>(
            tooltip: '长名称',
            itemBuilder: (_) => [
              CNCheckedMenuItem(
                value: 1,
                checked: true,
                child: const Text('这是一个很长的作品版本名称与出版社说明，需要保持可读且不能溢出窗口'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('长名称'));
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(CNCheckedMenuItem<int>));
    expect(rect.right, lessThanOrEqualTo(340));
    expect(rect.height, greaterThanOrEqualTo(32));
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });
}
