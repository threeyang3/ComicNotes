import 'ids.dart';

enum DocumentFormat { cbz, cbr, pdf, epub, folder, imageSequence, remotePages }

enum PublicationType { volume, chapter, special, fanbook, artbook, other }

enum DocumentReplicaKind { local, remote, managedLocal }

enum DocumentAvailability {
  available,
  missing,
  offline,
  downloading,
  unavailable,
}

class Publication {
  const Publication({
    required this.id,
    required this.seriesId,
    required this.title,
    this.type = PublicationType.volume,
    this.number,
    this.sortOrder = 0,
    this.releaseDate,
    this.coverUri,
  });

  final PublicationId id;
  final SeriesId seriesId;
  final PublicationType type;
  final String title;
  final int? number;
  final int sortOrder;
  final DateTime? releaseDate;
  final Uri? coverUri;
}

class Document {
  Document({
    required this.id,
    required this.format,
    required this.pageCount,
    this.title,
    this.fingerprint,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now().toUtc(),
       updatedAt = updatedAt ?? DateTime.now().toUtc(),
       assert(pageCount > 0, 'A document must contain at least one page');

  final DocumentId id;
  final DocumentFormat format;
  final String? title;
  final int pageCount;
  final String? fingerprint;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class PublicationDocument {
  const PublicationDocument({
    required this.publicationId,
    required this.documentId,
    this.sortOrder = 0,
  });
  final PublicationId publicationId;
  final DocumentId documentId;
  final int sortOrder;
}

class DocumentReplica {
  DocumentReplica({
    required this.id,
    required this.documentId,
    required this.sourceId,
    required this.location,
    this.kind = DocumentReplicaKind.local,
    this.availability = DocumentAvailability.available,
    this.fingerprint,
    this.cachedAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now().toUtc();
  final DocumentReplicaId id;
  final DocumentId documentId;
  final SourceId sourceId;
  final String location;
  final DocumentReplicaKind kind;
  final DocumentAvailability availability;
  final String? fingerprint;
  final DateTime? cachedAt;
  final DateTime updatedAt;
}

class PageReference {
  const PageReference({
    required this.documentId,
    required this.pageId,
    required this.pageIndex,
  }) : assert(pageIndex >= 0, 'Page index cannot be negative');
  final DocumentId documentId;
  final PageId pageId;
  final int pageIndex;
}

class Shelf {
  Shelf({
    required this.id,
    required this.title,
    this.sortOrder = 0,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().toUtc();
  final ShelfId id;
  final String title;
  final int sortOrder;
  final DateTime createdAt;
}

class ShelfSeries {
  const ShelfSeries({
    required this.shelfId,
    required this.seriesId,
    this.sortOrder = 0,
  });
  final ShelfId shelfId;
  final SeriesId seriesId;
  final int sortOrder;
}
