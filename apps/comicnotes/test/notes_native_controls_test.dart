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
  testWidgets('macOS workspace mounts AppKit menus for filters and export', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    CNNativeGlass.available = true;
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(() {
      CNNativeGlass.available = false;
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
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
      kind: AnnotationKind.bookmark,
      body: '',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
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
    final controls = tester
        .widgetList<AppKitView>(find.byType(AppKitView))
        .expand(
          (view) =>
              ((view.creationParams! as Map)['items'] as List).cast<Map>(),
        )
        .toList();
    final export = controls.singleWhere((item) => item['label'] == '导出当前结果（1）');
    expect(export['symbol'], 'square.and.arrow.up');
    expect(
      (export['options'] as List).whereType<Map>().map((item) => item['label']),
      containsAll(['Markdown 与原图…', 'HTML 图文快照…', '导入 Eagle…']),
    );
    for (final label in ['来源范围', '内容类型', '排序', '标签匹配方式']) {
      final picker = controls.singleWhere((item) => item['label'] == label);
      expect(picker['kind'], 'menu');
      expect(picker['symbol'], 'chevron.down');
    }
    final toolbar = tester
        .widgetList<AppKitView>(find.byType(AppKitView))
        .singleWhere(
          (view) => ((view.creationParams! as Map)['items'] as List)
              .whereType<Map>()
              .any((item) => item['label'] == '回收站'),
        );
    final trash = ((toolbar.creationParams! as Map)['items'] as List)
        .whereType<Map>()
        .singleWhere((item) => item['label'] == '回收站');
    const toolbarChannel = MethodChannel('comicnotes/native-glass/9875');
    messenger.setMockMethodCallHandler(toolbarChannel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(toolbarChannel, null));
    toolbar.onPlatformViewCreated!(9875);
    await messenger.handlePlatformMessage(
      toolbarChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('action', {'id': trash['id']}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    final trashControls = tester
        .widgetList<AppKitView>(find.byType(AppKitView))
        .expand(
          (view) =>
              ((view.creationParams! as Map)['items'] as List).cast<Map>(),
        );
    expect(
      trashControls.singleWhere((item) => item['label'] == '返回笔记')['symbol'],
      'arrow.left',
    );
    expect(
      trashControls.singleWhere((item) => item['label'] == '笔记管理')['symbol'],
      'ellipsis.circle',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    CNNativeGlass.available = false;
  });
}
