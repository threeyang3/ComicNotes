import 'package:comicnotes_core/comicnotes_core.dart';

/// Portable chapter metadata. The local replica stamp is never published.
final class LibraryChapterDirectory {
  LibraryChapterDirectory({
    required this.documentId,
    required this.format,
    required this.fingerprint,
    required this.pageCount,
    required this.updatedAt,
    required Iterable<({String title, int pageIndex})> chapters,
  }) : chapters = List.unmodifiable(chapters);

  final DocumentId documentId;
  final DocumentFormat format;
  final String fingerprint;
  final int pageCount;
  final DateTime updatedAt;
  final List<({String title, int pageIndex})> chapters;

  static final _cbzFingerprint = RegExp(r'^[a-f0-9]{64}$');
  static final _epubFingerprint = RegExp(r'^epub-v1:[a-f0-9]{64}$');

  bool get valid =>
      documentId.value.isNotEmpty &&
      documentId.value.length <= 512 &&
      !documentId.value.contains('\u0000') &&
      pageCount > 0 &&
      switch (format) {
        DocumentFormat.cbz => _cbzFingerprint.hasMatch(fingerprint),
        DocumentFormat.epub => _epubFingerprint.hasMatch(fingerprint),
        _ => false,
      } &&
      chapters.every(
        (chapter) => chapter.pageIndex >= 0 && chapter.pageIndex < pageCount,
      );

  Object toJson() => [
    documentId.value,
    format.name,
    fingerprint,
    pageCount,
    updatedAt.toUtc().toIso8601String(),
    chaptersToJson(chapters),
  ];

  factory LibraryChapterDirectory.fromJson(Object? value) {
    if (value case [
      final String id,
      final String format,
      final String fingerprint,
      final int pageCount,
      final String updated,
      final List<Object?> chapters,
    ]) {
      final type = DocumentFormat.values
          .where((item) => item.name == format)
          .firstOrNull;
      final updatedAt = DateTime.tryParse(updated);
      if (type != null && updatedAt != null && updatedAt.isUtc) {
        final directory = LibraryChapterDirectory(
          documentId: DocumentId(id),
          format: type,
          fingerprint: fingerprint,
          pageCount: pageCount,
          updatedAt: updatedAt,
          chapters: chaptersFromJson(chapters),
        );
        if (directory.valid) return directory;
      }
    }
    throw const FormatException('Invalid portable chapter directory');
  }
}

List<Object?> chaptersToJson(
  Iterable<({String title, int pageIndex})> chapters,
) => [
  for (final chapter in chapters) [chapter.title, chapter.pageIndex],
];

List<({String title, int pageIndex})> chaptersFromJson(Object? value) {
  if (value is! List<Object?>)
    throw const FormatException('Invalid chapter list');
  return [
    for (final item in value)
      switch (item) {
        [final String title, final int pageIndex] when pageIndex >= 0 => (
          title: title,
          pageIndex: pageIndex,
        ),
        _ => throw const FormatException('Invalid chapter'),
      },
  ];
}
