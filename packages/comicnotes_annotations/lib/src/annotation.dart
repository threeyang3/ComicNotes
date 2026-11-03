import 'package:comicnotes_core/comicnotes_core.dart';

import 'geometry.dart';

enum AnnotationKind { region, pageNote, bookmark }

/// Organization is an explicit user choice, independent of body or title.
enum AnnotationReviewStatus { inbox, organized }

/// Saved provenance retained even when the source leaves the library.
/// The optional series ID groups offline notes without re-associating them.
/// This snapshot contains no locator, credentials, or external Work identity.
class AnnotationSourceSnapshot {
  const AnnotationSourceSnapshot({
    required this.seriesTitle,
    required this.publicationTitle,
    this.seriesId,
    this.fingerprint,
    this.format,
  });

  final String seriesTitle;
  final String publicationTitle;
  final SeriesId? seriesId;
  final String? fingerprint;
  final String? format;

  factory AnnotationSourceSnapshot.fromJson(Map<String, Object?> json) =>
      AnnotationSourceSnapshot(
        seriesTitle: json['seriesTitle'] as String,
        publicationTitle: json['publicationTitle'] as String,
        seriesId: switch (json['seriesId']) {
          final String id when id.isNotEmpty => SeriesId(id),
          _ => null,
        },
        fingerprint: json['fingerprint'] as String?,
        format: json['format'] as String?,
      );

  Map<String, Object?> toJson() => {
    'seriesTitle': seriesTitle,
    'publicationTitle': publicationTitle,
    if (seriesId case final id?) 'seriesId': id.value,
    'fingerprint': fingerprint,
    'format': format,
  };
}

class AnnotationStyle {
  const AnnotationStyle({
    this.color = 0xFF63B69D,
    this.strokeWidth = 2,
    this.opacity = 1,
  });
  final int color;
  final double strokeWidth;
  final double opacity;

  Map<String, Object> toJson() => {
    'color': color,
    'strokeWidth': strokeWidth,
    'opacity': opacity,
  };
  factory AnnotationStyle.fromJson(Map<String, Object?> json) =>
      AnnotationStyle(
        color: (json['color'] as num?)?.toInt() ?? 0xFF63B69D,
        strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1,
      );
}

class Annotation {
  Annotation({
    required Object id,
    required Object documentId,
    required Object pageId,
    Object? publicationId,
    this.pageIndex,
    required this.kind,
    required this.body,
    this.title = '',
    this.reviewStatus = AnnotationReviewStatus.inbox,
    this.deletedAt,
    this.source,
    required this.createdAt,
    required this.updatedAt,
    this.region,
    this.style = const AnnotationStyle(),
    Iterable<String> tags = const [],
    this.coordinateSpaceVersion = 1,
  }) : id = asAnnotationId(id),
       documentId = asDocumentId(documentId),
       pageId = asPageId(pageId),
       publicationId = publicationId == null
           ? null
           : asPublicationId(publicationId),
       tags = _normalizeTags(tags) {
    if ((kind == AnnotationKind.region) != (region != null)) {
      throw ArgumentError('Only region annotations can contain a rectangle');
    }
    if (coordinateSpaceVersion < 1) {
      throw ArgumentError.value(
        coordinateSpaceVersion,
        'coordinateSpaceVersion',
      );
    }
  }

  final AnnotationId id;
  final DocumentId documentId;
  final PageId pageId;
  final PublicationId? publicationId;
  final int? pageIndex;
  final AnnotationKind kind;
  final String body;
  final String title;
  final AnnotationReviewStatus reviewStatus;
  final DateTime? deletedAt;
  final AnnotationSourceSnapshot? source;
  final DateTime createdAt;
  final DateTime updatedAt;
  final NormalizedRect? region;
  final AnnotationStyle style;
  final List<String> tags;
  final int coordinateSpaceVersion;

  factory Annotation.fromJson(Map<String, Object?> json) => Annotation(
    id: json['id']!,
    documentId: json['documentId']!,
    pageId: json['pageId']!,
    publicationId: json['publicationId'],
    pageIndex: (json['pageIndex'] as num?)?.toInt(),
    kind: AnnotationKind.values.byName(json['kind'] as String),
    body: json['body'] as String,
    title: json['title'] as String? ?? '',
    reviewStatus: json['reviewStatus'] == null
        ? AnnotationReviewStatus.inbox
        : AnnotationReviewStatus.values.byName(json['reviewStatus'] as String),
    deletedAt: json['deletedAt'] == null
        ? null
        : DateTime.parse(json['deletedAt'] as String),
    source: json['source'] == null
        ? null
        : AnnotationSourceSnapshot.fromJson(
            Map<String, Object?>.from(json['source'] as Map),
          ),
    region: json['region'] == null
        ? null
        : NormalizedRect.fromJson(
            Map<String, Object?>.from(json['region'] as Map),
          ),
    style: json['style'] == null
        ? const AnnotationStyle()
        : AnnotationStyle.fromJson(
            Map<String, Object?>.from(json['style'] as Map),
          ),
    tags: (json['tags'] as List<Object?>?)?.cast<String>() ?? const [],
    coordinateSpaceVersion:
        (json['coordinateSpaceVersion'] as num?)?.toInt() ?? 1,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
  );

  static List<String> _normalizeTags(Iterable<String> values) {
    final normalized =
        values
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (normalized.length > 32 ||
        normalized.any((value) => value.runes.length > 64)) {
      throw ArgumentError(
        'Annotations support up to 32 tags, each at most 64 characters',
      );
    }
    return List.unmodifiable(normalized);
  }

  Map<String, Object?> toJson() => {
    'id': id.value,
    'documentId': documentId.value,
    'pageId': pageId.value,
    'publicationId': publicationId?.value,
    'pageIndex': pageIndex,
    'kind': kind.name,
    'body': body,
    'title': title,
    'reviewStatus': reviewStatus.name,
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'source': source?.toJson(),
    'region': region?.toJson(),
    'style': style.toJson(),
    'tags': tags,
    'coordinateSpaceVersion': coordinateSpaceVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}
