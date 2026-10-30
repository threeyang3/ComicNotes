import 'package:comicnotes_annotations/comicnotes_annotations.dart';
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
}
