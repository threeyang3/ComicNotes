import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_context_menu.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const nativeMenu = MethodChannel('comicnotes/context-menu');

  testWidgets(
    'home and All keep navigation working after repeated right clicks',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var nativeCalls = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        nativeMenu,
        (_) async {
          nativeCalls++;
          throw StateError('Native tracking must not be entered');
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          nativeMenu,
          null,
        ),
      );
      final series = Series(
        id: const SeriesId('input-series'),
        title: '输入恢复测试',
      );
      final catalog = MemoryLibraryCatalog([
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('input-volume'),
            seriesId: series.id,
            title: '第 1 卷',
            number: 1,
          ),
          document: Document(
            id: const DocumentId('input-document'),
            format: DocumentFormat.cbz,
            fingerprint: 'a' * 64,
            pageCount: 3,
          ),
        ),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.pumpAndSettle();
      for (final section in ['主页', '全部', '主页', '全部']) {
        await tester.tap(
          find.byWidgetPredicate(
            (widget) => widget is CNSidebarItem && widget.label == section,
          ),
        );
        await tester.pumpAndSettle();
        final card = section == '主页'
            ? find.byKey(const ValueKey('home-recent-added:input-series'))
            : find.byType(CNPosterCard).first;
        expect(card, findsOneWidget);
        final gesture = await tester.startGesture(
          tester.getCenter(card),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          findsWidgets,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(CNModalActivity.active.value, isFalse);
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          findsNothing,
        );
        await tester.tap(
          find.byWidgetPredicate(
            (widget) => widget is CNSidebarItem && widget.label == '笔记',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('笔记工作区'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(nativeCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'shared menu cancellation preserves search input and action-dialog focus',
    (tester) async {
      final focus = FocusNode();
      final search = TextEditingController();
      addTearDown(focus.dispose);
      addTearDown(search.dispose);
      var clicked = 0;
      late BuildContext owner;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                owner = context;
                return Column(
                  children: [
                    TextField(
                      key: const ValueKey('search'),
                      controller: search,
                      focusNode: focus,
                    ),
                    TextButton(
                      onPressed: () => clicked++,
                      child: const Text('其他按键'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('search')));
      await tester.enterText(find.byKey(const ValueKey('search')), '保留搜索');
      for (var i = 0; i < 3; i++) {
        final result = showLibraryContextMenu<String>(
          owner,
          const Offset(120, 120),
          [
            libraryContextMenuItem(
              value: 'edit',
              icon: Icons.edit,
              label: '编辑',
            ),
          ],
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(await result, isNull);
        expect(search.text, '保留搜索');
        await tester.tap(find.text('其他按键'));
        await tester.pump();
        expect(clicked, i + 1);
      }
      final selected = cnShowMenu<String>(
        context: owner,
        items: const [PopupMenuItem(value: 'edit', child: Text('编辑'))],
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(await selected, 'edit');
      final dialog = showDialog<void>(
        context: owner,
        builder: (context) => AlertDialog(
          content: const TextField(
            key: ValueKey('rename-input'),
            autofocus: true,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('rename-input')), '新标题');
      await tester.pump();
      expect(find.text('新标题'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await dialog;
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
