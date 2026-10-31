import 'annotation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

abstract interface class AnnotationStore {
  List<Annotation> forPublication(Object publicationId);
  List<Annotation> forDocument(Object documentId);
  List<Annotation> forPage(Object documentId, Object pageId);
  void save(Annotation annotation);
  void delete(Object annotationId);
}

class MemoryAnnotationStore implements AnnotationStore {
  MemoryAnnotationStore([Iterable<Annotation> seed = const []])
    : _annotations = [...seed];

  final List<Annotation> _annotations;

  @override
  List<Annotation> forPublication(Object publicationId) => List.unmodifiable(
    _annotations.where(
      (annotation) =>
          annotation.publicationId?.value ==
          asPublicationId(publicationId).value,
    ),
  );

  @override
  List<Annotation> forDocument(Object documentId) => List.unmodifiable(
    _annotations.where(
      (annotation) =>
          annotation.documentId?.value == asDocumentId(documentId).value,
    ),
  );

  @override
  List<Annotation> forPage(Object documentId, Object pageId) =>
      List.unmodifiable(
        _annotations.where(
          (annotation) =>
              annotation.documentId == asDocumentId(documentId) &&
              annotation.pageId == asPageId(pageId),
        ),
      );

  @override
  void save(Annotation annotation) {
    _annotations.removeWhere((current) => current.id == annotation.id);
    _annotations.add(annotation);
  }

  @override
  void delete(Object annotationId) {
    _annotations.removeWhere(
      (annotation) => annotation.id == asAnnotationId(annotationId),
    );
  }
}
