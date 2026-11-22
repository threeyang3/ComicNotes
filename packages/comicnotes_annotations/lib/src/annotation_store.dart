import 'annotation.dart';
import 'annotation_query.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

abstract interface class AnnotationStore {
  List<Annotation> forPublication(Object publicationId);
  List<Annotation> forDocument(Object documentId);
  List<Annotation> forPage(Object documentId, Object pageId);

  /// A lightweight source directory, including trash. Exactly one note per
  /// document, preferring a saved series identity, then a source snapshot,
  /// latest edit and ID.
  List<Annotation> sourceRepresentatives({
    Iterable<AnnotationKind> kinds = const [],
  });
  List<Annotation> query(AnnotationQuery query);

  /// Returns only the IDs, with the same filtering, order and pagination.
  List<AnnotationId> queryIds(AnnotationQuery query);
  int count(AnnotationQuery query);
  List<String> recentTags({
    int limit = 24,
    Iterable<AnnotationKind> kinds = const [],
    AnnotationVisibility visibility = const AnnotationVisibility(),
  });
  void save(Annotation annotation);
  void saveAll(Iterable<Annotation> annotations);
  void delete(Object annotationId);

  /// Permanently remove the whole selection atomically. UI deletion goes
  /// through NoteService so the recoverable annotation remains in the store.
  void deleteAll(Iterable<Object> annotationIds);
}

class MemoryAnnotationStore implements AnnotationStore {
  MemoryAnnotationStore([Iterable<Annotation> seed = const []])
    : _annotations = [...seed];

  final List<Annotation> _annotations;

  @override
  List<Annotation> sourceRepresentatives({
    Iterable<AnnotationKind> kinds = const [],
  }) {
    final includedKinds = kinds.toSet();
    final representatives = <DocumentId, Annotation>{};
    for (final note in _annotations) {
      if (includedKinds.isNotEmpty && !includedKinds.contains(note.kind)) {
        continue;
      }
      final current = representatives[note.documentId];
      final rank = _sourceRank(note);
      final currentRank = current == null ? -1 : _sourceRank(current);
      if (current == null ||
          rank > currentRank ||
          (rank == currentRank &&
              (note.updatedAt.isAfter(current.updatedAt) ||
                  (note.updatedAt.isAtSameMomentAs(current.updatedAt) &&
                      note.id.value.compareTo(current.id.value) < 0)))) {
        representatives[note.documentId] = note;
      }
    }
    final notes = representatives.values.toList()
      ..sort((a, b) => a.documentId.value.compareTo(b.documentId.value));
    return List.unmodifiable(notes);
  }

  static int _sourceRank(Annotation note) => switch (note.source) {
    null => 0,
    AnnotationSourceSnapshot(seriesId: null) => 1,
    _ => 2,
  };

  @override
  List<Annotation> query(AnnotationQuery query) =>
      List.unmodifiable(_page(query));

  @override
  List<AnnotationId> queryIds(AnnotationQuery query) =>
      List.unmodifiable(_page(query).map((note) => note.id));

  Iterable<Annotation> _page(AnnotationQuery query) {
    final matches = _annotations.where(query.matches).toList()
      ..sort(query.compare);
    return matches.skip(query.offset).take(query.limit);
  }

  @override
  int count(AnnotationQuery query) => _annotations.where(query.matches).length;

  @override
  List<String> recentTags({
    int limit = 24,
    Iterable<AnnotationKind> kinds = const [],
    AnnotationVisibility visibility = const AnnotationVisibility(),
  }) {
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    final filter = AnnotationQuery(kinds: kinds, visibility: visibility);
    final recent = <String, DateTime>{};
    for (final note in _annotations) {
      if (!filter.matches(note)) continue;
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
          annotation.deletedAt == null &&
          annotation.publicationId?.value ==
              asPublicationId(publicationId).value,
    ),
  );

  @override
  List<Annotation> forDocument(Object documentId) => List.unmodifiable(
    _annotations.where(
      (annotation) =>
          annotation.deletedAt == null &&
          annotation.documentId.value == asDocumentId(documentId).value,
    ),
  );

  @override
  List<Annotation> forPage(Object documentId, Object pageId) =>
      List.unmodifiable(
        _annotations.where(
          (annotation) =>
              annotation.deletedAt == null &&
              annotation.documentId == asDocumentId(documentId) &&
              annotation.includesPage(asPageId(pageId)),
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
    deleteAll([annotationId]);
  }

  @override
  void deleteAll(Iterable<Object> annotationIds) {
    final ids = annotationIds.map(asAnnotationId).toSet();
    _annotations.removeWhere((annotation) => ids.contains(annotation.id));
  }
}
