import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/notes/note_layout_glyph.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [390.0, 1000.0]) {
    testWidgets('selection is toolbar-only until entered at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      final entry = LibraryEntry(
        series: Series(id: const SeriesId('s'), title: '测试系列'),
        publication: const Publication(
          id: PublicationId('v'),
          seriesId: SeriesId('s'),
          title: '第1卷',
        ),
        document: Document(
          id: const DocumentId('d'),
          format: DocumentFormat.cbz,
          pageCount: 20,
        ),
      );
      final store = MemoryAnnotationStore([
        for (var i = 0; i < 3; i++)
          Annotation(
            id: 'n$i',
            documentId: 'd',
            pageId: 'p$i',
            pageIndex: i,
            kind: AnnotationKind.pageNote,
            title: '章节 $i',
            body: '',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: NotesGallery(
              catalog: MemoryLibraryCatalog([entry]),
              store: store,
              preferences: preferences,
              openDocument: (_) async => throw StateError('source is offline'),
              onRead: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选择本页'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byKey(const ValueKey('notes-multi-select')), findsOneWidget);
      expect(find.byType(NoteLayoutGlyph), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('notes-multi-select')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-multi-select')), findsNothing);
      expect(find.byType(Checkbox), findsNWidgets(3));
      await tester.tap(find.byTooltip('选择范围'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择本页'));
      await tester.pumpAndSettle();
      expect(find.text('已选 3 则'), findsOneWidget);
      await tester.tap(find.byTooltip('导出笔记'));
      await tester.pumpAndSettle();
      expect(find.text('已选 3 则笔记'), findsOneWidget);
      expect(find.text('全部 3 则笔记'), findsNothing);
      await tester.tapAt(const Offset(12, 10));
      await tester.pumpAndSettle();
      expect(find.text('完成选择'), findsOneWidget);
      await tester.tap(find.text('完成选择'));
      await tester.pumpAndSettle();
      expect(find.text('选择本页'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('card-size slider does not persist every move', (tester) async {
    final values = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: NoteThumbnailScale(value: 220, onChanged: values.add),
          ),
        ),
      ),
    );
    final slider = find.byKey(const ValueKey('notes-thumbnail-scale'));
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(12, 0));
    await tester.pump();
    expect(values, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(values.length, 1);
    expect(AppPreferences.noteGalleryCardWidths, contains(values.single));
  });
}
