import 'dart:convert';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('note image preview keeps the original canvas with glass off', (
    tester,
  ) async {
    final glassEnabled = ValueNotifier(true);
    final wasAvailable = CNNativeGlass.available;
    final wasAllowed = CNNativeGlass.systemAllowsGlass.value;
    CNNativeGlass.available = true;
    CNNativeGlass.systemAllowsGlass.value = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(() {
      CNNativeGlass.available = wasAvailable;
      CNNativeGlass.systemAllowsGlass.value = wasAllowed;
      glassEnabled.dispose();
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    });
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final series = Series(id: const SeriesId('preview-series'), title: '预览作品');
    final entry = LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('preview-volume'),
        seriesId: series.id,
        title: '图片卷',
      ),
      document: Document(
        id: const DocumentId('preview-document'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      ),
    );
    final note = Annotation(
      id: 'preview-note',
      documentId: entry.document.id.value,
      pageId: 'preview-page',
      kind: AnnotationKind.pageNote,
      body: '带图片的笔记',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final theme = CNTheme.dark().copyWith(platform: TargetPlatform.macOS);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: glassEnabled,
          builder: (context, enabled, child) =>
              CNLiquidGlassScope(enabled: enabled, child: child!),
          child: child,
        ),
        home: Scaffold(
          body: NotesGallery(
            catalog: MemoryLibraryCatalog([entry]),
            store: MemoryAnnotationStore([note]),
            openDocument: (_) async => throw StateError('offline'),
            attachments: const _PreviewAttachment(),
            onRead: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('note-card-preview-note')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('点击查看完整图片'));
    await tester.pumpAndSettle();

    final dialog = find.byType(Dialog);
    final scene = find.descendant(of: dialog, matching: find.byType(Material));
    final viewer = find.byType(InteractiveViewer);
    final backdrop = find.descendant(
      of: dialog,
      matching: find.byType(AppKitView),
    );
    final imageBounds = tester.getRect(viewer);
    Color? canvas() => tester.widget<Material>(scene.first).color;
    expect(canvas(), theme.dialogTheme.backgroundColor);
    expect(backdrop, findsOneWidget);
    expect(tester.getRect(backdrop).bottom, lessThanOrEqualTo(imageBounds.top));

    glassEnabled.value = false;
    await tester.pumpAndSettle();
    expect(backdrop, findsNothing);
    expect(canvas(), theme.dialogTheme.backgroundColor);
    expect(tester.getRect(viewer), imageBounds);
    await tester.tap(find.byTooltip('关闭完整图片'));
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('macOS workspace keeps filters, export and trash reachable', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    CNNativeGlass.available = true;
    final glassEnabled = ValueNotifier(false);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      CNNativeGlass.available = false;
      debugDefaultTargetPlatformOverride = null;
      glassEnabled.dispose();
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final series = Series(id: const SeriesId('s'), title: '原生工作区');
    final entry = LibraryEntry(
      series: series,
      publication: Publication(
        id: const PublicationId('v'),
        seriesId: series.id,
        title: '第一卷',
      ),
      document: Document(
        id: const DocumentId('d'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      ),
    );
    final note = Annotation(
      id: 'n',
      documentId: 'd',
      pageId: 'page',
      kind: AnnotationKind.pageNote,
      body: '',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: glassEnabled,
          builder: (context, enabled, child) =>
              CNLiquidGlassScope(enabled: enabled, child: child!),
          child: child,
        ),
        home: Scaffold(
          body: NotesGallery(
            catalog: MemoryLibraryCatalog([entry]),
            store: MemoryAnnotationStore([note]),
            openDocument: (_) async => throw StateError('unused'),
            onRead: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppKitView), findsNothing);
    await tester.tap(find.byTooltip('打开筛选栏'));
    await tester.pumpAndSettle();
    expect(find.byType(AppKitView), findsNothing);
    for (final label in ['来源范围', '内容类型', '排序', '标签匹配方式']) {
      expect(find.byTooltip(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byTooltip('导出当前结果（1）'));
    await tester.pumpAndSettle();
    for (final label in ['Markdown 与原图…', 'HTML 图文快照…', '导入 Eagle…']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(CNModalActivity.active.value, isFalse);

    await tester.tap(find.byKey(const ValueKey('note-card-n')));
    await tester.pumpAndSettle();
    final close = find.byTooltip('关闭详情');
    final closeBounds = tester.getRect(close);
    await tester.tap(find.byKey(const ValueKey('note-body')));
    await tester.pump();
    final editorFocus = FocusManager.instance.primaryFocus;

    glassEnabled.value = true;
    await tester.pumpAndSettle();
    final detailGlass = find.byWidgetPredicate(
      (widget) =>
          widget is AppKitView &&
          widget.viewType == 'comicnotes/glass-backdrop',
    );
    expect(
      tester
          .widgetList<AppKitView>(detailGlass)
          .map((widget) => tester.getRect(find.byWidget(widget)))
          .where((bounds) => bounds.contains(closeBounds.center)),
      hasLength(1),
    );
    expect(tester.getRect(close), closeBounds);
    expect(FocusManager.instance.primaryFocus, same(editorFocus));
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(close, findsNothing);

    glassEnabled.value = false;
    await tester.pumpAndSettle();
    expect(detailGlass, findsNothing);
    await tester.tap(find.byTooltip('回收站'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回笔记'), findsOneWidget);
    expect(find.byTooltip('笔记管理'), findsOneWidget);
    expect(find.text('回收站为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    CNNativeGlass.available = false;
  });
}

class _PreviewAttachment extends NoteAttachments {
  const _PreviewAttachment() : super('');

  @override
  Future<ResolvedAnnotationImage?> read(
    Annotation note,
  ) async => ResolvedAnnotationImage(
    bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
    ),
    quality: AnnotationImageQuality.original,
    alreadyCropped: true,
  );

  @override
  Future<NoteAttachmentInspection> inspect(Annotation note) async =>
      const NoteAttachmentInspection(state: NoteAttachmentState.healthy);
}
