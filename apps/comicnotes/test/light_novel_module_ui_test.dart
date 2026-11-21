import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/light_novel/light_novel_library_page.dart';
import 'package:comicnotes/features/light_novel/light_novel_module_panel.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _seriesId = SeriesId('novel-series');
const _publicationId = PublicationId('novel-v1');
const _documentId = DocumentId('novel-zh');
const _anchor = LightNovelTextAnchor(
  documentId: _documentId,
  fingerprint: 'epub-text-v1:zh',
  href: 'OPS/chapter.xhtml',
  cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
  quote: '这段合成原文用来验证段落摘录。',
  chapterTitle: '第一章',
);

void main() {
  testWidgets(
    'optional module is absent by default and can be enabled from settings',
    (tester) async {
      final store = LightNovelStore();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(
            catalog: _catalog(),
            lightNovelStore: store,
            openDocument: (_) async =>
                throw StateError('No book opened by module settings'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('轻小说'), findsNothing);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(find.text('轻小说模块'), findsOneWidget);
      await tester.tap(find.text('管理模块…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('启用轻小说模块'));
      await tester.pumpAndSettle();
      expect(store.installed, isTrue);
      expect(store.enabled, isTrue);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('轻小说'), findsOneWidget);
      await tester.tap(find.text('轻小说'));
      await tester.pumpAndSettle();
      expect(find.text('把轻小说加入书架'), findsOneWidget);
      await tester.tap(find.text('从书库添加系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('合成轻小说'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(store.isLightNovelSeries(_seriesId), isTrue);
      expect(find.text('1 卷 · 2 个版本'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('series opens volumes and keeps translated editions separate', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    LibraryEntry? opened;
    await _mount(tester, store, onRead: (entry) => opened = entry);
    await tester.tap(find.text('合成轻小说'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 卷'), findsOneWidget);
    expect(find.textContaining('正式译本'), findsOneWidget);
    expect(find.textContaining('原文版'), findsOneWidget);
    await tester.tap(find.text('阅读').first);
    expect(opened?.document.id, _documentId);
    await tester.tap(find.text('版本信息').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '修订信息'), '第二次校订');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.editionFor(_documentId)?.revision, '第二次校订');
    expect(store.editionFor(const DocumentId('novel-ja'))?.revision, '初版');
    expect(find.textContaining('第二次校订'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('notes can be edited and read but changed revisions never jump', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    final current = store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor,
      kind: LightNovelNoteKind.note,
      body: '人物线索',
      tags: const ['人物'],
    );
    store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor.copyWith(fingerprint: 'epub-text-v1:old'),
      kind: LightNovelNoteKind.excerpt,
    );
    LightNovelTextNote? opened;
    await _mount(tester, store, onReadNote: (_, note) => opened = note);
    await tester.tap(find.text('文字笔记'));
    await tester.pumpAndSettle();
    final readButtons = tester
        .widgetList<TextButton>(find.widgetWithText(TextButton, '回到原文'))
        .toList();
    expect(readButtons.where((button) => button.onPressed != null).length, 1);
    expect(readButtons.where((button) => button.onPressed == null).length, 1);
    await tester.tap(find.widgetWithText(TextButton, '回到原文').last);
    expect(opened?.id, current.id);
    await tester.tap(find.byTooltip('编辑文字笔记').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-body')),
      '修改后的感想',
    );
    await tester.enterText(
      find.byKey(const ValueKey('novel-note-tags')),
      '人物，伏笔',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.noteFor(current.id)?.body, '修改后的感想');
    expect(store.noteFor(current.id)?.tags, ['人物', '伏笔']);
    expect(store.noteFor(current.id)?.anchor.quote, _anchor.quote);
    expect(store.noteFor(current.id)?.anchor.cfi, _anchor.cfi);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('removing the module keeps data and a later enable restores it', (
    tester,
  ) async {
    final store = _store();
    addTearDown(store.dispose);
    store.addNote(
      seriesId: _seriesId,
      publicationId: _publicationId,
      anchor: _anchor,
      kind: LightNovelNoteKind.excerpt,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showLightNovelModulePanel(context, store),
              child: const Text('模块'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('模块'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除模块入口，保留资料'));
    await tester.pumpAndSettle();
    expect(store.enabled, isFalse);
    expect(store.installed, isFalse);
    expect(store.notes(), hasLength(1));
    expect(store.editions(), hasLength(2));
    await tester.tap(find.text('启用轻小说模块'));
    await tester.pumpAndSettle();
    expect(store.enabled, isTrue);
    expect(store.isLightNovelSeries(_seriesId), isTrue);
    expect(store.notes(), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('module works in a narrow reader window', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _store();
    addTearDown(store.dispose);
    await _mount(tester, store);
    await tester.tap(find.text('合成轻小说'));
    await tester.pumpAndSettle();
    expect(find.text('卷册与版本'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('文字笔记'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _mount(
  WidgetTester tester,
  LightNovelStore store, {
  ValueChanged<LibraryEntry>? onRead,
  void Function(LibraryEntry, LightNovelTextNote)? onReadNote,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LightNovelLibraryPage(
          catalog: _catalog(),
          store: store,
          onRead: onRead ?? (_) {},
          onReadNote: onReadNote ?? (_, _) {},
          onImport: () {},
          onManageModule: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

MemoryLibraryCatalog _catalog() {
  final series = Series(id: _seriesId, title: '合成轻小说', author: '测试作者');
  const publication = Publication(
    id: _publicationId,
    seriesId: _seriesId,
    title: '第 1 卷',
    number: 1,
  );
  return MemoryLibraryCatalog([
    for (final language in ['zh', 'ja'])
      LibraryEntry(
        series: series,
        publication: publication,
        document: Document(
          id: DocumentId('novel-$language'),
          format: DocumentFormat.epub,
          fingerprint: 'epub-text-v1:$language',
          originalFilename: '合成轻小说 01-$language.epub',
          pageCount: 3,
        ),
      ),
  ]);
}

LightNovelStore _store() => LightNovelStore()
  ..install()
  ..classifySeries(_seriesId)
  ..saveEdition(
    const LightNovelEdition(
      seriesId: _seriesId,
      publicationId: _publicationId,
      documentId: _documentId,
      language: 'zh-Hans',
      kind: LightNovelEditionKind.officialTranslation,
      translator: '测试译者',
      revision: '初版',
    ),
  )
  ..saveEdition(
    const LightNovelEdition(
      seriesId: _seriesId,
      publicationId: _publicationId,
      documentId: DocumentId('novel-ja'),
      language: 'ja',
      kind: LightNovelEditionKind.original,
      revision: '初版',
    ),
  );
