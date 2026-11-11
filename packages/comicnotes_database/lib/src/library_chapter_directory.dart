import 'package:comicnotes_core/comicnotes_core.dart';

import 'editorial_model.dart';

/// Portable chapter metadata. The local replica stamp is never published.
final class LibraryChapterDirectory {
  LibraryChapterDirectory({
    required this.documentId,
    required this.format,
    required this.fingerprint,
    required this.pageCount,
    required this.updatedAt,
    required Iterable<({String title, int pageIndex})> chapters,
    this.editorial,
  }) : chapters = List.unmodifiable(chapters);

  final DocumentId documentId;
  final DocumentFormat format;
  final String fingerprint;
  final int pageCount;
  final DateTime updatedAt;
  final List<({String title, int pageIndex})> chapters;
  final EditorialState? editorial;

  static final _cbzFingerprint = RegExp(r'^[a-f0-9]{64}$');
  static final _epubFingerprint = RegExp(r'^epub-v1:[a-f0-9]{64}$');

  bool get valid =>
      documentId.value.isNotEmpty &&
      documentId.value.length <= 512 &&
      !documentId.value.contains('\u0000') &&
      pageCount > 0 &&
      (editorial == null ||
          editorial!.fingerprint == fingerprint &&
              editorial!.pageCount == pageCount) &&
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

  /// The established six-element directory stays readable by old clients.
  /// New clients carry this optional companion through the same chapter sync
  /// process in a separate chapter-edits file. The legacy manifest retains its
  /// exact two-key envelope and six-element rows for older readers.
  Object? toEditorialJson() => editorial == null
      ? null
      : {'directory': toJson(), 'state': editorial!.toJson()};

  factory LibraryChapterDirectory.fromEditorialJson(Object? value) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('Invalid editorial chapter directory');
    }
    final base = LibraryChapterDirectory.fromJson(value['directory']);
    final state = EditorialState.fromJson(value['state']);
    final directory = LibraryChapterDirectory(
      documentId: base.documentId,
      format: base.format,
      fingerprint: base.fingerprint,
      pageCount: base.pageCount,
      updatedAt: base.updatedAt,
      chapters: base.chapters,
      editorial: state,
    );
    if (!directory.valid) {
      throw const FormatException('Editorial directory identity mismatch');
    }
    return directory;
  }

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
