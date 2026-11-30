import 'dart:io';

import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes/features/notes/note_gallery_layout.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/notes/saved_note_views.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'sync refresh reconciles selection across pages and removes deleted targets',
    (tester) async {
      _viewport(tester);
      final store = _store(count: 55);
      await _mount(tester, store);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择范围'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择当前结果的全部 55 则'));
      await tester.pumpAndSettle();
      expect(find.text('已选 55 则'), findsOneWidget);
      await tester.tap(find.byTooltip('下一页结果'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);

      store.save(
        Annotation.fromJson({
          ..._byId(store, 0).toJson(),
          'deletedAt': DateTime.utc(2026, 11, 19).toIso8601String(),
        }),
      );
      store.delete(const AnnotationId('note-1'));
      await _mount(tester, store, syncRevision: 1);
      expect(find.text('已选 53 则'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('上一页结果'));
      await tester.pumpAndSettle();
      expect(find.text('已选 53 则'), findsOneWidget);
      expect(_checked(tester), greaterThan(0));

      store.deleteAll(
        store.query(AnnotationQuery(limit: 100)).map((note) => note.id),
      );
      await _mount(tester, store, syncRevision: 2);
      expect(
        find.byKey(const ValueKey('notes-selection-toolbar')),
        findsNothing,
      );
      expect(find.textContaining('已选 '), findsNothing);

      await tester.tap(find.byTooltip('回收站'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('check-note-0')));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 则'), findsOneWidget);
      final trashed = store
          .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
          .single;
      store.save(Annotation.fromJson({...trashed.toJson(), 'deletedAt': null}));
      await _mount(tester, store, syncRevision: 3);
      expect(
        find.byKey(const ValueKey('notes-selection-toolbar')),
        findsNothing,
      );
      expect(find.textContaining('已选 '), findsNothing);
      expect(store.count(AnnotationQuery()), 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'sync refresh removes selection outside the filter without replacing an editor draft',
    (tester) async {
      _viewport(tester);
      final store = _store();
      await _mount(tester, store);
      await tester.enterText(find.byKey(const ValueKey('note-search')), '笔记');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      await tester.tap(_card(0));
      await tester.pumpAndSettle();
      final body = find.byKey(const ValueKey('note-body'));
      await tester.enterText(body, '正在撰写，尚未保存');
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('check-note-1')));
      await tester.tap(find.byKey(const ValueKey('check-note-2')));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 则'), findsOneWidget);

      store.save(
        Annotation.fromJson({..._byId(store, 1).toJson(), 'title': '其他名称'}),
      );
      store.save(
        Annotation.fromJson({
          ..._byId(store, 2).toJson(),
          'title': '笔记最新名称',
          'body': '另一入口刚更新的内容',
        }),
      );
      await _mount(tester, store, syncRevision: 1);
      expect(find.text('已选 1 则'), findsOneWidget);
      expect(_card(1), findsNothing);
      expect(tester.widget<TextField>(body).controller!.text, '正在撰写，尚未保存');
      expect(_byId(store, 0).body, '正文 0');
      expect(_byId(store, 2).body, '另一入口刚更新的内容');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'explicit selection, range selection and keyboard actions work without opening cards',
    (tester) async {
      _viewport(tester);
      final store = _store();
      await _mount(tester, store);
      await tester.tap(find.byKey(const ValueKey('notes-multi-select')));
      await tester.tap(_card(0));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(_card(2));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(_checked(tester), 3);
      expect(find.byType(NoteComposer), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(_checked(tester), 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_checked(tester), 0);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(_card(1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(_checked(tester), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tap(find.byKey(const ValueKey('note-search')));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(_checked(tester), 0);
      expect(store.count(AnnotationQuery()), 6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'delete key recycles selected notes and undo notice expires after navigating away',
    (tester) async {
      _viewport(tester);
      final store = _store();
      await _mount(tester, store);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('check-note-0')));
      await tester.tap(find.byKey(const ValueKey('check-note-1')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      expect(store.count(AnnotationQuery()), 4);
      expect(find.text('已移入回收站 2 则'), findsOneWidget);
      await tester.tap(find.byTooltip('离开工作区测试'));
      await tester.pumpAndSettle();
      expect(find.text('其他页面'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('已移入回收站 2 则'), findsNothing);
      expect(
        store.count(AnnotationQuery(deletion: AnnotationDeletion.deleted)),
        2,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'context rename preserves concurrent edits and copies a stable note link',
    (tester) async {
      _viewport(tester);
      final store = _store();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _mount(tester, store);
      await _context(tester, 0, '重命名…');
      await tester.enterText(find.byType(TextFormField), '真正想保留的一页');
      final latest = _byId(store, 0);
      store.save(
        Annotation.fromJson({
          ...latest.toJson(),
          'body': '另一入口的新正文',
          'tags': ['已更新'],
        }),
      );
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(_byId(store, 0).title, '真正想保留的一页');
      expect(_byId(store, 0).body, '另一入口的新正文');
      expect(_byId(store, 0).tags, ['已更新']);
      await _context(tester, 0, '复制回源链接');
      final link = Uri.parse(copied!);
      expect(link.scheme, 'manjian');
      expect(link.queryParameters['annotation'], 'note-0');
      expect(link.queryParameters['page'], 'page-0');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'context menu applies organization and recycling to selected notes',
    (tester) async {
      _viewport(tester);
      final store = _store();
      await _mount(tester, store);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('check-note-0')));
      await tester.tap(find.byKey(const ValueKey('check-note-1')));
      await tester.pumpAndSettle();
      await _context(tester, 0, '将已选 2 则标为已整理');
      expect(_byId(store, 0).reviewStatus, AnnotationReviewStatus.organized);
      expect(_byId(store, 1).reviewStatus, AnnotationReviewStatus.organized);
      expect(_byId(store, 2).reviewStatus, AnnotationReviewStatus.inbox);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      expect(_checked(tester), 0);
      await tester.tap(find.byKey(const ValueKey('check-note-0')));
      await tester.tap(find.byKey(const ValueKey('check-note-1')));
      await tester.pumpAndSettle();
      await _context(tester, 0, '将已选 2 则移入回收站…');
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('回收站'));
      await tester.pumpAndSettle();
      await _context(tester, 0, '恢复笔记');
      expect(store.count(AnnotationQuery()), 5);
      expect(
        store.count(AnnotationQuery(deletion: AnnotationDeletion.deleted)),
        1,
      );
      expect(_byId(store, 0).body, '正文 0');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('context menu returns keyboard focus to the workspace', (
    tester,
  ) async {
    _viewport(tester);
    final store = _store();
    await _mount(tester, store);
    await _context(tester, 1, '标为已整理');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    for (var index = 0; index < 3; index++) {
      expect(
        tester
            .widget<Checkbox>(find.byKey(ValueKey('check-note-$index')))
            .value,
        isTrue,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('trash management cleans only expired notes', (tester) async {
    _viewport(tester);
    final store = _store();
    final now = DateTime.now().toUtc();
    store.saveAll([
      Annotation.fromJson({
        ..._byId(store, 0).toJson(),
        'deletedAt': now.subtract(const Duration(days: 31)).toIso8601String(),
      }),
      Annotation.fromJson({
        ..._byId(store, 1).toJson(),
        'deletedAt': now.subtract(const Duration(days: 29)).toIso8601String(),
      }),
    ]);
    await _mount(tester, store);
    await tester.tap(find.byTooltip('回收站'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('回收站管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理已满 30 天的笔记…'));
    await tester.pumpAndSettle();
    expect(find.text('永久删除 1 则笔记？'), findsOneWidget);
    await tester.tap(find.text('永久删除'));
    await tester.pumpAndSettle();
    final remaining = store.query(
      AnnotationQuery(deletion: AnnotationDeletion.deleted),
    );
    expect(remaining.map((note) => note.id.value), ['note-1']);
    expect(store.count(AnnotationQuery()), 4);
  });

  testWidgets(
    'card size, layout and grouping persist and work headings filter by identity',
    (tester) async {
      _viewport(tester);
      final directory = Directory.systemTemp.createTempSync('notes-layout-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/preferences.json');
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      final store = _store();
      await _mount(tester, store, preferences: preferences);
      final initialWidth = tester.getSize(_card(0)).width;
      await tester.tap(find.byTooltip('显示'));
      await tester.pumpAndSettle();
      for (var step = 0; step < 2; step++) {
        await tester.tap(find.byTooltip('缩小笔记卡片'));
        await tester.pumpAndSettle();
      }
      expect(tester.getSize(_card(0)).width, lessThan(initialWidth));
      for (final layout in NoteGalleryLayout.values) {
        await tester.tap(find.byTooltip('笔记布局'));
        await tester.pumpAndSettle();
        await tester.tap(_menuItem(layout.label));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<NoteGalleryLayoutView>(find.byType(NoteGalleryLayoutView))
              .layout,
          layout,
        );
        expect(tester.takeException(), isNull);
        if (layout == NoteGalleryLayout.masonryHeight) {
          final restored = AppPreferencesStore(file: file);
          expect(restored.value.noteGalleryLayout, layout);
          restored.dispose();
        }
      }
      expect(find.text('本页 3 则'), findsNothing);
      final groupButton = find.byKey(const ValueKey('notes-group-by-work'));
      await tester.tap(groupButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NoteGalleryLayoutView>(find.byType(NoteGalleryLayoutView))
            .layout,
        NoteGalleryLayout.list,
      );
      expect(
        tester
            .widget<NoteGalleryLayoutView>(find.byType(NoteGalleryLayoutView))
            .groupByWork,
        isTrue,
      );
      expect(find.text('本页 3 则'), findsNWidgets(2));
      await tester.enterText(find.byKey(const ValueKey('note-search')), '笔记 0');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(find.text('1 则笔记'), findsOneWidget);
      await tester.tap(find.text('仅看这个作品'));
      await tester.pumpAndSettle();
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(find.text('作品 · 系列甲'), findsOneWidget);
      expect(find.byKey(const ValueKey('note-card-note-1')), findsNothing);
      expect(find.byKey(const ValueKey('note-card-note-3')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = AppPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      expect(reopened.value.noteGalleryCardWidth, 160);
      expect(reopened.value.noteGalleryLayout, NoteGalleryLayout.list);
      expect(reopened.value.noteGalleryGroupByWork, isTrue);
      await _mount(tester, store, preferences: reopened);
      expect(
        tester
            .widget<NoteGalleryLayoutView>(find.byType(NoteGalleryLayoutView))
            .groupByWork,
        isTrue,
      );
      await tester.tap(find.byTooltip('显示'));
      await tester.pumpAndSettle();
      await tester.tap(groupButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(reopened.value.noteGalleryGroupByWork, isFalse);
      expect(reopened.value.noteGalleryLayout, NoteGalleryLayout.list);
      expect(find.text('本页 3 则'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'rapid detail requests create one dialog and leave the workspace responsive',
    (tester) async {
      _viewport(tester, width: 760);
      await _mount(tester, _store());
      final state = tester.state<NotesGalleryState>(find.byType(NotesGallery));
      for (var index = 0; index < 3; index++) {
        final first = state.openAnnotation(const AnnotationId('note-0'));
        final second = state.openAnnotation(const AnnotationId('note-1'));
        await tester.pumpAndSettle();
        expect(find.byType(NoteComposer), findsOneWidget);
        expect(find.byType(Dialog), findsOneWidget);
        await tester.tap(find.byTooltip('关闭详情'));
        await tester.pumpAndSettle();
        await Future.wait([first, second]);
        expect(find.byType(Dialog), findsNothing);
      }
      await tester.tap(find.byKey(const ValueKey('notes-multi-select')));
      await tester.tap(_card(0));
      await tester.pumpAndSettle();
      expect(_checked(tester), 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('work scope is reversible without changing saved filters', (
    tester,
  ) async {
    _viewport(tester);
    final store = _store();
    for (final index in [0, 1, 3, 4, 5]) {
      final note = _byId(store, index);
      store.save(
        Annotation.fromJson({
          ...note.toJson(),
          'title': index == 5 ? '其他内容' : '留白 $index',
          'tags': [index == 1 ? '其他标签' : '构图'],
          'reviewStatus': index == 4 ? 'organized' : 'inbox',
        }),
      );
    }
    final saved = SavedNoteViews();
    final view = saved.create(
      '待整理的留白',
      NoteViewFilter(
        range: (scope: NoteViewScope.all, identity: null, page: null),
        kind: AnnotationKind.pageNote,
        reviewStatus: AnnotationReviewStatus.inbox,
        tagMatch: AnnotationTagMatch.all,
        sort: AnnotationSort.updatedAt,
        tags: const ['构图'],
        text: '留白',
      ),
    );
    final preferences = AppPreferencesStore()..setNoteGalleryGroupByWork(true);
    addTearDown(preferences.dispose);
    await _mount(tester, store, preferences: preferences, savedViews: saved);
    await tester.tap(find.byTooltip('已保存视图'));
    await tester.pumpAndSettle();
    await tester.tap(_menuItem(view.name));
    await tester.pumpAndSettle();
    expect(find.text('2 则笔记'), findsOneWidget);

    final work = find
        .ancestor(of: find.text('系列甲').first, matching: find.byType(Column))
        .first;
    await tester.tap(find.descendant(of: work, matching: find.text('仅看这个作品')));
    await tester.pumpAndSettle();
    expect(find.text('作品 · 系列甲'), findsOneWidget);
    expect(find.text('1 则笔记'), findsOneWidget);
    final modifiedView = find.descendant(
      of: find.byTooltip('已保存视图'),
      matching: find.byType(Badge),
    );
    expect(modifiedView, findsOneWidget);
    expect(_card(0), findsOneWidget);
    expect(_card(1), findsNothing);
    expect(_card(3), findsNothing);

    await tester.tap(find.byTooltip('移除来源筛选'));
    await tester.pumpAndSettle();
    expect(find.text('2 则笔记'), findsOneWidget);
    expect(modifiedView, findsNothing);
    expect(_card(3), findsOneWidget);
    expect(saved.views.single.filter.sameAs(view.filter), isTrue);
  });
}

void _viewport(WidgetTester tester, {double width = 1320}) {
  tester.view.physicalSize = Size(width, 1050);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

MemoryAnnotationStore _store({int count = 6}) => MemoryAnnotationStore([
  for (var index = 0; index < count; index++)
    Annotation(
      id: 'note-$index',
      documentId: index < 3 ? 'doc-a' : 'doc-b',
      pageId: 'page-$index',
      pageIndex: index,
      kind: AnnotationKind.pageNote,
      title: '笔记 $index',
      body: '正文 $index',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ),
]);

Annotation _byId(MemoryAnnotationStore store, int index) => store
    .query(AnnotationQuery(annotationIds: [AnnotationId('note-$index')]))
    .single;
Finder _card(int index) => find.byKey(ValueKey('note-card-note-$index'));
Finder _menuItem(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
    )
    .last;
int _checked(WidgetTester tester) => tester
    .widgetList<Checkbox>(find.byType(Checkbox))
    .where((checkbox) => checkbox.value == true)
    .length;

Future<void> _context(WidgetTester tester, int index, String action) async {
  await tester.tap(
    _card(index),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  MemoryAnnotationStore store, {
  AppPreferencesStore? preferences,
  SavedNoteViews? savedViews,
  int syncRevision = 0,
}) async {
  final catalog = MemoryLibraryCatalog([
    for (final (suffix, title) in [('a', '系列甲'), ('b', '系列乙')])
      LibraryEntry(
        series: Series(id: SeriesId('series-$suffix'), title: title),
        publication: Publication(
          id: PublicationId('volume-$suffix'),
          seriesId: SeriesId('series-$suffix'),
          title: '第 1 卷',
        ),
        document: Document(
          id: DocumentId('doc-$suffix'),
          format: DocumentFormat.cbz,
          pageCount: 10,
        ),
      ),
  ]);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Builder(
        builder: (context) => Scaffold(
          body: NotesGallery(
            catalog: catalog,
            store: store,
            preferences: preferences,
            savedViews: savedViews,
            syncRevision: syncRevision,
            openDocument: (_) async =>
                throw StateError('unused bookmark source'),
            onRead: (_, _) async {},
          ),
          floatingActionButton: IconButton(
            tooltip: '离开工作区测试',
            icon: const Icon(Icons.home),
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('其他页面')),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
