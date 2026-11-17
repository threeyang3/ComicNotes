import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('library navigation keeps reading aids out of main sections', (
    tester,
  ) async {
    _viewport(tester);
    final sections = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: Scaffold(
          body: LibrarySidebar(
            width: 240,
            iconsOnly: false,
            selected: '全部',
            onSelected: sections.add,
            shelves: const [],
            shelfIcons: const {},
            onChangeShelfIcon: (_) {},
            onCreateShelf: () {},
            onDeleteShelf: (_) {},
            onRenameShelf: (_) {},
            onMoveShelf: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('笔记'), findsOneWidget);
    expect(find.textContaining('生词本'), findsNothing);
    expect(find.textContaining('翻译'), findsNothing);
    await tester.tap(find.text('笔记'));
    await tester.pumpAndSettle();
    expect(sections, ['笔记']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'notes management has no vocabulary item without its host callback',
    (tester) async {
      _viewport(tester);
      await _mountNotes(tester, MemoryAnnotationStore());
      expect(find.textContaining('生词本'), findsNothing);
      await tester.tap(find.byTooltip('笔记管理'));
      await tester.pumpAndSettle();
      expect(find.text('标签管理…'), findsOneWidget);
      expect(find.textContaining('生词本'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'secondary vocabulary action retains a dirty note without attachments',
    (tester) async {
      _viewport(tester);
      final note = Annotation(
        id: 'note',
        documentId: 'book',
        publicationId: 'volume',
        pageId: 'page',
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: '原有读后感',
        createdAt: DateTime.utc(2026, 11, 17),
        updatedAt: DateTime.utc(2026, 11, 17),
      );
      final store = MemoryAnnotationStore([note]);
      var openings = 0;
      await _mountNotes(
        tester,
        store,
        openVocabulary: (context) async {
          openings++;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('测试生词本'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('返回笔记'),
                ),
              ],
            ),
          );
        },
      );
      expect(openings, 0);
      expect(find.textContaining('生词本'), findsNothing);
      final card = find
          .ancestor(
            of: find.text('原有读后感').first,
            matching: find.byType(InkWell),
          )
          .first;
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(NoteComposer), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('note-body')),
        '正在编辑但还没保存的感想',
      );
      expect(store.forPage('book', 'page').single.body, '原有读后感');
      await tester.tap(find.byTooltip('笔记管理'));
      await tester.pumpAndSettle();
      expect(find.text('生词本…'), findsOneWidget);
      final attachments = tester.widget<PopupMenuItem<Object?>>(
        find.ancestor(
          of: find.text('附件管理…'),
          matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        ),
      );
      expect(attachments.enabled, isFalse);
      await tester.tap(find.text('生词本…'));
      await tester.pumpAndSettle();
      expect(openings, 1);
      expect(find.text('测试生词本'), findsOneWidget);
      expect(find.text('放弃未保存的修改？'), findsNothing);
      await tester.tap(find.text('返回笔记'));
      await tester.pumpAndSettle();
      expect(find.byType(NoteComposer), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('note-body')))
            .controller!
            .text,
        '正在编辑但还没保存的感想',
      );
      expect(store.forPage('book', 'page').single.body, '原有读后感');
      expect(find.textContaining('生词本'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mountNotes(
  WidgetTester tester,
  MemoryAnnotationStore store, {
  Future<void> Function(BuildContext)? openVocabulary,
}) async {
  final preferences = AppPreferencesStore();
  addTearDown(preferences.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: NotesGallery(
            catalog: MemoryLibraryCatalog([
              LibraryEntry(
                series: Series(id: const SeriesId('series'), title: '漫画'),
                publication: const Publication(
                  id: PublicationId('volume'),
                  seriesId: SeriesId('series'),
                  title: '第一卷',
                ),
                document: Document(
                  id: const DocumentId('book'),
                  format: DocumentFormat.cbz,
                  pageCount: 1,
                ),
              ),
            ]),
            store: store,
            preferences: preferences,
            openDocument: (_) async => throw StateError('source is offline'),
            onRead: (_, _) async {},
            onOpenVocabulary: openVocabulary == null
                ? null
                : () => openVocabulary(context),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
