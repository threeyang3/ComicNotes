import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum ReviewTargetKind { publication, series }

/// A volume's editions share a PublicationId; whole-series opinions are
/// independent and are never calculated from the volume scores.
class ReviewTarget {
  ReviewTarget({required this.kind, required this.id}) {
    _identity(id, tr('评价对象'));
  }

  factory ReviewTarget.publication(PublicationId id) =>
      ReviewTarget(kind: ReviewTargetKind.publication, id: id.value);
  factory ReviewTarget.series(SeriesId id) =>
      ReviewTarget(kind: ReviewTargetKind.series, id: id.value);

  final ReviewTargetKind kind;
  final String id;

  Map<String, Object> toJson() => {'type': kind.name, 'id': id};

  factory ReviewTarget.fromJson(Map<String, Object?> json) {
    final kind = ReviewTargetKind.values
        .where((value) => value.name == json['type'])
        .firstOrNull;
    if (kind == null || json['id'] is! String) {
      throw FormatException(tr('评价对象无效。'));
    }
    return ReviewTarget(kind: kind, id: json['id']! as String);
  }

  @override
  bool operator ==(Object other) =>
      other is ReviewTarget && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
}

enum ReviewSourceProvider {
  mediacore('MediaCore'),
  bangumi('Bangumi');

  const ReviewSourceProvider(this.label);
  final String label;
}

/// accountScope is an exact account ID (Bangumi) or stable vault/instance ID
/// (MediaCore). Display names and titles must not be used for matching.
class ReviewSourceIdentity {
  ReviewSourceIdentity({
    required this.provider,
    required this.accountScope,
    required this.entityType,
    required this.entityId,
  }) {
    _identity(accountScope, tr('来源账号'));
    _identity(entityId, tr('来源对象'));
    if (provider == ReviewSourceProvider.bangumi
        ? entityType != 'subject' || !RegExp(r'^[1-9]\d*$').hasMatch(entityId)
        : !const {'work', 'series'}.contains(entityType)) {
      throw FormatException(tr('评价来源的对象类型无效。'));
    }
  }

  final ReviewSourceProvider provider;
  final String accountScope, entityType, entityId;

  Map<String, Object> toJson() => {
    'provider': provider.name,
    'accountScope': accountScope,
    'entityType': entityType,
    'entityId': entityId,
  };

