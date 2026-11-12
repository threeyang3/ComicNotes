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
  testWidgets('macOS workspace keeps filters, export and trash reachable', (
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
    expect(find.byType(AppKitView), findsNothing);
    await tester.tap(find.byTooltip('打开筛选栏'));
    await tester.pumpAndSettle();
    final controls = tester
        .widgetList<AppKitView>(find.byType(AppKitView))
        .expand(
          (view) =>
              ((view.creationParams! as Map)['items'] as List).cast<Map>(),
        )
        .toList();
    for (final label in ['来源范围', '内容类型', '排序', '标签匹配方式']) {
      final picker = controls.singleWhere((item) => item['label'] == label);
      expect(picker['kind'], 'menu');
      expect(picker['symbol'], 'chevron.down');
    }
    const menuChannel = MethodChannel('comicnotes/context-menu');
    List<String> exportOptions = [];
    messenger.setMockMethodCallHandler(menuChannel, (call) async {
      expect(call.method, 'show');
      exportOptions = (call.arguments['items'] as List)
          .whereType<Map>()
          .map((item) => item['label'])
          .whereType<String>()
          .toList();
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(menuChannel, null));
    await tester.tap(find.byTooltip('导出当前结果（1）'));
    await tester.pumpAndSettle();
    expect(
      exportOptions,
      containsAll(['Markdown 与原图…', 'HTML 图文快照…', '导入 Eagle…']),
    );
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
