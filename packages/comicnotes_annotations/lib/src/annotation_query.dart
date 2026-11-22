import 'package:comicnotes_core/comicnotes_core.dart';

import 'annotation.dart';

enum AnnotationTagMatch { all, any }

enum AnnotationSort { updatedAt, createdAt, readingOrder }

enum AnnotationDeletion { active, deleted, all }

/// The library identities to omit from public annotation queries.
class AnnotationVisibility {
  const AnnotationVisibility({
    this.hiddenSeries = const {},
    this.hiddenPublications = const {},
    this.hiddenDocuments = const {},
    this.hideAll = false,
  });

  final Set<SeriesId> hiddenSeries;
  final Set<PublicationId> hiddenPublications;
  final Set<DocumentId> hiddenDocuments;
  final bool hideAll;

  bool includes(Annotation note) =>
      !hideAll &&
      !hiddenDocuments.contains(note.documentId) &&
      !hiddenPublications.contains(note.publicationId) &&
      !hiddenSeries.contains(note.source?.seriesId);
}

/// A store-level workspace query. An empty document/annotation selection matches
/// nothing; null means unrestricted. Source title matches are resolved by the
/// catalog and OR-ed with body/tag text matches before pagination.
class AnnotationQuery {
  AnnotationQuery({
    Iterable<DocumentId>? documentIds,
    Iterable<AnnotationId>? annotationIds,
    this.pageId,
    this.deletion = AnnotationDeletion.active,
    this.reviewStatus,
    this.visibility = const AnnotationVisibility(),
    Iterable<AnnotationKind> kinds = const [],
    Iterable<String> tags = const [],
    this.tagMatch = AnnotationTagMatch.all,
    String text = '',
    Iterable<DocumentId> sourceMatchDocumentIds = const [],
    Iterable<DocumentId> documentOrder = const [],
    this.sort = AnnotationSort.updatedAt,
    this.offset = 0,
    this.limit = 60,
  }) : documentIds = documentIds?.toSet(),
       annotationIds = annotationIds?.toSet(),
       kinds = kinds.toSet(),
       tags = tags
           .map((tag) => tag.trim())
           .where((tag) => tag.isNotEmpty)
           .toSet(),
       text = text.trim().toLowerCase(),
       sourceMatchDocumentIds = sourceMatchDocumentIds.toSet(),
       documentOrder = documentOrder.toSet().toList() {
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    if (limit < 1) throw ArgumentError.value(limit, 'limit');
  }

  final Set<DocumentId>? documentIds;
  final Set<AnnotationId>? annotationIds;
  final PageId? pageId;
  final AnnotationDeletion deletion;
  final AnnotationReviewStatus? reviewStatus;
  final AnnotationVisibility visibility;
  final Set<AnnotationKind> kinds;
  final Set<String> tags;
  final AnnotationTagMatch tagMatch;
  final String text;
  final Set<DocumentId> sourceMatchDocumentIds;
  final List<DocumentId> documentOrder;
  final AnnotationSort sort;
  final int offset, limit;

  bool matches(Annotation note) {
    if (!visibility.includes(note)) return false;
    if (deletion == AnnotationDeletion.active && note.deletedAt != null) {
      return false;
    }
    if (deletion == AnnotationDeletion.deleted && note.deletedAt == null) {
      return false;
    }
    if (reviewStatus != null && reviewStatus != note.reviewStatus) return false;
    if (documentIds != null && !documentIds!.contains(note.documentId)) {
      return false;
    }
    if (annotationIds != null && !annotationIds!.contains(note.id)) {
      return false;
    }
    if (pageId case final page? when !note.includesPage(page)) return false;
    if (kinds.isNotEmpty && !kinds.contains(note.kind)) return false;
    if (tags.isNotEmpty &&
        !(tagMatch == AnnotationTagMatch.all
            ? tags.every(note.tags.contains)
            : tags.any(note.tags.contains))) {
      return false;
    }
    return text.isEmpty ||
        sourceMatchDocumentIds.contains(note.documentId) ||
        (note.source?.seriesTitle.toLowerCase().contains(text) ?? false) ||
        (note.source?.publicationTitle.toLowerCase().contains(text) ?? false) ||
        note.title.toLowerCase().contains(text) ||
        note.body.toLowerCase().contains(text) ||
        note.tags.any((tag) => tag.toLowerCase().contains(text));
  }

  int compare(Annotation a, Annotation b) {
    int comparison;
    switch (sort) {
      case AnnotationSort.updatedAt:
        comparison = b.updatedAt.compareTo(a.updatedAt);
      case AnnotationSort.createdAt:
        comparison = b.createdAt.compareTo(a.createdAt);
      case AnnotationSort.readingOrder:
        final order = {
          for (var index = 0; index < documentOrder.length; index++)
            documentOrder[index]: index,
        };
        comparison = (order[a.documentId] ?? order.length).compareTo(
          order[b.documentId] ?? order.length,
        );
        if (comparison == 0) {
          comparison = a.documentId.value.compareTo(b.documentId.value);
        }
        if (comparison == 0) {
          comparison = (a.pageIndex ?? 1 << 53).compareTo(
            b.pageIndex ?? 1 << 53,
          );
        }
        if (comparison == 0) {
          comparison = (a.region?.top ?? 0).compareTo(b.region?.top ?? 0);
        }
        if (comparison == 0) {
          comparison = (a.region?.left ?? 0).compareTo(b.region?.left ?? 0);
        }
        if (comparison == 0) comparison = a.createdAt.compareTo(b.createdAt);
    }
    return comparison == 0 ? a.id.value.compareTo(b.id.value) : comparison;
  }
}
