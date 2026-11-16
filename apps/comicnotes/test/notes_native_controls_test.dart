import 'dart:io';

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
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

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
    await tester.tap(find.byTooltip('导出笔记'));
    await tester.pumpAndSettle();
    for (final label in [
      '导出 Markdown 与原图快照…',
      '增量导出到 Obsidian…',
      '导出 HTML 图文快照…',
      '导入到 Eagle…',
    ]) {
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
    expect(find.byTooltip('回收站管理'), findsOneWidget);
    expect(find.text('回收站为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    CNNativeGlass.available = false;
  });

  testWidgets(
    'iPad sends complete note exports to Files and cleans the temporary copy',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('comicnotes/ipad-files');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final note = Annotation(
        id: 'files-note',
        documentId: 'files-document',
        pageId: 'files-page',
        kind: AnnotationKind.pageNote,
        body: '通过文件导出的正文',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesGallery(
              catalog: MemoryLibraryCatalog(),
              store: MemoryAnnotationStore([note]),
              openDocument: (_) async => throw StateError('offline'),
              attachments: const _PreviewAttachment(),
              onRead: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final (label, extension, saved) in [
        ('导出 Markdown 与原图快照…', 'md', true),
        ('导出 HTML 图文快照…', 'html', false),
      ]) {
        Directory? stage;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'exportDirectory');
          final output = Directory(call.arguments as String);
          final exportStage = output.parent;
          expect(
            p.dirname(exportStage.path),
            p.normalize(Directory.systemTemp.path),
          );
          expect(
            p.basename(exportStage.path),
            startsWith('manjian-notes-export-'),
          );
          stage = exportStage;
          addTearDown(() {
            if (exportStage.existsSync()) {
              exportStage.deleteSync(recursive: true);
            }
          });
          final contents = File(
            p.join(output.path, '漫笺笔记.$extension'),
          ).readAsStringSync();
          expect(contents, contains(note.body));
          if (extension == 'md') {
            expect(contents, contains('assets/files-note.png'));
            expect(
              File(p.join(output.path, 'manifest.json')).existsSync(),
              isTrue,
            );
            expect(
              File(
                p.join(output.path, 'assets', 'files-note.png'),
              ).lengthSync(),
              greaterThan(0),
            );
          } else {
            expect(contents, contains('data:image/png;base64,'));
          }
          return saved;
        });

        await tester.tap(find.byTooltip('导出笔记'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        final result = find.textContaining(saved ? '已导出 1 则笔记' : '已取消导出');
        for (
          var attempt = 0;
          attempt < 200 && result.evaluate().isEmpty;
          attempt++
        ) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(result, findsOneWidget, reason: label);
        expect(stage, isNotNull);
        expect(stage!.existsSync(), isFalse);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'Obsidian export uses the selected folder and skips old notes on repeat',
    (tester) async {
      final destination = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-obsidian-export-test-'),
      ))!;
      addTearDown(() => destination.delete(recursive: true));
      const channel = MethodChannel('comicnotes/file-access');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var releases = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'pickFolder':
            return {
              'paths': [destination.path],
              'lease': 'test-lease',
            };
          case 'release':
            expect(call.arguments, 'test-lease');
            releases++;
            return null;
          default:
            throw UnsupportedError(call.method);
        }
      });

      final note = Annotation(
        id: 'obsidian-note',
        documentId: 'obsidian-doc',
        pageId: 'obsidian-page',
        kind: AnnotationKind.pageNote,
        body: '首次导出的摘录',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesGallery(
              catalog: MemoryLibraryCatalog(),
              store: MemoryAnnotationStore([note]),
              openDocument: (_) async => throw StateError('offline'),
              attachments: const _PreviewAttachment(),
              onRead: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final (added, skipped) in [(1, 0), (0, 1)]) {
        await tester.tap(find.byTooltip('导出笔记'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('增量导出到 Obsidian…'));
        final feedback = find.textContaining(
          'Obsidian：新增 $added 则，跳过已有 $skipped 则',
        );
        for (
          var attempt = 0;
          attempt < 200 && feedback.evaluate().isEmpty;
          attempt++
        ) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(feedback, findsOneWidget);
        await tester.pumpAndSettle();
      }
      expect(destination.listSync().whereType<Directory>(), hasLength(1));
      expect(releases, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'compact iPad notes show export scope and keep touch copy and selection',
    (tester) async {
      tester.view.physicalSize = const Size(480, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final note = Annotation(
        id: 'touch-note',
        documentId: 'touch-document',
        pageId: 'touch-page',
        kind: AnnotationKind.pageNote,
        body: '可通过触屏复制回源链接',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotesGallery(
              catalog: MemoryLibraryCatalog(),
              store: MemoryAnnotationStore([note]),
              openDocument: (_) async => throw StateError('offline'),
              attachments: const _PreviewAttachment(),
              onRead: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-export-menu')));
      await tester.pumpAndSettle();
      expect(find.text('导出 · 全部 1 则笔记'), findsOneWidget);
      expect(find.text('增量导出到 Obsidian…'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('note-card-touch-note'));
      await tester.longPress(card);
      await tester.pumpAndSettle();
      expect(find.text('已选 1 则'), findsOneWidget);
      await tester.tap(find.text('完成选择'));
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多笔记操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制回源链接'));
      await tester.pumpAndSettle();
      expect(Uri.parse(copied!).queryParameters['annotation'], note.id.value);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );
}

class _PreviewAttachment extends NoteAttachments {
  const _PreviewAttachment() : super('');

  @override
  Future<ResolvedAnnotationImage?> read(Annotation note) async =>
      ResolvedAnnotationImage(
        bytes: img.encodePng(img.Image(width: 1, height: 1)),
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
      );

  @override
  Future<NoteAttachmentInspection> inspect(Annotation note) async =>
      const NoteAttachmentInspection(state: NoteAttachmentState.healthy);
}
