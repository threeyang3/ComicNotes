import 'ids.dart';

enum PublicationStatus {
  unknown,
  ongoing,
  completed;

  static PublicationStatus fromName(Object? value) =>
      values.where((status) => status.name == value).firstOrNull ?? unknown;
}

class Series {
  Series({
    required this.id,
    required this.title,
    this.sortTitle,
    this.originalTitle,
    this.author,
    this.coverUri,
    this.description,
    this.publicationStatus = PublicationStatus.unknown,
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
  final PublicationStatus publicationStatus;
  final DateTime createdAt;
  final DateTime updatedAt;
}
