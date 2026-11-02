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
