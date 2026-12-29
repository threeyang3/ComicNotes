import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_backup.dart';
import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes/features/notes/note_publication_store.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _bodyKey = ValueKey('note-body');
const _tagsKey = ValueKey('note-tags');
const _listKey = PageStorageKey('note-list');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('UI_CAPTURE');
  setUpAll(() async {
    if (capture && File('/System/Library/Fonts/SFNS.ttf').existsSync()) {
      final loader = FontLoader('.AppleSystemUIFont');
      loader.addFont(
        Future.value(
          ByteData.sublistView(
            File('/System/Library/Fonts/STHeiti Medium.ttc').readAsBytesSync(),
          ),
        ),
      );
      await loader.load();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons');
      cupertino.addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
      await cupertino.load();
    }
  });

  testWidgets('detail retains its draft across both window breakpoints', (
    tester,
  ) async {
    _viewport(tester);
    final store = MemoryAnnotationStore([_note(0), _note(1)]);
    await _mount(tester, store);
    await tester.tap(_card(_title(0)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_bodyKey), '宽窗中尚未保存的感想');

    tester.view.physicalSize = const Size(760, 900);
    await tester.pumpAndSettle();
    expect(find.byType(NoteComposer), findsOneWidget);
    expect(_body(tester), '宽窗中尚未保存的感想');
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1320, 900);
    await tester.pumpAndSettle();
    expect(_body(tester), '宽窗中尚未保存的感想');

    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(760, 900);
    await tester.pumpAndSettle();
    await tester.tap(_card(_title(0)));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.enterText(find.byKey(_bodyKey), '窄窗中尚未保存的感想');
    tester.view.physicalSize = const Size(1320, 900);
    await tester.pumpAndSettle();
    expect(find.byType(NoteComposer), findsOneWidget);
    expect(_body(tester), '窄窗中尚未保存的感想');
    expect(store.forDocument('doc').first.body, _title(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('narrow detail scrim guards unsaved text after resize', (
    tester,
  ) async {
    _viewport(tester);
    final store = MemoryAnnotationStore([_note(0)]);
    await _mount(tester, store);
    await tester.tap(_card(_title(0)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_bodyKey), '保留这段草稿');
    tester.view.physicalSize = const Size(760, 900);
    await tester.pumpAndSettle();

    Future<void> tapScrim() async {
      await tester.tapAt(const Offset(100, 450));
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
    }

    await tapScrim();
    await tester.tap(find.widgetWithText(TextButton, '取消').last);
    await tester.pumpAndSettle();
    expect(_body(tester), '保留这段草稿');
    await tapScrim();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.byType(NoteComposer), findsNothing);
    expect(store.forDocument('doc').single.body, _title(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelled detail switch and failed save preserve the draft', (
    tester,
  ) async {
    _viewport(tester);
    final store = _FailOnceStore([_note(0), _note(1)]);
    await _mount(tester, store);
    await tester.tap(_card(_title(0)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_bodyKey), '原笔记的未保存草稿');
    await tester.tap(_card(_title(1)));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消').last);
    await tester.pumpAndSettle();
    expect(_body(tester), '原笔记的未保存草稿');
    expect(
      tester.widget<NoteComposer>(find.byType(NoteComposer)).note.id.value,
      'note-0',
    );

    await tester.tap(_card(_title(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(_body(tester), _title(1));
    await tester.enterText(find.byKey(_bodyKey), '保存失败后保留的感想');
    await tester.enterText(find.byKey(_tagsKey), '表情，重试标签');
    store.failNextSave = true;
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('输入和出处已保留'), findsOneWidget);
    expect(_body(tester), '保存失败后保留的感想');
    expect(store.forPage('doc', 'page-1').single.body, _title(1));

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final saved = store.forPage('doc', 'page-1').single;
    expect(saved.body, '保存失败后保留的感想');
    expect(saved.tags.toSet(), {'表情', '重试标签'});
    expect(saved.region!.toJson(), _note(1).region!.toJson());
    expect(store.forPage('doc', 'page-0').single.body, _title(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'return from source retains filters list position and selected note',
    (tester) async {
      _viewport(tester);
      final store = MemoryAnnotationStore([
        for (var i = 0; i < 24; i++) _note(i, tags: ['表情']),
      ]);
      AnnotationId? opened;
      await _mount(
        tester,
        store,
        onRead: (context, note) async {
          opened = note.id;
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (context) => Scaffold(
                appBar: AppBar(title: const Text('查阅漫画出处')),
                body: Center(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('返回工作区'),
                  ),
                ),
              ),
            ),
          );
        },
      );
      await _listView(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开筛选栏'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '表情'));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(_listKey), const Offset(0, -620));
      await tester.pumpAndSettle();
      final visibleCard = find
          .descendant(of: find.byKey(_listKey), matching: find.byType(InkWell))
          .hitTestable()
          .first;
      await tester.tap(visibleCard);
      await tester.pumpAndSettle();
      final selected = tester
          .widget<NoteComposer>(find.byType(NoteComposer))
          .note
          .id;
      final offset = tester
          .widget<ListView>(find.byKey(_listKey))
          .controller!
          .offset;
      expect(offset, greaterThan(0));
      await tester.tap(find.byTooltip('回到漫画'));
      await tester.pumpAndSettle();
      expect(opened, selected);
      await tester.tap(find.text('返回工作区'));
      await tester.pumpAndSettle();

      expect(find.byKey(_listKey), findsOneWidget);
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, '表情'))
            .selected,
        isTrue,
      );
      expect(
        tester.widget<ListView>(find.byKey(_listKey)).controller!.offset,
        closeTo(offset, .1),
      );
      expect(
        tester.widget<NoteComposer>(find.byType(NoteComposer)).note.id,
        selected,
      );
      expect(find.text('24 则笔记'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'review crosses pages and keeps its order through guarded edits',
    (tester) async {
      _viewport(tester);
      final store = _FailOnceStore([
        for (var index = 0; index < 50; index++) _note(index, tags: ['保留']),
        _bookmark(tags: ['保留']),
      ]);
      Annotation? opened;
      await _mount(tester, store, onRead: (_, note) async => opened = note);
      await _listView(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开筛选栏'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '保留'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页结果'));
      await tester.pumpAndSettle();
      await tester.tap(_card(_title(48)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多笔记操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('回顾当前结果'));
      await tester.pumpAndSettle();
      expect(find.text('回顾 49 / 50'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('回顾 48 / 50'), findsOneWidget);
      expect(_body(tester), _title(47));

      await tester.enterText(find.byKey(_bodyKey), '回顾时修改的草稿');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('回顾 48 / 50'), findsOneWidget);
      expect(find.text('保存并继续'), findsNothing);
      await tester.enterText(find.byKey(_tagsKey), '其他');
      store.failNextSave = true;
      await tester.tap(find.byTooltip('下一条'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并继续'));
      await tester.pumpAndSettle();
      expect(find.text('回顾 48 / 50'), findsOneWidget);
      expect(_body(tester), '回顾时修改的草稿');
      expect(store.forPage('doc', 'page-47').single.body, _title(47));

      await tester.tap(find.byTooltip('下一条'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并继续'));
      await tester.pumpAndSettle();
      expect(find.text('回顾 49 / 50'), findsOneWidget);
      expect(_body(tester), _title(48));
      expect(store.forPage('doc', 'page-47').single.tags, ['其他']);

      await tester.enterText(find.byKey(_bodyKey), '准备放弃的草稿');
      await tester.tap(find.byTooltip('回到漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃并继续'));
      await tester.pumpAndSettle();
      expect(opened?.id.value, 'note-48');
      expect(opened?.body, _title(48));
      expect(_body(tester), _title(48));
      expect(find.text('回顾 49 / 50'), findsOneWidget);

      await tester.tap(find.byTooltip('返回列表'));
      await tester.pumpAndSettle();
      expect(find.byKey(_listKey), findsOneWidget);
      expect(find.text('49 则笔记'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(_card(_title(49)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('publishing protects a failed draft and rejects mixed work', (
    tester,
  ) async {
    _viewport(tester);
    final support = Directory.systemTemp.createTempSync('manjian-work-note-');
    addTearDown(() => support.deleteSync(recursive: true));
    final store = _FailOnceStore([
      _note(0),
      Annotation.fromJson({..._note(1).toJson(), 'documentId': 'another-work'}),
    ]);
    await _mount(
      tester,
      store,
      catalog: MemoryLibraryCatalog(),
      publications: NotePublicationStore(support.path),
    );
    await tester.tap(_card(_title(0)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_bodyKey), '发布前未保存的草稿');

    Future<void> openPublish() async {
      await tester.tap(find.byTooltip('导出笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('追加到作品随记…'));
      await tester.pumpAndSettle();
    }

    store.failNextSave = true;
    await openPublish();
    await tester.tap(find.text('保存并继续'));
    await tester.pumpAndSettle();
    expect(_body(tester), '发布前未保存的草稿');
    expect(find.textContaining('输入和出处已保留'), findsOneWidget);
    expect(find.text('发布预览'), findsNothing);

    await openPublish();
    await tester.tap(find.text('放弃并继续'));
    await tester.pumpAndSettle();
    expect(find.text('所选摘录来自多个作品，请缩小范围后分次发布。'), findsOneWidget);
    expect(_body(tester), _title(0));
    expect(support.listSync(), isEmpty);
  });

  testWidgets('tag AND OR filters and batch adding preserve existing labels', (
    tester,
  ) async {
    _viewport(tester);
    final store = MemoryAnnotationStore([
      _note(0, tags: ['构图', '表情', '保留A']),
      _note(1, tags: ['表情', '保留B']),
      _note(2, tags: ['构图', '留白']),
    ]);
    await _mount(tester, store);
    await tester.tap(find.byTooltip('打开筛选栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '构图'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '表情'));
    await tester.pumpAndSettle();
    expect(find.text('1 则笔记'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);

    await tester.tap(find.byTooltip('标签匹配方式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('包含任意标签').last);
    await tester.pumpAndSettle();
    expect(find.text('3 则笔记'), findsOneWidget);
    await tester.tap(find.byTooltip('选择笔记'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(3));
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 则'), findsOneWidget);
    await tester.tap(find.byTooltip('整理已选笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加标签…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_tagsKey), '新标签');
    await tester.tap(find.widgetWithText(FilledButton, '添加标签'));
    await tester.pumpAndSettle();

    expect(store.forPage('doc', 'page-0').single.tags.toSet(), {
      '构图',
      '表情',
      '保留A',
      '新标签',
    });
    expect(store.forPage('doc', 'page-1').single.tags.toSet(), {
      '表情',
      '保留B',
      '新标签',
    });
    expect(store.forPage('doc', 'page-2').single.tags.toSet(), {'构图', '留白'});
    expect(find.text('已选 2 则'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'orphan notes stay searchable and editable without a library entry',
    (tester) async {
      _viewport(tester);
      final orphan = Annotation.fromJson({
        ..._note(0).toJson(),
        'title': '雨夜中的告别',
        'source': const AnnotationSourceSnapshot(
          seriesTitle: '已移除的作品',
          publicationTitle: '旧版第一卷',
          fingerprint: 'old-version',
          format: 'cbz',
        ).toJson(),
      });
      final store = MemoryAnnotationStore([orphan]);
      final catalog = MemoryLibraryCatalog();
      expect(galleryNotes(catalog, store, '雨夜').single.note.id, orphan.id);
      expect(
        galleryNotes(catalog, store, '已移除').single.sourceAvailable,
        isFalse,
      );
      await _mount(tester, store, catalog: catalog);
      expect(find.text('1 则笔记'), findsOneWidget);
      await tester.tap(_card('雨夜中的告别'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('回到漫画'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(find.textContaining('原作暂不可用'), findsOneWidget);
      expect(find.textContaining('附件缺失'), findsOneWidget);
      final health = find.byKey(const ValueKey('note-health-status-button'));
      expect(
        (tester.widget<IconButton>(health).icon as CNSystemSymbol).color,
        CNPalette.of(tester.element(health)).warning,
      );
      expect(
        find.byKey(const ValueKey('repair-note-attachment')),
        findsNothing,
      );
      await tester.tap(health);
      await tester.pumpAndSettle();
      expect(find.text('附件与来源校验'), findsOneWidget);
      expect(find.text('从原作修复附件'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已移除的作品'), findsWidgets);
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        '仍然保留的收藏',
      );
      await tester.enterText(find.byKey(_bodyKey), '原作移除后继续整理');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(store.forDocument('doc').single.title, '仍然保留的收藏');
      expect(store.forDocument('doc').single.body, '原作移除后继续整理');
      expect(
        store.forDocument('doc').single.source!.fingerprint,
        'old-version',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'restored series scope spans volumes without merging same-name works',
    (tester) async {
      _viewport(tester);
      final a = Series(id: const SeriesId('work-a'), title: '同名作品');
      // This stable ID is also the fallback document ID of a legacy note.
      final b = Series(id: const SeriesId('doc-3'), title: '同名作品');
      LibraryEntry entry(int index, Series series, String title) =>
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('volume-$index'),
              seriesId: series.id,
              title: title,
            ),
            document: Document(
              id: DocumentId('doc-$index'),
              format: DocumentFormat.cbz,
              pageCount: 10,
            ),
          );
      final entries = [
        entry(0, a, '第一卷'),
        entry(1, a, '第二卷'),
        entry(2, b, '另一卷'),
      ];
      final original = MemoryAnnotationStore([
        for (var i = 0; i < 4; i++)
          Annotation(
            id: 'note-$i',
            documentId: 'doc-$i',
            publicationId: 'volume-$i',
            pageId: 'page-$i',
            kind: AnnotationKind.pageNote,
            body: _title(i),
            source: i == 0 || i == 3
                ? AnnotationSourceSnapshot(
                    seriesTitle: '同名作品',
                    publicationTitle: i == 0 ? '第一卷' : '旧卷',
                  )
                : null,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
      ]);
      final restored = MemoryAnnotationStore();
      final emptyCatalog = MemoryLibraryCatalog();
      await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp(
          'note-series-restore-',
        );
        try {
          final backup = await NoteBackup(
            store: original,
            attachments: NoteAttachments('${root.path}/original'),
            catalog: MemoryLibraryCatalog(entries),
          ).create(root.path);
          final result = await NoteBackup(
            store: restored,
            attachments: NoteAttachments('${root.path}/restored'),
            catalog: emptyCatalog,
          ).restore(backup.directory);
          expect(result.created, 4);
        } finally {
          await root.delete(recursive: true);
        }
      });
      expect(emptyCatalog.entries, isEmpty);
      expect(restored.forDocument('doc-0').single.source!.seriesId, a.id);
      expect(restored.forDocument('doc-1').single.source!.seriesId, a.id);
      expect(restored.forDocument('doc-2').single.source!.seriesId, b.id);
      expect(restored.forDocument('doc-3').single.source!.seriesId, isNull);

      Future<void> choose(String field, String label) async {
        await tester.tap(find.byTooltip(field));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await _mount(tester, restored, catalog: emptyCatalog);
      await tester.tap(find.byTooltip('打开筛选栏'));
      await tester.pumpAndSettle();
      await choose('来源范围', '当前作品');
      await choose('参考出处', '同名作品 / 第一卷');
      expect(find.text('2 则笔记'), findsOneWidget);
      expect(find.text(_title(0)), findsOneWidget);
      expect(find.text(_title(1)), findsOneWidget);
      expect(find.text(_title(2)), findsNothing);
      expect(find.text(_title(3)), findsNothing);

      await choose('参考出处', '同名作品 / 另一卷');
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(find.text(_title(2)), findsOneWidget);
      expect(find.text(_title(3)), findsNothing);

      await choose('参考出处', '同名作品 / 旧卷');
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(find.text(_title(3)), findsOneWidget);
      expect(find.text(_title(2)), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await _mount(
        tester,
        restored,
        catalog: MemoryLibraryCatalog([entries.first]),
      );
      await tester.tap(find.byTooltip('打开筛选栏'));
      await tester.pumpAndSettle();
      await choose('来源范围', '当前作品');
      await choose('参考出处', '同名作品 / 第一卷');
      expect(find.text('2 则笔记'), findsOneWidget);
      expect(find.text(_title(1)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'batch trash persists beyond snackbar and supports selected restore and permanent removal',
    (tester) async {
      _viewport(tester);
      final bookmark = _bookmark();
      final recycledBookmark = _bookmark(
        id: 'recycled-bookmark',
        deletedAt: DateTime.utc(2025),
      );
      final store = MemoryAnnotationStore([
        _note(0),
        _note(1),
        _note(2),
        bookmark,
        recycledBookmark,
      ]);
      await _mount(tester, store);
      expect(find.text('3 则笔记'), findsOneWidget);
      expect(find.text(bookmark.title), findsNothing);
      expect(
        galleryNotes(MemoryLibraryCatalog(), store, bookmark.title),
        isEmpty,
      );
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).at(0));
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      expect(store.count(AnnotationQuery()), 2);
      expect(
        store.count(AnnotationQuery(deletion: AnnotationDeletion.deleted)),
        3,
      );
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(find.text('已移入回收站 2 则'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _mount(tester, store);
      await tester.tap(find.byTooltip('回收站'));
      await tester.pumpAndSettle();
      expect(find.text('2 则笔记'), findsOneWidget);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复所选'));
      await tester.pumpAndSettle();
      expect(store.count(AnnotationQuery()), 3);
      expect(
        store.count(AnnotationQuery(deletion: AnnotationDeletion.deleted)),
        2,
      );
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除所选…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除'));
      await tester.pumpAndSettle();
      expect(store.count(AnnotationQuery(deletion: AnnotationDeletion.all)), 4);
      expect(
        store.forDocument('doc').map((note) => note.id),
        contains(bookmark.id),
      );
      expect(
        store
            .query(
              AnnotationQuery(
                annotationIds: [recycledBookmark.id],
                deletion: AnnotationDeletion.deleted,
              ),
            )
            .single
            .deletedAt,
        recycledBookmark.deletedAt,
      );
      expect(find.text('回收站为空'), findsOneWidget);
      await tester.tap(find.byTooltip('返回笔记'));
      await tester.pumpAndSettle();
      expect(find.text('2 则笔记'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'bulk organized status is manual and tag merge preserves other labels',
    (tester) async {
      _viewport(tester);
      final store = MemoryAnnotationStore([
        _note(0, tags: ['表情', '保留']),
        _note(1, tags: ['人物表情']),
        _bookmark(tags: ['书签独有', '表情']),
      ]);
      await _mount(tester, store);
      await tester.tap(find.byTooltip('选择笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('整理已选笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标为已整理'));
      await tester.pumpAndSettle();
      expect(
        store.forPage('doc', 'page-0').single.reviewStatus,
        AnnotationReviewStatus.organized,
      );
      expect(
        store.forPage('doc', 'page-1').single.reviewStatus,
        AnnotationReviewStatus.inbox,
      );
      await tester.tap(find.byTooltip('笔记管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标签管理…'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ActionChip, '书签独有（1）'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('note-tag-search')),
        '人物',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 个匹配标签'), findsOneWidget);
      await tester.tap(find.widgetWithText(ActionChip, '人物表情（1）'));
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('manage-tags-from')))
            .controller!
            .text,
        '人物表情',
      );
      await tester.tap(find.byTooltip('清除笔记标签搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('manage-tags-from')),
        '表情，人物表情',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manage-tags-to')),
        '神态',
      );
      await tester.tap(find.widgetWithText(FilledButton, '应用'));
      await tester.pumpAndSettle();
      expect(store.forPage('doc', 'page-0').single.tags, ['保留', '神态']);
      expect(store.forPage('doc', 'page-1').single.tags, ['神态']);
      expect(store.forPage('doc', 'bookmark-page').single.tags, ['书签独有', '表情']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'orphan source directory keeps workspace result reads paginated',
    (tester) async {
      _viewport(tester);
      final store = _QuerySizeStore([for (var i = 0; i < 200; i++) _note(i)]);
      await _mount(tester, store, catalog: MemoryLibraryCatalog());
      expect(find.text('200 则笔记'), findsOneWidget);
      expect(store.queryLimits, isNotEmpty);
      expect(store.queryLimits.every((limit) => limit <= 60), isTrue);
      await tester.enterText(
        find.byKey(const ValueKey('note-search')),
        '画面随记 00',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text('1 则笔记'), findsOneWidget);
      expect(store.queryLimits.every((limit) => limit <= 60), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('workspace only prepares source data used by each query', (
    tester,
  ) async {
    _viewport(tester);
    const sourceCount = 1000;
    final series = Series(id: const SeriesId('series'), title: 'Shared title');
    final publication = Publication(
      id: const PublicationId('volume'),
      seriesId: series.id,
      title: 'Volume',
    );
    final catalog = MemoryLibraryCatalog([
      for (var index = 0; index < sourceCount; index++)
        LibraryEntry(
          series: series,
          publication: publication,
          document: Document(
            id: DocumentId(index == 0 ? 'doc' : 'doc-$index'),
            format: DocumentFormat.cbz,
            pageCount: 60,
          ),
        ),
    ]);
    final store = _QuerySizeStore([
      for (var index = 0; index < 60; index++) _note(index),
    ]);
    await _mount(tester, store, catalog: catalog);
    expect(find.text('60 则笔记'), findsOneWidget);

    ({int filters, int titleIds, int orderIds}) workFor(String text) {
      final filters = Set<AnnotationQuery>.identity()
        ..addAll(
          [
            ...store.counts,
            ...store.queries,
          ].where((query) => query.text == text && query.documentIds == null),
        );
      return (
        filters: filters.length,
        titleIds: filters.fold(
          0,
          (sum, query) => sum + query.sourceMatchDocumentIds.length,
        ),
        orderIds: filters.fold(
          0,
          (sum, query) => sum + query.documentOrder.length,
        ),
      );
    }

    final recent = workFor('');
    await tester.enterText(
      find.byKey(const ValueKey('note-search')),
      ' SHARED TITLE ',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('60 则笔记'), findsOneWidget);
    expect(find.byTooltip('下一页结果'), findsOneWidget);
    expect(
      (recent, workFor('shared title')),
      (
        (filters: 1, titleIds: 0, orderIds: 0),
        (filters: 1, titleIds: sourceCount, orderIds: 0),
      ),
    );
  });

  if (capture) {
    for (final variant in ['light', 'dark', 'compact']) {
      testWidgets('capture $variant notes workspace', (tester) async {
        _viewport(
          tester,
          size: variant == 'compact'
              ? const Size(760, 900)
              : const Size(1320, 900),
        );
        final key = GlobalKey();
        await _mount(
          tester,
          MemoryAnnotationStore([
            _note(0, tags: ['构图', '表情']),
            _note(1, tags: ['表情', '心动']),
            _note(2, tags: ['构图', '留白']),
          ]),
          boundary: key,
          dark: variant == 'dark',
        );
        await tester.tap(_card(_title(0)));
        await tester.pumpAndSettle();
        expect(find.byType(NoteComposer), findsOneWidget);
        expect(find.text('保存'), findsNothing);
        expect(tester.takeException(), isNull);
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File(
              '/tmp/notes-workspace-$variant.png',
            ).writeAsBytes(data.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}

void _viewport(WidgetTester tester, {Size size = const Size(1320, 900)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _listView(WidgetTester tester) async {
  await tester.tap(find.byTooltip('显示'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('笔记布局'));
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .ancestor(
          of: find.text('列表'),
          matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        )
        .last,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('完成'));
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  MemoryAnnotationStore store, {
  Future<void> Function(BuildContext, Annotation)? onRead,
  GlobalKey? boundary,
  bool dark = false,
  LibraryCatalog? catalog,
  NotePublicationStore? publications,
}) async {
  final series = Series(id: const SeriesId('series'), title: '画面的余韵');
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? CNTheme.dark() : CNTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: NotesGallery(
              catalog:
                  catalog ??
                  MemoryLibraryCatalog([
                    LibraryEntry(
                      series: series,
                      publication: Publication(
                        id: const PublicationId('volume'),
                        seriesId: series.id,
                        title: '第一卷',
                      ),
                      document: Document(
                        id: const DocumentId('doc'),
                        format: DocumentFormat.cbz,
                        pageCount: 24,
                      ),
                    ),
                  ]),
              store: store,
              publications: publications,
              openDocument: (_) async => throw StateError('source is offline'),
              onRead: (_, note) async => onRead?.call(context, note),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _title(int index) => '画面随记 ${index.toString().padLeft(2, '0')}';

Annotation _bookmark({
  String id = 'bookmark',
  DateTime? deletedAt,
  List<String> tags = const [],
}) => Annotation(
  id: id,
  documentId: 'doc',
  pageId: 'bookmark-page',
  kind: AnnotationKind.bookmark,
  body: '',
  title: '仅用于定位的页面书签',
  tags: tags,
  deletedAt: deletedAt,
  createdAt: DateTime.utc(2026, 11, 3),
  updatedAt: DateTime.utc(2026, 11, 3),
);

Annotation _note(int index, {List<String> tags = const []}) => Annotation(
  id: 'note-$index',
  documentId: 'doc',
  publicationId: 'volume',
  pageId: 'page-$index',
  pageIndex: index,
  kind: AnnotationKind.region,
  region: NormalizedRect(.1, .2, .8, .9),
  body: _title(index),
  tags: tags,
  createdAt: DateTime.utc(2026, 11, 2).subtract(Duration(minutes: index)),
  updatedAt: DateTime.utc(2026, 11, 2).subtract(Duration(minutes: index)),
);

Finder _card(String title) => find
    .ancestor(of: find.text(title).first, matching: find.byType(InkWell))
    .first;

String _body(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_bodyKey)).controller!.text;

class _FailOnceStore extends MemoryAnnotationStore {
  _FailOnceStore(super.seed);
  bool failNextSave = false;
  @override
  void save(Annotation note) {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('synthetic save failure');
    }
    super.save(note);
  }
}

class _QuerySizeStore extends MemoryAnnotationStore {
  _QuerySizeStore(super.seed);
  final counts = <AnnotationQuery>[];
  final queries = <AnnotationQuery>[];
  Iterable<int> get queryLimits => queries.map((query) => query.limit);

  @override
  int count(AnnotationQuery query) {
    counts.add(query);
    return super.count(query);
  }

  @override
  List<Annotation> query(AnnotationQuery query) {
    queries.add(query);
    return super.query(query);
  }
}
