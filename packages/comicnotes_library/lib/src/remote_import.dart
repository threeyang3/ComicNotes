import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';

/// Validated immutable data. Network inspection finishes before this is built.
class RemoteImport {
  RemoteImport({
    required this.document,
    required this.replica,
    required Iterable<DocumentPage> pages,
    required this.title,
    this.seriesId,
    this.newSeriesTitle,
  }) : pages = List.unmodifiable(pages);
  final Document document;
  final DocumentReplica replica;
  final List<DocumentPage> pages;
  final String title;
  final SeriesId? seriesId;
  final String? newSeriesTitle;

  LibraryEntry entry(Series series) => LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId(generateUuidV4()),
      seriesId: series.id,
      title: title.trim(),
    ),
    document: document,
    replica: replica,
    documentPages: pages,
  );
  void validate() {
    if (title.trim().isEmpty ||
        (seriesId == null && (newSeriesTitle?.trim().isEmpty ?? true)) ||
        document.pageCount != pages.length ||
        pages.isEmpty ||
        replica.documentId != document.id ||
        replica.kind != DocumentReplicaKind.remote) {
      throw const RemoteImportException('invalidImport');
    }
  }
}

class RemoteImportResult {
  const RemoteImportResult(this.entry, {required this.created});
  final LibraryEntry entry;
  final bool created;
}

class RemoteImportException implements Exception {
  const RemoteImportException(this.code);
  final String code;
  @override
  String toString() => 'RemoteImportException($code)';
}
