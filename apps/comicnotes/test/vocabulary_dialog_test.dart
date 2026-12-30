import 'package:comicnotes/features/translation/vocabulary_dialog.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('Japanese clipboard failure keeps the saved word', (
    tester,
  ) async {
    final previous = AppLocale.current;
    AppLocale.current = AppLanguage.ja;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'clipboard');
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      AppLocale.current = previous;
    });
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteVocabularyStore(database)..add(term: 'ペン');
    await _open(tester, store);
    await tester.tap(find.byTooltip(tr('复制词句')));
    await tester.pump();
    expect(find.text('コピーできませんでした。再試行してください。'), findsOneWidget);
    expect(store.list(query: 'ﾍﾟﾝ').single.term, 'ペン');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'editing long imported explanations and examples preserves all saved text',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final store = SqliteVocabularyStore(database);
      final saved = store.add(
        term: '長い講解',
        explanation: '説' * 17000,
        example: '例' * 9000,
      );
      await _open(tester, store);
      await tester.tap(find.byKey(ValueKey('vocabulary-${saved.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上下文与完整讲解'));
      await tester.pumpAndSettle();
      final explanation = find.byKey(const ValueKey('vocabulary-explanation'));
      final example = find.byKey(const ValueKey('vocabulary-example'));
      await tester.ensureVisible(explanation);
      await tester.enterText(explanation, '${saved.explanation}補');
      expect(
        tester.widget<TextField>(explanation).controller!.text.length,
        17001,
      );
      await tester.ensureVisible(example);
      await tester.enterText(example, '${saved.example}追');
      expect(tester.widget<TextField>(example).controller!.text.length, 9001);
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      final edited = store.get(saved.id)!;
      expect(edited.explanation.length, 17001);
      expect(edited.explanation.endsWith('補'), isTrue);
      expect(edited.example.length, 9001);
      expect(edited.example.endsWith('追'), isTrue);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'remote updates refresh list while stale save and delete retain the draft',
    (tester) async {
      final database = sqlite3.openInMemory(),
          otherDatabase = sqlite3.openInMemory();
      final data = SqlitePersonalDataStore(database),
          otherData = SqlitePersonalDataStore(otherDatabase);
      addTearDown(() async {
        await data.dispose();
        await otherData.dispose();
        database.dispose();
        otherDatabase.dispose();
      });
      final store = SqliteVocabularyStore(database, personalData: data);
      final other = SqliteVocabularyStore(
        otherDatabase,
        personalData: otherData,
      );
      final saved = store.add(term: '気が利く', notes: '原笔记');
      otherData.merge(data.allVersions());
      await _open(tester, store);
      other.add(term: '新しい收藏');
      data.merge(otherData.allVersions());
      await tester.pumpAndSettle();
      expect(find.text('新しい收藏'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('vocabulary-${saved.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('vocabulary-notes')),
        '仍在编辑的草稿',
      );
      other.update(other.get(saved.id)!.copyWith(notes: '远端已保存的新笔记'));
      data.merge(otherData.allVersions());
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前草稿仍保留'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('vocabulary-notes')))
            .controller!
            .text,
        '仍在编辑的草稿',
      );
      expect(store.get(saved.id)?.notes, '远端已保存的新笔记');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除词条'));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前草稿仍保留'), findsOneWidget);
      expect(store.get(saved.id)?.notes, '远端已保存的新笔记');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'independent duplicate passages and concurrent edits are identified',
    (tester) async {
      final database = sqlite3.openInMemory(),
          otherDatabase = sqlite3.openInMemory();
      final data = SqlitePersonalDataStore(database),
          otherData = SqlitePersonalDataStore(otherDatabase);
      addTearDown(() async {
        await data.dispose();
        await otherData.dispose();
        database.dispose();
        otherDatabase.dispose();
      });
      final store = SqliteVocabularyStore(database, personalData: data);
      final other = SqliteVocabularyStore(
        otherDatabase,
        personalData: otherData,
      );
      final saved = store.add(term: '帰る', context: '同一个来源', notes: '甲');
      other.add(term: '帰る', context: '同一个来源', notes: '乙');
      data.merge(otherData.allVersions());
      otherData.merge(data.allVersions());
      store.update(store.get(saved.id)!.copyWith(notes: '甲的新笔记'));
      other.update(other.get(saved.id)!.copyWith(notes: '乙的新笔记'));
      data.merge(otherData.allVersions());
      await _open(tester, store);
      expect(find.text('同一来源另有 1 条独立收藏，已分别保留。'), findsNWidgets(2));
      expect(find.text('有并发修改，请在同步设置核对版本。'), findsOneWidget);
      expect(store.list(), hasLength(2));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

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
