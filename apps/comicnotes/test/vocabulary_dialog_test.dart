import 'package:comicnotes/features/translation/vocabulary_dialog.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'EPUB vocabulary keeps the original quote and returns its saved anchor',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final store = SqliteVocabularyStore(database);
      const source = VocabularyTextSource(
        fingerprint: 'epub-text-v1:original',
        href: 'OPS/chapter.xhtml',
        cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
        quote: '彼女は気が利く人だ。',
        chapterTitle: '第一章',
        bookTitle: '合成轻小说 第一卷',
      );
      final saved = store.add(
        term: '気が利く',
        documentId: 'epub',
        textSource: source,
        translation: '细心',
      );
      VocabularyEntry? opened;
      await _open(tester, store, onOpenSource: (entry) async => opened = entry);
      expect(find.text('EPUB · 合成轻小说 第一卷 · 第一章'), findsOneWidget);
      await tester.tap(find.text('気が利く'));
      await tester.pumpAndSettle();
      expect(find.text(source.quote), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('vocabulary-term')),
        '気が利く（表达）',
      );
      await tester.enterText(
        find.byKey(const ValueKey('vocabulary-notes')),
        '我的语境解释',
      );
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('vocabulary-source-${saved.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(VocabularyDialog), findsNothing);
      expect(opened!.term, '気が利く（表达）');
      expect(opened!.notes, '我的语境解释');
      expect(opened!.textSource!.toJson(), source.toJson());
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('EPUB source controls fit a narrow vocabulary list', (
    tester,
  ) async {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteVocabularyStore(database);
    store.add(
      term: '気が利く',
      documentId: 'epub',
      textSource: const VocabularyTextSource(
        fingerprint: 'epub-text-v1:original',
        href: 'OPS/chapter.xhtml',
        quote: '気が利く',
        bookTitle: '用于窄屏测试的合成轻小说标题',
        chapterTitle: '第一章',
      ),
    );
    await _open(tester, store, onOpenSource: (_) async {});
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到 EPUB 原文'), findsOneWidget);
    expect(find.byTooltip('复制词句'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('searches, edits and explicitly deletes a saved phrase', (
    tester,
  ) async {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteVocabularyStore(database);
    final phrase = store.add(
      term: '気が利く',
      reading: 'きがきく',
      translation: '细心',
      context: '彼女は気が利く人だ。',
      pageIndex: 3,
      notes: '旧笔记',
    );
    store.add(term: 'ありがとう', translation: '谢谢');
    await _open(tester, store);
    expect(find.text('気が利く'), findsOneWidget);
    expect(find.text('ありがとう'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('vocabulary-search')),
      'きが',
    );
    await tester.pumpAndSettle();
    expect(find.text('気が利く'), findsOneWidget);
    expect(find.text('ありがとう'), findsNothing);
    await tester.tap(find.text('気が利く'));
    await tester.pumpAndSettle();
    expect(find.text('收藏自第 4 页'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('vocabulary-translation')),
      '体贴周到',
    );
    await tester.enterText(
      find.byKey(const ValueKey('vocabulary-notes')),
      '我自己的解释',
    );
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();
    expect(store.get(phrase.id)!.translation, '体贴周到');
    expect(store.get(phrase.id)!.notes, '我自己的解释');
    await tester.tap(find.text('気が利く'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(store.get(phrase.id), isNotNull);
    await tester.tap(find.text('删除词条'));
    await tester.pumpAndSettle();
    expect(store.get(phrase.id), isNull);
    expect(store.list().single.term, 'ありがとう');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('older entries beyond the first page remain searchable', (
    tester,
  ) async {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteVocabularyStore(database);
    store.add(term: '古い收藏', notes: '独特的记忆线索');
    for (var i = 0; i < 55; i++) {
      store.add(term: '词条 $i', translation: '释义 $i');
    }
    await _open(tester, store);
    await tester.enterText(
      find.byKey(const ValueKey('vocabulary-search')),
      '独特的记忆线索',
    );
    await tester.pumpAndSettle();
    expect(find.text('古い收藏'), findsOneWidget);
    await tester.tap(find.text('古い收藏'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('vocabulary-notes')))
          .controller!
          .text,
      '独特的记忆线索',
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });
}

Future<void> _open(
  WidgetTester tester,
  SqliteVocabularyStore store, {
  Future<void> Function(VocabularyEntry)? onOpenSource,
}) async {
  tester.view.physicalSize = const Size(1100, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showVocabularyDialog(
              context,
              store: store,
              onOpenSource: onOpenSource,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}
