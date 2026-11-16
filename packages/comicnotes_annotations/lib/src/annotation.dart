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

/// One source page in a double-page capture. Its region is in unrotated
/// source coordinates; the optional placement is relative to the saved image.
class AnnotationSpreadPage {
  AnnotationSpreadPage({
    required this.pageId,
    required this.pageIndex,
    required this.region,
    this.quarterTurns = 0,
    this.placement,
  }) {
    if (pageIndex < 0 || quarterTurns < 0 || quarterTurns > 3) {
      throw ArgumentError('Invalid captured page index or rotation');
    }
  }

  final PageId pageId;
  final int pageIndex;
  final NormalizedRect region;
  final int quarterTurns;
  final NormalizedRect? placement;

  factory AnnotationSpreadPage.fromJson(Map<String, Object?> json) =>
      AnnotationSpreadPage(
        pageId: asPageId(json['pageId']!),
        pageIndex: json['pageIndex'] as int,
        region: NormalizedRect.fromJson(
          Map<String, Object?>.from(json['region'] as Map),
        ),
        quarterTurns: json['quarterTurns'] as int? ?? 0,
        placement: switch (json['placement']) {
          final Map value => NormalizedRect.fromJson(
            Map<String, Object?>.from(value),
          ),
          _ => null,
        },
      );

  Map<String, Object?> toJson() => {
    'pageId': pageId.value,
    'pageIndex': pageIndex,
    'region': region.toJson(),
    'quarterTurns': quarterTurns,
    if (placement case final rect?) 'placement': rect.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AnnotationSpreadPage &&
      other.pageId == pageId &&
      other.pageIndex == pageIndex &&
      other.region == region &&
      other.quarterTurns == quarterTurns &&
      other.placement == placement;

  @override
  int get hashCode =>
      Object.hash(pageId, pageIndex, region, quarterTurns, placement);
}

/// One capture containing two consecutive source pages in visual order.
class AnnotationSpreadCapture {
  AnnotationSpreadCapture({
    required this.left,
    required this.right,
    this.aspectRatio,
  }) {
    final ratio = aspectRatio;
    if (left.pageId == right.pageId ||
        (left.pageIndex - right.pageIndex).abs() != 1 ||
        (ratio != null && (!ratio.isFinite || ratio <= 0))) {
      throw ArgumentError('Invalid two-page capture');
    }
  }

  final AnnotationSpreadPage left, right;
  final double? aspectRatio;

  AnnotationSpreadPage? pageFor(PageId id) => left.pageId == id
      ? left
      : right.pageId == id
      ? right
      : null;

  factory AnnotationSpreadCapture.fromJson(Map<String, Object?> json) =>
      AnnotationSpreadCapture(
        left: AnnotationSpreadPage.fromJson(
          Map<String, Object?>.from(json['left'] as Map),
        ),
        right: AnnotationSpreadPage.fromJson(
          Map<String, Object?>.from(json['right'] as Map),
        ),
        aspectRatio: (json['aspectRatio'] as num?)?.toDouble(),
      );

  Map<String, Object?> toJson() => {
    'left': left.toJson(),
    'right': right.toJson(),
    if (aspectRatio case final ratio?) 'aspectRatio': ratio,
  };

  @override
  bool operator ==(Object other) =>
      other is AnnotationSpreadCapture &&
      other.left == left &&
      other.right == right &&
      other.aspectRatio == aspectRatio;

  @override
  int get hashCode => Object.hash(left, right, aspectRatio);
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
    this.point,
    this.spread,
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
    if (point case final anchor?
        when kind != AnnotationKind.pageNote ||
            spread != null ||
            !anchor.isNormalized) {
      throw ArgumentError('Only single-page notes can have a normalized point');
    }
    if (spread case final capture?) {
      final anchor = capture.pageFor(this.pageId);
      if (kind == AnnotationKind.bookmark ||
          anchor == null ||
          anchor.pageIndex != pageIndex ||
          (region != null && anchor.region != region)) {
        throw ArgumentError('The annotation must anchor to one captured page');
      }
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
  final NormalizedPoint? point;
  final AnnotationSpreadCapture? spread;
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
    point: json['point'] == null
        ? null
        : NormalizedPoint.fromJson(
            Map<String, Object?>.from(json['point'] as Map),
          ),
    spread: json['spread'] == null
        ? null
        : AnnotationSpreadCapture.fromJson(
            Map<String, Object?>.from(json['spread'] as Map),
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

  bool includesPage(PageId page) =>
      pageId == page || spread?.pageFor(page) != null;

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
    if (point case final anchor?) 'point': anchor.toJson(),
    if (spread case final capture?) 'spread': capture.toJson(),
    'style': style.toJson(),
    'tags': tags,
    'coordinateSpaceVersion': coordinateSpaceVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}
