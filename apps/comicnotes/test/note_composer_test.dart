import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Annotation draft() => Annotation(
  id: 'draft',
  documentId: 'doc',
  pageId: 'original-page',
  pageIndex: 3,
  kind: AnnotationKind.region,
  body: '',
  region: NormalizedRect(.1, .2, .6, .8),
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  testWidgets('kana tag suggestion replaces only the typed fragment', (
    tester,
  ) async {
    Annotation? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteComposer(
            note: draft(),
            recentTags: const ['ボールﾍﾟﾝ', '鉛筆'],
            onSave: (note) async => saved = note,
            onCancel: () {},
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('note-tags')), '保留，ぺん');
    await tester.pumpAndSettle();
    expect(find.text('鉛筆'), findsNothing);
    await tester.tap(find.text('ボールﾍﾟﾝ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved!.tags, unorderedEquals(['保留', 'ボールﾍﾟﾝ']));
  });

  testWidgets(
    'empty capture saves with no implicit tags and keeps its anchor',
    (tester) async {
      Annotation? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteComposer(
              note: draft(),
              recentTags: const ['表情', '构图'],
              onSave: (note) async {
                saved = note;
              },
              onCancel: () {},
              onSaved: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved!.body, isEmpty);
      expect(saved!.tags, isEmpty);
      expect(saved!.title, isEmpty);
      expect(saved!.reviewStatus, AnnotationReviewStatus.inbox);
      expect(saved!.pageId.value, 'original-page');
      expect(noteTitle(saved!), '画面收藏');
    },
  );

  testWidgets('failed save retains text tags and source, retry saves once', (
    tester,
  ) async {
    var attempts = 0;
    Annotation? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteComposer(
            note: draft(),
            onSave: (note) async {
              attempts++;
              if (attempts == 1) throw StateError('disk full');
              saved = note;
            },
            onCancel: () {},
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('note-body')), '保留这段感想');
    await tester.enterText(find.byKey(const ValueKey('note-tags')), '表情，心动');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('输入和出处已保留'), findsOneWidget);
    expect(find.text('保留这段感想'), findsOneWidget);
    expect(find.text('表情，心动'), findsOneWidget);
    expect(saved, isNull);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(saved!.tags, ['心动', '表情']);
    expect(saved!.region!.toJson(), draft().region!.toJson());
  });

  testWidgets(
    'title and explicit review state are saved independently of body',
    (tester) async {
      Annotation? saved;
      final key = GlobalKey<NoteComposerState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteComposer(
              key: key,
              note: draft(),
              onSave: (note) async => saved = note,
              onCancel: () {},
              onSaved: (_) {},
            ),
          ),
        ),
      );
      expect(key.currentState!.isDirty, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('note-title')),
        '雨夜中的告别',
      );
      final reviewStatus = find.byTooltip('待整理（点击标为已整理）');
      await tester.ensureVisible(reviewStatus);
      await tester.tap(reviewStatus);
      await tester.pumpAndSettle();
      expect(key.currentState!.isDirty, isTrue);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved!.title, '雨夜中的告别');
      expect(saved!.body, isEmpty);
      expect(saved!.reviewStatus, AnnotationReviewStatus.organized);
      expect(saved!.pageId, draft().pageId);
      expect(saved!.region!.toJson(), draft().region!.toJson());
      expect(noteTitle(saved!), '雨夜中的告别');
    },
  );

  testWidgets('save actions return after reverting text and review edits', (
    tester,
  ) async {
    final key = GlobalKey<NoteComposerState>();
    Annotation? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteComposer(
            key: key,
            note: draft(),
            collapseActionsWhenClean: true,
            onSave: (note) async => saved = note,
            onCancel: () {},
            onSaved: (_) {},
          ),
        ),
      ),
    );
    final title = find.byKey(const ValueKey('note-title'));
    final save = find.text('保存');
    expect(save, findsNothing);
    await tester.enterText(title, '草稿');
    await tester.pumpAndSettle();
    expect(save, findsOneWidget);

    final inbox = find.byTooltip('待整理（点击标为已整理）');
    await tester.ensureVisible(inbox);
    await tester.tap(inbox);
    await tester.pumpAndSettle();
    await tester.enterText(title, '');
    await tester.pumpAndSettle();
    expect(save, findsOneWidget);
    final organized = find.byTooltip('已整理（点击切回待整理）');
    await tester.ensureVisible(organized);
    await tester.tap(organized);
    await tester.pumpAndSettle();
    expect(save, findsNothing);

    await tester.enterText(title, '新的草稿');
    await tester.pumpAndSettle();
    expect(save, findsOneWidget);
    key.currentState!.discardChanges();
    await tester.pumpAndSettle();
    expect(save, findsNothing);

    await tester.enterText(title, '重新编辑');
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved!.title, '重新编辑');
    expect(saved!.reviewStatus, AnnotationReviewStatus.inbox);
  });

  test('empty title falls back to body, then kind', () {
    expect(noteTitle(draft()), '画面收藏');
    expect(
      noteTitle(Annotation.fromJson({...draft().toJson(), 'body': '自动名称'})),
      '自动名称',
    );
  });

  testWidgets('cancel of untouched capture never saves', (tester) async {
    var saves = 0, cancels = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteComposer(
            note: draft(),
            onSave: (_) async {
              saves++;
            },
            onCancel: () {
              cancels++;
            },
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(cancels, 1);
  });
}
