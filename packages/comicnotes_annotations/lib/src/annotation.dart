import 'geometry.dart';

enum AnnotationKind { region, pageNote, bookmark }

class Annotation {
  Annotation({
    required this.id,
    required this.publicationId,
    required this.pageIndex,
    required this.kind,
    required this.body,
    required this.createdAt,
    required this.updatedAt,
    this.region,
    Iterable<String> tags = const [],
  }) : tags = _normalizeTags(tags),
       assert(pageIndex >= 0, 'Page index cannot be negative') {
    if ((kind == AnnotationKind.region) != (region != null)) {
      throw ArgumentError('Only region annotations can contain a rectangle');
    }
  }

  final String id;
  final String publicationId;
  final int pageIndex;
  final AnnotationKind kind;
  final String body;
  final DateTime createdAt;
  final DateTime updatedAt;
  final NormalizedRect? region;
  final List<String> tags;

  factory Annotation.fromJson(Map<String, Object?> json) => Annotation(
    id: json['id'] as String,
    publicationId: json['publicationId'] as String,
    pageIndex: json['pageIndex'] as int,
    kind: AnnotationKind.values.byName(json['kind'] as String),
    body: json['body'] as String,
    region: json['region'] == null
        ? null
        : NormalizedRect.fromJson(
            Map<String, Object?>.from(json['region'] as Map),
          ),
    tags: (json['tags'] as List<Object?>?)?.cast<String>() ?? const [],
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
    'id': id,
    'publicationId': publicationId,
    'pageIndex': pageIndex,
    'kind': kind.name,
    'body': body,
    'region': region?.toJson(),
    'tags': tags,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}
