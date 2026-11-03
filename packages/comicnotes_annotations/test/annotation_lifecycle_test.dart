import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:test/test.dart';

void main() {
  test('old JSON defaults to an active untitled inbox note', () {
    final note = Annotation.fromJson({
      'id': 'legacy',
      'documentId': 'document',
      'pageId': 'page',
      'kind': 'pageNote',
      'body': 'Existing content',
      'createdAt': '2026-01-01T00:00:00Z',
      'updatedAt': '2026-01-01T00:00:00Z',
    });
    expect(note.title, isEmpty);
    expect(note.reviewStatus, AnnotationReviewStatus.inbox);
    expect(note.deletedAt, isNull);
    expect(AnnotationQuery().matches(note), isTrue);
  });

  test('manual organization survives empty content and JSON round trip', () {
    final note = Annotation(
      id: 'visual',
      documentId: 'document',
      pageId: 'page',
      kind: AnnotationKind.pageNote,
      title: 'A complete visual collection',
      body: '',
      reviewStatus: AnnotationReviewStatus.organized,
      deletedAt: DateTime.utc(2026, 11, 3),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    expect(Annotation.fromJson(note.toJson()).toJson(), note.toJson());
    expect(AnnotationQuery().matches(note), isFalse);
    expect(
      AnnotationQuery(
        deletion: AnnotationDeletion.deleted,
        reviewStatus: AnnotationReviewStatus.organized,
        text: 'COMPLETE',
      ).matches(note),
      isTrue,
    );
  });
}
