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
    this.publicationId,
    this.publicationType = PublicationType.volume,
    this.volumeNumber,
    this.sortOrder,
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
  final PublicationId? publicationId;
  final PublicationType publicationType;
  final int? volumeNumber;
  final int? sortOrder;
  final bool manualTitle;
  final String? edition;
  final bool editionIsManual;
  final bool notifyNewSeries;
  final void Function(RemoteImportResult)? onRegistered;

  LibraryEntry entry(Series series, {Publication? existingPublication}) {
    final publication = Publication(
      id: publicationId ?? PublicationId(generateUuidV4()),
      seriesId: series.id,
      title: title.trim(),
      type: publicationType,
      number: volumeNumber,
      sortOrder: sortOrder ?? volumeNumber ?? 0,
      hasDisplayTitle: manualTitle,
    );
    if (existingPublication != null &&
        (existingPublication.id != publication.id ||
            existingPublication.seriesId != publication.seriesId ||
            existingPublication.title != publication.title ||
            existingPublication.type != publication.type ||
            existingPublication.number != publication.number ||
            existingPublication.sortOrder != publication.sortOrder)) {
      throw const RemoteImportException('publication_group_conflict');
    }
    return LibraryEntry(
      series: series,
      publication: existingPublication ?? publication,
      document: document,
      replica: replica,
      documentPages: pages,
      edition: normalizeDocumentEdition(edition),
      editionIsManual: editionIsManual,
    );
  }

  void validate() {
    if (title.trim().isEmpty ||
        (volumeNumber != null &&
            (volumeNumber! < 0 ||
                (publicationType != PublicationType.volume &&
                    publicationType != PublicationType.chapter))) ||
        (sortOrder != null && sortOrder! < 0) ||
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
