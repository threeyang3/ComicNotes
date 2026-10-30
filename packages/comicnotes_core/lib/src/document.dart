import 'ids.dart';

enum DocumentFormat { cbz, cbr, pdf, epub, folder }

class Publication {
  const Publication({
    required this.id,
    required this.seriesId,
    required this.title,
    required this.format,
    required this.pageCount,
    required this.importedAt,
    this.filePath,
  }) : assert(pageCount > 0, 'A publication must contain at least one page');

  final EntityId id;
  final EntityId seriesId;
  final String title;
  final DocumentFormat format;
  final int pageCount;
  final DateTime importedAt;
  final String? filePath;
}
