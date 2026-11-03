import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('whole-page editor mounts its native popup and saves', (
    tester,
  ) async {
    await CNNativeGlass.initialize();
    expect(CNNativeGlass.available, isTrue, reason: 'Requires macOS 26');
    addTearDown(() => CNNativeGlass.available = false);

    final now = DateTime.utc(2026);
    final draft = Annotation(
      id: 'native-page-note',
      documentId: 'smoke-document',
      pageId: 'smoke-page',
      kind: AnnotationKind.pageNote,
      body: '',
      createdAt: now,
      updatedAt: now,
    );
    Annotation? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteComposer(
            note: draft,
            onSave: (note) async {
              saved = note;
            },
            onCancel: () {},
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byType(AppKitView));
    await tester.pumpAndSettle();
    expect(tester.allRenderObjects.whereType<RenderAppKitView>(), hasLength(1));

    await tester.enterText(find.byKey(const ValueKey('note-body')), '整页笔记验证');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved?.kind, AnnotationKind.pageNote);
    expect(saved?.pageId, draft.pageId);
    expect(saved?.body, '整页笔记验证');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
