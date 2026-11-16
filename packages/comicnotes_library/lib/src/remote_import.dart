import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';

/// Immutable registration or inspected data. Deferred registrations contain no
/// pages or fingerprint until background inspection publishes validated metadata.
class RemoteImport {
  RemoteImport({
    required this.document,
    required this.replica,
    required Iterable<DocumentPage> pages,
    required this.title,
    this.deferred = false,
    this.seriesId,
    this.newSeriesTitle,
    this.newSeriesId,
    this.volumeNumber,
    this.manualTitle = false,
    this.edition,
    this.editionIsManual = false,
    this.notifyNewSeries = true,
    this.onRegistered,
  }) : pages = List.unmodifiable(pages);
  final bool deferred;
  final Document document;
  final DocumentReplica replica;
  final List<DocumentPage> pages;
  final String title;
  final SeriesId? seriesId;
  final String? newSeriesTitle;
  final SeriesId? newSeriesId;
  final int? volumeNumber;
  final bool manualTitle;
  final String? edition;
  final bool editionIsManual;
  final bool notifyNewSeries;
  final void Function(RemoteImportResult)? onRegistered;

  LibraryEntry entry(Series series) => LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId(generateUuidV4()),
      seriesId: series.id,
      title: title.trim(),
      number: volumeNumber,
      sortOrder: volumeNumber ?? 0,
      hasDisplayTitle: manualTitle,
    ),
    document: document,
    replica: replica,
    documentPages: pages,
    edition: normalizeDocumentEdition(edition),
    editionIsManual: editionIsManual,
  );
  void validate() {
    if (title.trim().isEmpty ||
        (volumeNumber != null && volumeNumber! < 0) ||
        (seriesId == null && (newSeriesTitle?.trim().isEmpty ?? true)) ||
        document.pageCount != pages.length ||
        (deferred
            ? (document.pageCount != 0 || document.fingerprint != null)
            : pages.isEmpty) ||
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
