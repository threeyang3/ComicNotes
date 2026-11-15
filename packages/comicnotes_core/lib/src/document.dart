import 'ids.dart';
import 'source_locator.dart';

enum DocumentFormat {
  cbz,
  cbr,
  pdf,
  epub,
  folder,
  imageSequence,
  remotePages,
  mobi,
}

enum PublicationType { volume, chapter, special, fanbook, artbook, other }

enum DocumentReplicaKind { local, remote, managedLocal }

enum DocumentAvailability {
  available,
  missing,
  offline,
  downloading,
  unavailable,
}

enum DownloadState { queued, downloading, completed, failed, cancelled }

String? normalizePublicationFullTitle(String? title) {
  final value = title?.trim();
  return value == null || value.isEmpty ? null : value;
}

class Publication {
  const Publication({
    required this.id,
    required this.seriesId,
    required this.title,
    this.fullTitle,
    this.hasDisplayTitle = false,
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
  final bool hasDisplayTitle;

  /// Custom full name. A null value follows the original filename.
  final String? fullTitle;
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
    this.originalFilename,
    this.fingerprint,
    this.preparationError,
    this.expectedRemoteSize,
    this.expectedRemoteRevision,
    Iterable<DocumentPage> pages = const [],
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now().toUtc(),
       updatedAt = updatedAt ?? DateTime.now().toUtc(),
       pages = List.unmodifiable(pages),
       assert(pageCount >= 0, 'Page count cannot be negative');

  final DocumentId id;
  final DocumentFormat format;
  final String? title;
  final String? originalFilename;

  /// Zero means a registered remote document awaiting inspection.
  final int pageCount;
  bool get needsPreparation => pageCount == 0;
  final String? preparationError;
  final int? expectedRemoteSize;
  final String? expectedRemoteRevision;
  final String? fingerprint;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<DocumentPage> pages;
}

class SourcePageLocator {
  const SourcePageLocator({
    required this.entryName,
    required this.entryOccurrence,
    required this.archiveOrder,
    required this.uncompressedSize,
    required this.crc32,
  });

  final String entryName;
  final int entryOccurrence;
  final int archiveOrder;
  final int uncompressedSize;
  final int crc32;

  Map<String, Object> toJson() => {
    'entryName': entryName,
    'entryOccurrence': entryOccurrence,
    'archiveOrder': archiveOrder,
    'uncompressedSize': uncompressedSize,
    'crc32': crc32,
  };

  factory SourcePageLocator.fromJson(Map<String, Object?> json) =>
      SourcePageLocator(
        entryName: json['entryName'] as String,
        entryOccurrence: (json['entryOccurrence'] as num).toInt(),
        archiveOrder: (json['archiveOrder'] as num).toInt(),
        uncompressedSize: (json['uncompressedSize'] as num).toInt(),
        crc32: (json['crc32'] as num).toInt(),
      );

  String get matchBaseKey => '$entryName\u0000$uncompressedSize\u0000$crc32';
}

class PageMatchSignature {
  const PageMatchSignature({
    required this.entryName,
    required this.uncompressedSize,
    required this.crc32,
    required this.duplicateOccurrence,
  });

  final String entryName;
  final int uncompressedSize;
  final int crc32;
  final int duplicateOccurrence;

  String get key =>
      '$entryName\u0000$uncompressedSize\u0000$crc32\u0000'
      '$duplicateOccurrence';
}

class DocumentPage {
  const DocumentPage({
    required this.id,
    required this.pageIndex,
    required this.sourceName,
    required this.locator,
    this.fingerprint,
  }) : assert(pageIndex >= 0);

  final PageId id;
  final int pageIndex;
  final String sourceName;
  final SourcePageLocator locator;
  final String? fingerprint;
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
    String? location,
    SourceLocator? locator,
    this.kind = DocumentReplicaKind.local,
    this.availability = DocumentAvailability.available,
    this.fingerprint,
    this.cachedAt,
    DateTime? updatedAt,
  }) : locator = _resolveLocator(location: location, locator: locator),
       updatedAt = updatedAt ?? DateTime.now().toUtc();
  final DocumentReplicaId id;
  final DocumentId documentId;
  final SourceId sourceId;

  /// Persisted opaque source-relative locator value.
  ///
  /// The field name remains `location` for schema compatibility. New code
  /// should pass [locator] so source-specific semantics do not leak into core.
  String get location => locator.value;
  final SourceLocator locator;

  final DocumentReplicaKind kind;
  final DocumentAvailability availability;
  final String? fingerprint;
  final DateTime? cachedAt;
  final DateTime updatedAt;

  static SourceLocator _resolveLocator({
    required String? location,
    required SourceLocator? locator,
  }) {
    if (location != null && locator != null) {
      throw ArgumentError('Provide either location or locator, not both');
    }
    if (locator != null) return locator;
    if (location != null) return SourceLocator(location);
    throw ArgumentError('A replica requires a location or locator');
  }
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

/// User-facing labels belong to a document, shared by its remote/offline replicas.
String? normalizeDocumentEdition(String? value) {
  final labels =
      (value ?? '')
          .split(RegExp(r'[·、,/，]'))
          .map((v) => v.trim().replaceAll('臺版', '台版'))
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  final result = labels.join(' · ');
  if (result.length > 80) throw ArgumentError('版本名称不能超过 80 个字符');
  return result.isEmpty ? null : result;
}
