import 'dart:io';

import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/notes/saved_note_views.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late File viewsFile;
  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-saved-views-');
    viewsFile = File('${root.path}/${SavedNoteViews.fileName}');
  });
  tearDown(() => root.deleteSync(recursive: true));

  testWidgets(
    'macOS saves a filter through the native name form',
    (tester) async {
      CNNativeGlass.available = false;
      const formChannel = MethodChannel('comicnotes/forms');
      final messenger = tester.binding.defaultBinaryMessenger;
      Map? form;
      messenger.setMockMethodCallHandler(formChannel, (call) async {
        expect(call.method, 'show');
        form = call.arguments as Map;
        return {'name': 'Mac 筛选'};
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(formChannel, null);
      });
      final notes = MemoryAnnotationStore();
      final saved = SavedNoteViews(file: viewsFile);
      await _mount(tester, notes, [], saved);
      await _choose(tester, '已保存视图', '保存当前筛选…');
      expect(form!['title'], '保存当前筛选');
      final field = (form!['fields'] as List).single as Map;
      expect(field['required'], isTrue);
      expect(field['maxLength'], 80);
      expect(saved.views.single.name, 'Mac 筛选');
      expect(find.text('Mac 筛选'), findsNothing);
      final savedViews = tester.getSemantics(find.byTooltip('已保存视图'));
      expect(savedViews.getSemanticsData().value, 'Mac 筛选');
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'saved series filter reopens with new matching volumes and never binds a same-name work',
    (tester) async {
      const a = SeriesId('work-a');
      const b = SeriesId('work-b');
      final first = _entry('first', a);
      final different = _entry('same-name', b);
      final notes = MemoryAnnotationStore([
        _note(first, 'first note'),
        _note(different, 'different work'),
      ]);
      await _mount(tester, notes, [
        first,
        different,
      ], SavedNoteViews(file: viewsFile));
      await _choose(tester, '来源范围', '当前作品');
      await _choose(tester, '参考出处', '同名漫画 / first');
      await _choose(tester, '整理状态', '待整理');
      await _choose(tester, '排序', '作品内阅读顺序');
      await tester.enterText(find.byKey(const ValueKey('note-search')), '摘录');
      await tester.pump(const Duration(milliseconds: 200));
      await _choose(tester, '已保存视图', '保存当前筛选…');
      await tester.enterText(find.byType(TextFormField).last, '常看的摘录');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();

      final persisted = SavedNoteViews(file: viewsFile);
      expect(persisted.views.single.filter.range.identity, a);
      expect(
        persisted.views.single.filter.reviewStatus,
        AnnotationReviewStatus.inbox,
      );
      expect(persisted.views.single.filter.sort, AnnotationSort.readingOrder);
      expect(persisted.views.single.filter.text, '摘录');

      // The original reference leaves the catalog. Its snapshot still matches,
      // as does a later volume with the same stable series identity.
      final later = _entry('later', a);
      notes.save(_note(later, 'later note'));
      await _mount(tester, notes, [different, later], persisted);
      await _choose(tester, '已保存视图', '常看的摘录');
      expect(find.text('2 则笔记'), findsOneWidget);
      expect(find.text('摘录 first note'), findsOneWidget);
      expect(find.text('摘录 later note'), findsOneWidget);
      expect(find.text('摘录 different work'), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('note-search')),
        'later',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      final modifiedView = find.descendant(
        of: find.byTooltip('已保存视图'),
        matching: find.byType(Badge),
      );
      expect(modifiedView, findsOneWidget);
      expect(SavedNoteViews(file: viewsFile).views.single.filter.text, '摘录');
      await _choose(tester, '已保存视图', '更新此视图');
      expect(modifiedView, findsNothing);
      expect(SavedNoteViews(file: viewsFile).views.single.filter.text, 'later');

      await _choose(tester, '已保存视图', '重命名视图…');
      await tester.enterText(find.byType(TextFormField).last, '仅后续摘录');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '重命名'));
      await tester.pumpAndSettle();
      expect(SavedNoteViews(file: viewsFile).views.single.name, '仅后续摘录');
      await _choose(tester, '已保存视图', '另存为…');
      await tester.enterText(find.byType(TextFormField).last, '独立筛选');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(SavedNoteViews(file: viewsFile).views.map((view) => view.name), [
        '仅后续摘录',
        '独立筛选',
      ]);
      await _choose(tester, '已保存视图', '删除视图…');
      await tester.tap(find.text('删除视图'));
      await tester.pumpAndSettle();
      expect(SavedNoteViews(file: viewsFile).views.single.name, '仅后续摘录');
      expect(notes.count(AnnotationQuery()), 3);
      expect(notes.forDocument('later').single.tags, ['构图']);

      notes.delete('first note');
      notes.delete('later note');
      await _mount(tester, notes, [different], SavedNoteViews(file: viewsFile));
      await _choose(tester, '已保存视图', '仅后续摘录');
      expect(find.text('0 则笔记'), findsOneWidget);
      expect(find.text('已保存视图的来源范围暂不可用。可修改来源范围后更新视图。'), findsOneWidget);
      await _choose(tester, '参考出处', '同名漫画 / same-name');
      expect(modifiedView, findsOneWidget);
      expect(find.text('已保存视图的来源范围暂不可用。可修改来源范围后更新视图。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('saved page matches only the original document and page ID', (
    tester,
  ) async {
    const work = SeriesId('work-a');
    final first = _entry('first', work);
    final later = _entry('later', work);
    final notes = MemoryAnnotationStore([
      _note(first, 'exact page', page: 'shared'),
      _note(first, 'different page', page: 'other'),
      _note(later, 'different document', page: 'shared'),
    ]);
    final saved = SavedNoteViews(file: viewsFile)
      ..create(
        '单页摘录',
        _filter(
          scope: NoteViewScope.page,
          identity: first.document.id,
          page: const PageId('shared'),
        ),
      );
    await _mount(tester, notes, [], saved);
    await _choose(tester, '已保存视图', '单页摘录');
    expect(find.text('1 则笔记'), findsOneWidget);
    expect(find.text('摘录 exact page'), findsOneWidget);
    expect(find.text('摘录 different page'), findsNothing);
    expect(find.text('摘录 different document'), findsNothing);

    notes.delete('exact page');
    await _mount(tester, notes, [later], SavedNoteViews(file: viewsFile));
    await _choose(tester, '已保存视图', '单页摘录');
    expect(find.text('0 则笔记'), findsOneWidget);
    expect(find.text('已保存视图的来源范围暂不可用。可修改来源范围后更新视图。'), findsOneWidget);
  });

  testWidgets('old bookmark-only views remain saved without including notes', (
    tester,
  ) async {
    final entry = _entry('first', const SeriesId('work'));
    final bookmark = Annotation.fromJson({
      ..._note(entry, 'bookmarked page').toJson(),
      'kind': AnnotationKind.bookmark.name,
    });
    final notes = MemoryAnnotationStore([
      _note(entry, 'visible note'),
      bookmark,
    ]);
    final saved = SavedNoteViews(file: viewsFile)
      ..create(
        '旧书签视图',
        _filter(scope: NoteViewScope.all, kind: AnnotationKind.bookmark),
      );
    final originalViews = viewsFile.readAsStringSync();
    await _mount(tester, notes, [entry], saved);
    expect(find.text('1 则笔记'), findsOneWidget);
    await _choose(tester, '已保存视图', '旧书签视图');
    expect(find.text('0 则笔记'), findsOneWidget);
    expect(find.text('页面书签可在阅读器的页面与笔记导航中查看。'), findsOneWidget);
    expect(viewsFile.readAsStringSync(), originalViews);
    expect(
      notes.forDocument(entry.document.id).map((note) => note.id),
      contains(bookmark.id),
    );
  });

  test(
    'full library backup restores saved filters along with the database',
    () async {
      final data = Directory('${root.path}/data')..createSync();
      final destination = Directory('${root.path}/backups')..createSync();
      final db = sqlite3.open('${data.path}/comicnotes.sqlite');
      migrateComicNotesDatabase(db);
      db.dispose();
      final file = File('${data.path}/${SavedNoteViews.fileName}');
      final saved = SavedNoteViews(file: file);
      final view = saved.create(
        '备份的卷册筛选',
        _filter(
          scope: NoteViewScope.volume,
          identity: const PublicationId('volume'),
        ),
      );
      final service = LibraryBackup(data.path);
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      saved.delete(view);
      await service.applyPendingRestore();
      final restored = SavedNoteViews(file: file).views.single;
      expect(restored.id, view.id);
      expect(restored.name, view.name);
      expect(restored.filter.sameAs(view.filter), isTrue);
    },
  );
}

