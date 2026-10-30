import 'annotation.dart';

abstract interface class AnnotationStore {
  List<Annotation> forPublication(String publicationId);
  void save(Annotation annotation);
  void delete(String annotationId);
}

class MemoryAnnotationStore implements AnnotationStore {
  MemoryAnnotationStore([Iterable<Annotation> seed = const []])
    : _annotations = [...seed];

  final List<Annotation> _annotations;

  @override
  List<Annotation> forPublication(String publicationId) => List.unmodifiable(
    _annotations.where(
      (annotation) => annotation.publicationId == publicationId,
    ),
  );

  @override
  void save(Annotation annotation) {
    _annotations.removeWhere((current) => current.id == annotation.id);
    _annotations.add(annotation);
  }

  @override
  void delete(String annotationId) {
    _annotations.removeWhere((annotation) => annotation.id == annotationId);
  }
}