  factory ReviewSourceIdentity.fromJson(Map<String, Object?> json) {
    final provider = ReviewSourceProvider.values
        .where((value) => value.name == json['provider'])
        .firstOrNull;
    if (provider == null ||
        json['accountScope'] is! String ||
        json['entityType'] is! String ||
        json['entityId'] is! String) {
      throw FormatException(tr('评价来源身份无效。'));
    }
    return ReviewSourceIdentity(
      provider: provider,
      accountScope: json['accountScope']! as String,
      entityType: json['entityType']! as String,
      entityId: json['entityId']! as String,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReviewSourceIdentity &&
      other.provider == provider &&
      other.accountScope == accountScope &&
      other.entityType == entityType &&
      other.entityId == entityId;
  @override
  int get hashCode => Object.hash(provider, accountScope, entityType, entityId);
}

class PersonalReview {
  PersonalReview({
    required this.target,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
    this.rating,
    this.comment = '',
    this.deletedAt,
    this.adoptedFrom,
  }) {
    validatePersonalRating(rating);
    validatePersonalComment(comment);
    if (revision < 1) throw FormatException(tr('评价版本无效。'));
  }

  final ReviewTarget target;
  final int revision;
  final double? rating;
  final String comment;
  final DateTime createdAt, updatedAt;
  final DateTime? deletedAt;
  final ReviewSourceIdentity? adoptedFrom;
  bool get deleted => deletedAt != null;
  bool get hasContent => !deleted && (rating != null || comment.isNotEmpty);

  Map<String, Object?> toJson() => {
    'version': 1,
    'target': target.toJson(),
    'revision': revision,
    'rating': rating,
    'comment': comment,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'adoptedFrom': adoptedFrom?.toJson(),
  };

  factory PersonalReview.fromJson(Map<String, Object?> json) {
    if (json['version'] != 1 ||
        json['target'] is! Map ||
        json['revision'] is! int ||
        json['comment'] is! String) {
      throw FormatException(tr('评价数据版本或内容无效。'));
    }
    return PersonalReview(
      target: ReviewTarget.fromJson(_map(json['target'])),
      revision: json['revision']! as int,
      rating: _rating(json['rating']),
      comment: json['comment']! as String,
      createdAt: _time(json['createdAt']),
      updatedAt: _time(json['updatedAt']),
      deletedAt: json['deletedAt'] == null ? null : _time(json['deletedAt']),
      adoptedFrom: json['adoptedFrom'] == null
          ? null
          : ReviewSourceIdentity.fromJson(_map(json['adoptedFrom'])),
    );
  }
}

/// Source observations stay separate from the local opinion. A missing field
/// means "not observed"; a present null/empty field represents an explicit
/// empty value and is only applied after the user chooses to adopt it.
class ReviewSourceSnapshot {
  ReviewSourceSnapshot({
    required this.source,
    required this.sourceRevision,
    required this.acquiredAt,
    this.hasRating = true,
    this.rating,
    this.hasComment = true,
    this.comment,
    this.deleted = false,
  }) {
    _identity(sourceRevision, tr('来源版本'));
    validatePersonalRating(rating);
    validatePersonalComment(comment ?? '');
    if ((!hasRating && rating != null) || (!hasComment && comment != null)) {
      throw FormatException(tr('未观察的评价字段不能包含值。'));
    }
  }

  final ReviewSourceIdentity source;
  final String sourceRevision;
  final DateTime acquiredAt;
  final bool hasRating, hasComment, deleted;
  final double? rating;
  final String? comment;

  Map<String, Object?> toJson() => {
    'version': 1,
    'source': source.toJson(),
    'sourceRevision': sourceRevision,
    'acquiredAt': acquiredAt.toUtc().toIso8601String(),
    'fields': {
      if (hasRating) 'rating': rating,
      if (hasComment) 'comment': comment,
    },
    'deleted': deleted,
  };

  factory ReviewSourceSnapshot.fromJson(Map<String, Object?> json) {
    if (json['version'] != 1 ||
        json['sourceRevision'] is! String ||
        json['source'] is! Map ||
        json['fields'] is! Map ||
        json['deleted'] is! bool) {
      throw FormatException(tr('来源评价的版本或内容无效。'));
    }
    final fields = _map(json['fields']);
    if (fields.keys.any((key) => key != 'rating' && key != 'comment') ||
        (fields['comment'] != null && fields['comment'] is! String)) {
      throw FormatException(tr('来源评价字段无效。'));
    }
    return ReviewSourceSnapshot(
      source: ReviewSourceIdentity.fromJson(_map(json['source'])),
      sourceRevision: json['sourceRevision']! as String,
      acquiredAt: _time(json['acquiredAt']),
      hasRating: fields.containsKey('rating'),
      rating: _rating(fields['rating']),
      hasComment: fields.containsKey('comment'),
      comment: fields['comment'] as String?,
      deleted: json['deleted']! as bool,
    );
  }
}

class ReviewConflictException implements Exception {
  const ReviewConflictException(this.message);
  final String message;
  @override
  String toString() => message;
}

void validatePersonalRating(double? value) {
  if (value != null && (!value.isFinite || value < 0 || value > 10)) {
    throw FormatException(tr('评分须为 0–10 之间的数值，可留空。'));
  }
}

void validatePersonalComment(String value) {
  if (value.length > 10000 || value.contains('\u0000')) {
    throw FormatException(tr('短评最多 10000 字，不能包含空字符。'));
  }
}

String personalRatingLabel(double? rating) {
  if (rating == null) return tr('未评分');
  final value = rating == rating.roundToDouble()
      ? rating.toInt().toString()
      : rating.toString();
  return '$value / 10';
}

void _identity(String value, String label) {
  if (value.trim().isEmpty ||
      value.length > 500 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw FormatException(trf('{label} 无效。', {'label': label}));
  }
}

Map<String, Object?> _map(Object? value) =>
    Map<String, Object?>.from(value! as Map);
double? _rating(Object? value) {
  if (value == null) return null;
  if (value is! num) throw FormatException(tr('评分格式无效。'));
  return value.toDouble();
}

DateTime _time(Object? value) {
  if (value is! String) throw FormatException(tr('评价时间无效。'));
  return DateTime.parse(value).toUtc();
}