NoteViewFilter _filter({
  required NoteViewScope scope,
  ValueId? identity,
  PageId? page,
  AnnotationKind kind = AnnotationKind.pageNote,
}) => NoteViewFilter(
  range: (scope: scope, identity: identity, page: page),
  kind: kind,
  reviewStatus: AnnotationReviewStatus.inbox,
  tagMatch: AnnotationTagMatch.all,
  sort: AnnotationSort.updatedAt,
  tags: ['构图'],
  text: '摘录',
);

LibraryEntry _entry(String id, SeriesId seriesId) => LibraryEntry(
  series: Series(id: seriesId, title: '同名漫画'),
  publication: Publication(
    id: PublicationId('volume-$id'),
    seriesId: seriesId,
    title: id,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 4,
  ),
);

Annotation _note(LibraryEntry entry, String id, {String page = 'page'}) =>
    Annotation(
      id: id,
      documentId: entry.document.id,
      publicationId: entry.publication.id,
      pageId: page,
      kind: AnnotationKind.pageNote,
      source: AnnotationSourceSnapshot(
        seriesTitle: entry.series.title,
        seriesId: entry.series.id,
        publicationTitle: entry.publication.title,
      ),
      body: '摘录 $id',
      tags: ['构图'],
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

Future<void> _mount(
  WidgetTester tester,
  AnnotationStore notes,
  List<LibraryEntry> entries,
  SavedNoteViews saved,
) async {
  tester.view.physicalSize = const Size(1320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light(),
      home: Scaffold(
        body: NotesGallery(
          catalog: MemoryLibraryCatalog(entries),
          store: notes,
          savedViews: saved,
          openDocument: (_) async => throw StateError('source is offline'),
          onRead: (_, _) async {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String tooltip, String label) async {
  if (find.byTooltip(tooltip).evaluate().isEmpty) {
    await tester.tap(find.byTooltip('打开筛选栏'));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.byTooltip(tooltip));
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}
