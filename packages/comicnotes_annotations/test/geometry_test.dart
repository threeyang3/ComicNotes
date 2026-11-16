import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:test/test.dart';

void main() {
  test('dragging outside the page clamps to normalized bounds', () {
    final rect = NormalizedRect.between(
      const NormalizedPoint(-.2, .8),
      const NormalizedPoint(.6, 1.2),
    );

    expect(rect?.toJson(), {'left': 0, 'top': .8, 'right': .6, 'bottom': 1});
  });

  test('a region annotation requires a region', () {
    expect(
      () => Annotation(
        id: 'a',
        documentId: 'doc',
        pageId: 'page-0',
        publicationId: 'p',
        pageIndex: 0,
        kind: AnnotationKind.region,
        body: 'note',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      throwsArgumentError,
    );
  });

  test('point annotations carry a normalized single-page anchor', () {
    final now = DateTime.utc(2026);
    final note = Annotation(
      id: 'point',
      documentId: 'doc',
      pageId: 'page',
      kind: AnnotationKind.pageNote,
      body: '',
      point: const NormalizedPoint(0, 1),
      createdAt: now,
      updatedAt: now,
    );
    final json = note.toJson();
    expect(Annotation.fromJson(json).point, const NormalizedPoint(0, 1));
    expect(
      () => Annotation.fromJson({...json, 'kind': 'bookmark'}),
      throwsArgumentError,
    );
    for (final x in [-.01, 1.01, double.nan, double.infinity]) {
      expect(
        () => Annotation.fromJson({
          ...json,
          'point': {'x': x, 'y': .5},
        }),
        throwsArgumentError,
      );
    }
    final ordinaryPage = Annotation.fromJson({...json}..remove('point'));
    expect(ordinaryPage.point, isNull);
    expect(ordinaryPage.toJson().containsKey('point'), isFalse);
  });

  test(
    'annotation round trips stable page identity, style and coordinate version',
    () {
      final now = DateTime.utc(2026);
      final annotation = Annotation(
        id: const AnnotationId('note'),
        documentId: const DocumentId('doc'),
        pageId: const PageId('archive-entry-1'),
        publicationId: const PublicationId('publication'),
        pageIndex: 4,
        kind: AnnotationKind.region,
        body: 'Compare this panel',
        region: NormalizedRect(.1, .2, .8, .9),
        style: const AnnotationStyle(
          color: 0xFFCC5544,
          strokeWidth: 3,
          opacity: .8,
        ),
        coordinateSpaceVersion: 2,
        createdAt: now,
        updatedAt: now,
      );
      final restored = Annotation.fromJson(annotation.toJson());
      expect(restored.documentId, const DocumentId('doc'));
      expect(restored.pageId, const PageId('archive-entry-1'));
      expect(restored.style.toJson(), annotation.style.toJson());
      expect(restored.coordinateSpaceVersion, 2);
    },
  );
}
