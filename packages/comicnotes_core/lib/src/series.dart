import 'ids.dart';

class Series {
  const Series({
    required this.id,
    required this.title,
    this.author,
    this.coverUri,
    this.description,
  });

  final EntityId id;
  final String title;
  final String? author;
  final Uri? coverUri;
  final String? description;
}
