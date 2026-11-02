import 'annotation.dart';
import 'annotation_query.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

abstract interface class AnnotationStore {
  List<Annotation> forPublication(Object publicationId);
  List<Annotation> forDocument(Object documentId);
  List<Annotation> forPage(Object documentId, Object pageId);
  List<Annotation> query(AnnotationQuery query);
  int count(AnnotationQuery query);
  List<String> recentTags({int limit = 24});
  void save(Annotation annotation);
  void saveAll(Iterable<Annotation> annotations);
  void delete(Object annotationId);
}

class MemoryAnnotationStore implements AnnotationStore {
  MemoryAnnotationStore([Iterable<Annotation> seed = const []])
    : _annotations = [...seed];

  final List<Annotation> _annotations;

  @override
  List<Annotation> query(AnnotationQuery query) {
    final matches = _annotations.where(query.matches).toList()
      ..sort(query.compare);
    return List.unmodifiable(matches.skip(query.offset).take(query.limit));
  }

  @override
  int count(AnnotationQuery query) => _annotations.where(query.matches).length;

  @override
  List<String> recentTags({int limit = 24}) {
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    final recent = <String, DateTime>{};
    for (final note in _annotations) {
      for (final tag in note.tags) {
        if (recent[tag] == null || recent[tag]!.isBefore(note.updatedAt)) {
          recent[tag] = note.updatedAt;
        }
      }
    }
    final tags = recent.keys.toList()
      ..sort((a, b) {
        final order = recent[b]!.compareTo(recent[a]!);
        return order == 0 ? a.compareTo(b) : order;
      });
    return List.unmodifiable(tags.take(limit));
  }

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
          annotation.documentId.value == asDocumentId(documentId).value,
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
  void saveAll(Iterable<Annotation> annotations) {
    // Materialize before mutating: lazy iterable validation can fail partway.
    final notes = annotations.toList();
    final ids = notes.map((note) => note.id).toSet();
    _annotations.removeWhere((note) => ids.contains(note.id));
    _annotations.addAll({for (final note in notes) note.id: note}.values);
  }

  @override
  void delete(Object annotationId) {
    _annotations.removeWhere(
      (annotation) => annotation.id == asAnnotationId(annotationId),
    );
  }
}
