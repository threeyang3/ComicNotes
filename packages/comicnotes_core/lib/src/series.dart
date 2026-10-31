import 'ids.dart';

class Series {
  Series({
    required this.id,
    required this.title,
    this.sortTitle,
    this.originalTitle,
    this.author,
    this.coverUri,
    this.description,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now().toUtc(),
       updatedAt = updatedAt ?? DateTime.now().toUtc();

  final SeriesId id;
  final String title;
  final String? sortTitle;
  final String? originalTitle;
  final String? author;
  final Uri? coverUri;
  final String? description;
  final DateTime createdAt;
  final DateTime updatedAt;
}
