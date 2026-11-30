import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/notes/note_layout_glyph.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/notes/saved_note_views.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

const _header = ValueKey('notes-workspace-header');
const _title = ValueKey('notes-workspace-title');
const _count = ValueKey('notes-workspace-count');
const _search = ValueKey('note-search');
const _actions = ValueKey('notes-workspace-actions');
const _captureDirectory = String.fromEnvironment('NOTES_HEADER_CAPTURE');
const _previewFont = String.fromEnvironment('NOTES_HEADER_PREVIEW_FONT');
const _previewBoldFont = String.fromEnvironment(
  'NOTES_HEADER_PREVIEW_BOLD_FONT',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_captureDirectory.isEmpty) return;
    final fonts = [
      _previewFont,
      _previewBoldFont,
    ].where((path) => path.isNotEmpty);
    if (fonts.isNotEmpty) {
      final text = FontLoader('.AppleSystemUIFont');
      for (final path in fonts) {
        text.addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      }
      await text.load();
    }
    final material = FontLoader('MaterialIcons');
    material.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await material.load();
    final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons');
    cupertino.addFont(
      rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
    );
    await cupertino.load();
  });

  testWidgets(
    'title leads the header and search keeps useful responsive space',
    (tester) async {
      _viewport(tester);
      final repaint = GlobalKey();
      await _mount(tester, repaint: repaint);
      for (final width in [
        1320.0,
        800.0,
        760.0,
        600.0,
        520.0,
        500.0,
        360.0,
        320.0,
      ]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        final title = tester.getRect(find.byKey(_title));
        final count = tester.getRect(find.byKey(_count));
        final search = tester.getRect(find.byKey(_search));
        final actions = tester.getRect(
          find.ancestor(
            of: find.byKey(_actions),
            matching: find.byType(CNMacControlGroup),
          ),
        );
        final header = tester.getRect(find.byKey(_header));
        final saved = tester.getRect(find.byTooltip('已保存视图'));

        expect(
          title.top,
          lessThan(28),
          reason: '$width: title stays at the top',
        );
        expect(count.center.dy, closeTo(title.center.dy, 1));
        expect(count.left, greaterThan(title.right));
        expect(search.width, greaterThanOrEqualTo(width >= 512 ? 180 : 280));
        expect(actions.right, lessThanOrEqualTo(width - 16));
        expect(actions.contains(saved.center), isTrue);
        if (width >= 800) {
          expect(search.left, greaterThan(count.right));
          for (final control in [title, count, saved, actions]) {
            expect(control.center.dy, closeTo(search.center.dy, 1));
          }
          expect(header.height, lessThan(72));
        } else {
          expect(title.bottom, lessThan(search.top));
          expect(search.left, closeTo(title.left, .1));
        }
        if (width >= 512) {
          expect(actions.center.dy, closeTo(search.center.dy, .1));
          expect(search.right, lessThan(actions.left));
          expect(header.height, lessThan(130));
        } else {
          expect(search.width, closeTo(width - 32, .1));
          expect(actions.top, greaterThan(search.bottom));
          expect(actions.left, closeTo(search.left, .1));
          expect(header.height, lessThan(185));
        }
        for (final tooltip in ['已保存视图', '显示', '回收站', '笔记管理', '导出笔记']) {
          expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
        }
        expect(
          find.descendant(
            of: find.byKey(_actions),
            matching: find.byKey(const ValueKey('notes-group-by-work')),
          ),
          findsNothing,
        );
        expect(find.text('按作品分组'), findsNothing);
        expect(
          find.descendant(
            of: find.byTooltip('显示'),
            matching: find.byType(NoteLayoutGlyph),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('notes-thumbnail-scale')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('notes-results-scrollbar')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<RawScrollbar>(
                find.byKey(const ValueKey('notes-results-scrollbar')),
              )
              .crossAxisMargin,
          0,
        );
        expect(tester.takeException(), isNull, reason: 'width $width');
        await _capture(tester, repaint, 'light-${width.toInt()}');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'macOS notes publish the filtered count beside the window title',
    (tester) async {
      _viewport(tester);
      await _mount(tester, withLibraryShell: true);
      final title = tester.getRect(
        find.byKey(const ValueKey('library-window-title')),
      );
      final count = find.byKey(const ValueKey('library-window-count'));
      final actions = tester.getRect(find.byKey(_actions));
      final saved = tester.getRect(find.byTooltip('已保存视图'));
      final search = tester.getRect(find.byKey(_search));
      expect(find.byKey(_title), findsNothing);
      expect(find.byKey(_count), findsNothing);
      expect(find.text('笔记工作区'), findsOneWidget);
      expect(find.text('已保存视图'), findsNothing);
      expect(tester.widget<Text>(count).data, '6 则笔记');
      expect(tester.getRect(count).left, greaterThan(title.right));
      expect(title.bottom, lessThan(search.top));
      expect(
        search.top - tester.getRect(find.byKey(_header)).top,
        lessThan(20),
      );
      expect(saved.center.dy, closeTo(search.center.dy, 1));
      expect(actions.contains(saved.center), isTrue);
      final savedViewControl = find.bySemanticsLabel('已保存视图');
      expect(savedViewControl, findsOneWidget);
      expect(
        tester
            .getSemantics(savedViewControl)
            .getSemanticsData()
            .hasAction(ui.SemanticsAction.tap),
        isTrue,
      );
      tester.semantics.tap(find.semantics.byLabel('已保存视图'));
      await tester.pumpAndSettle();
      expect(find.text('保存当前筛选…').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(_search), '雨后');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(count).data, '2 则笔记');
      expect(tester.widget<Text>(count).semanticsLabel, '筛选结果，共 2 则笔记');
      await tester.tap(find.byTooltip('回收站'));
      await tester.pumpAndSettle();
      expect(count, findsNothing);
      expect(tester.widget<Text>(find.byKey(_count)).data, '0 则笔记');
      await tester.tap(find.byTooltip('返回笔记'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(count).data, '2 则笔记');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets('wide filter rail can be closed and reopened', (tester) async {
    _viewport(tester);
    await _mount(tester);
    expect(find.text('筛选笔记'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('notes-filter-action')));
    await tester.pumpAndSettle();
    expect(find.text('筛选笔记'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('notes-filter-action')))
          .tooltip,
      '关闭筛选栏',
    );

    await tester.tap(find.byKey(const ValueKey('notes-filter-action')));
    await tester.pumpAndSettle();
    expect(find.text('筛选笔记'), findsNothing);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('notes-filter-action')))
          .tooltip,
      '打开筛选栏',
    );

    await tester.tap(find.byKey(const ValueKey('notes-filter-action')));
    await tester.pumpAndSettle();
    expect(find.text('筛选笔记'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('notes-filters-close')));
    await tester.pumpAndSettle();
    expect(find.text('筛选笔记'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact saved views, search and trash survive header reflow', (
    tester,
  ) async {
    const viewName = '雨后的分镜与人物表情，按画面节奏持续整理的收藏视图';
    _viewport(tester, width: 360);
    final saved = SavedNoteViews();
    await _mount(tester, savedViews: saved);
    await tester.enterText(find.byKey(_search), '雨后');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text('2 则笔记'), findsOneWidget);

    await tester.tap(find.byTooltip('已保存视图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存当前筛选…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), viewName);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(saved.views.single.filter.text, '雨后');

    tester.view.physicalSize = const Size(900, 900);
    await tester.pumpAndSettle();
    expect(find.text(viewName), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(_search)).controller!.text,
      '雨后',
    );
    await tester.enterText(find.byKey(_search), '');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(480, 900);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byTooltip('已保存视图'),
        matching: find.byType(Badge),
      ),
      findsOneWidget,
    );
    expect(find.text('6 则笔记'), findsOneWidget);
    await tester.tap(find.byTooltip('已保存视图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(viewName));
    await tester.pumpAndSettle();
    expect(find.text('2 则笔记'), findsOneWidget);

    await tester.tap(find.byTooltip('回收站'));
    await tester.pumpAndSettle();
    expect(find.text('笔记回收站'), findsOneWidget);
    expect(find.text('0 则笔记'), findsOneWidget);
    expect(find.byTooltip('已保存视图'), findsNothing);
    await tester.tap(find.byTooltip('返回笔记'));
    await tester.pumpAndSettle();
    expect(find.text('笔记工作区'), findsOneWidget);
    expect(find.text('2 则笔记'), findsOneWidget);
    expect(find.byTooltip('已保存视图'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'search keeps focus and text selection across the header breakpoint',
    (tester) async {
      _viewport(tester, width: 1000);
      await _mount(tester);
      await tester.enterText(find.byKey(_search), '雨后');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      final editable = find.descendant(
        of: find.byKey(_search),
        matching: find.byType(EditableText),
      );
      final input = tester.widget<EditableText>(editable);
      const selection = TextSelection(baseOffset: 0, extentOffset: 1);
      input.controller.selection = selection;
      for (final width in [760.0, 600.0, 320.0, 1000.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        final reflowed = tester.widget<EditableText>(editable);
        expect(reflowed.focusNode, same(input.focusNode));
        expect(reflowed.focusNode.hasFocus, isTrue);
        expect(reflowed.controller.text, '雨后');
        expect(reflowed.controller.selection, selection);
        expect(find.text('2 则笔记'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byTooltip('导出笔记'));
      await tester.pumpAndSettle();
      expect(find.text('当前筛选的全部 2 则笔记'), findsOneWidget);
      expect(find.text('全部 6 则笔记'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('narrow dark header allows large text without losing controls', (
    tester,
  ) async {
    _viewport(tester, width: 320);
    final repaint = GlobalKey();
    await _mount(tester, dark: true, scale: 1.6, repaint: repaint);
    final title = tester.getRect(find.byKey(_title));
    final count = tester.getRect(find.byKey(_count));
    final search = tester.getRect(find.byKey(_search));
    expect(title.bottom, lessThan(search.top));
    expect(count.bottom, lessThan(search.top));
    expect(search.width, closeTo(288, .1));
    expect(find.byTooltip('已保存视图').hitTestable(), findsOneWidget);
    expect(find.byTooltip('导出笔记').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, repaint, 'dark-320-large-text');
    tester.view.physicalSize = const Size(1000, 900);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(_title)).bottom,
      lessThan(tester.getRect(find.byKey(_search)).top),
    );
    expect(find.byTooltip('已保存视图').hitTestable(), findsOneWidget);
    expect(find.byTooltip('导出笔记').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _viewport(WidgetTester tester, {double width = 1320}) {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mount(
  WidgetTester tester, {
  SavedNoteViews? savedViews,
  bool dark = false,
  double scale = 1,
  GlobalKey? repaint,
  bool withLibraryShell = false,
}) async {
  final entry = LibraryEntry(
    series: Series(id: const SeriesId('series'), title: '画面的余韵'),
    publication: Publication(
      id: const PublicationId('volume'),
      seriesId: const SeriesId('series'),
      title: '第一卷',
    ),
    document: Document(
      id: const DocumentId('document'),
      format: DocumentFormat.cbz,
      pageCount: 24,
    ),
  );
  const titles = ['雨后的停顿', '对话中的留白', '回望的表情', '雨后街道', '窗边的光线', '故事的转折'];
  final notes = MemoryAnnotationStore([
    for (final (index, title) in titles.indexed)
      Annotation(
        id: 'note-$index',
        documentId: 'document',
        pageId: 'page-$index',
        pageIndex: index,
        kind: AnnotationKind.pageNote,
        title: title,
        body: '留意画面节奏与人物的细微神态。',
        tags: ['分镜', '表情'],
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
  ]);
  if (withLibraryShell) {
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: MemoryLibraryCatalog([entry]),
        annotationStore: notes,
      ),
    );
    await tapLibraryDestination(tester, '笔记');
    await tester.pumpAndSettle();
    return;
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.windows,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: repaint,
        child: Scaffold(
          body: NotesGallery(
            catalog: MemoryLibraryCatalog([entry]),
            store: notes,
            savedViews: savedViews,
            openDocument: (_) async => throw StateError('source is offline'),
            onRead: (_, _) async {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (_captureDirectory.isEmpty) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_captureDirectory/notes-header-$name.png').writeAsBytes(
        bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}
