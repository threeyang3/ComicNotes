import 'package:comicnotes/features/translation/vocabulary_dialog.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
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

Future<void> _open(WidgetTester tester, SqliteVocabularyStore store) async {
  tester.view.physicalSize = const Size(1100, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showVocabularyDialog(context, store: store),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}
