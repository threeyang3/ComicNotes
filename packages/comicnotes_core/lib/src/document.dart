import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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

  /// Reflowable EPUBs persist OPF spine positions, not screen page numbers.
  /// The fingerprint namespace also lets an offline library display the right
  /// units without opening or downloading the publication again.
  bool get isReflowableEpub =>
      format == DocumentFormat.epub &&
      (fingerprint?.startsWith('epub-text-v1:') ?? false);
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<DocumentPage> pages;
}

enum SourcePageLocatorKind { archive, remoteImage }

class SourcePageLocator {
  const SourcePageLocator({
    required String entryName,
    required int entryOccurrence,
    required int archiveOrder,
    required int uncompressedSize,
    required int crc32,
  }) : kind = SourcePageLocatorKind.archive,
       _entryName = entryName,
       _entryOccurrence = entryOccurrence,
       _archiveOrder = archiveOrder,
       _uncompressedSize = uncompressedSize,
       _crc32 = crc32,
       remoteResourceId = null,
       remoteContentVersion = null,
       remotePageIndex = null,
       renditionMaxWidth = null;

  /// An image page in a locally established observation of an online resource.
  ///
  /// The version is an identity boundary, not proof of a whole-file hash.
  /// Access URLs are not stored; a rendition width is separate from identity.
  const SourcePageLocator.remote({
    required String resourceId,
    required String contentVersion,
    required int pageIndex,
    this.renditionMaxWidth,
  }) : assert(resourceId != ''),
       assert(contentVersion != ''),
       assert(pageIndex >= 0),
       assert(renditionMaxWidth == null || renditionMaxWidth > 0),
       kind = SourcePageLocatorKind.remoteImage,
       remoteResourceId = resourceId,
       remoteContentVersion = contentVersion,
       remotePageIndex = pageIndex,
       _entryName = null,
       _entryOccurrence = null,
       _archiveOrder = null,
       _uncompressedSize = null,
       _crc32 = null;

  final SourcePageLocatorKind kind;
  bool get isArchive => kind == SourcePageLocatorKind.archive;
  final String? remoteResourceId;
  final String? remoteContentVersion;
  final int? remotePageIndex;

  /// Width requested from a PSE rendition template, when present. This does
  /// not enter page identity and does not claim that the delivered image is
  /// the original source resolution.
  final int? renditionMaxWidth;
  final String? _entryName;
  final int? _entryOccurrence, _archiveOrder, _uncompressedSize, _crc32;

  // Remote images have no ZIP entry, byte offset or CRC. Failing explicitly
  // prevents archive-specific code from treating invented zeroes as evidence.
  String get entryName => _entryName ?? _notArchive();
  int get entryOccurrence => _entryOccurrence ?? _notArchive();
  int get archiveOrder => _archiveOrder ?? _notArchive();
  int get uncompressedSize => _uncompressedSize ?? _notArchive();
  int get crc32 => _crc32 ?? _notArchive();
  Never _notArchive() =>
      throw StateError('Remote image pages have no archive locator');

  Map<String, Object> toJson() => isArchive
      ? {
          // Keep historical JSON byte-for-byte compatible with old archives.
          'entryName': entryName,
          'entryOccurrence': entryOccurrence,
          'archiveOrder': archiveOrder,
          'uncompressedSize': uncompressedSize,
          'crc32': crc32,
        }
      : {
          'type': 'remote-image',
          'version': 1,
          'resourceId': remoteResourceId!,
          'contentVersion': remoteContentVersion!,
          'pageIndex': remotePageIndex!,
          if (renditionMaxWidth != null)
            'renditionMaxWidth': renditionMaxWidth!,
        };

  factory SourcePageLocator.fromJson(Map<String, Object?> json) {
    final type = json['type'];
    if (type == null) {
      return SourcePageLocator(
        entryName: json['entryName'] as String,
        entryOccurrence: (json['entryOccurrence'] as num).toInt(),
        archiveOrder: (json['archiveOrder'] as num).toInt(),
        uncompressedSize: (json['uncompressedSize'] as num).toInt(),
        crc32: (json['crc32'] as num).toInt(),
      );
    }
    if (type != 'remote-image' || json['version'] != 1) {
      throw const FormatException('Unsupported page locator type or version');
    }
    final resource = json['resourceId'];
    final version = json['contentVersion'];
    final index = json['pageIndex'];
    final width = json['renditionMaxWidth'];
    if (resource is! String ||
        resource.isEmpty ||
        version is! String ||
        version.isEmpty ||
        index is! int ||
        index < 0 ||
        (width != null && (width is! int || width <= 0)) ||
        json.containsKey('crc32') ||
        json.containsKey('entryName')) {
      throw const FormatException('Invalid remote page locator');
    }
    return SourcePageLocator.remote(
      resourceId: resource,
      contentVersion: version,
      pageIndex: index,
      renditionMaxWidth: width as int?,
    );
  }

  String get matchBaseKey => isArchive
      ? '$entryName\u0000$uncompressedSize\u0000$crc32'
      : 'remote-image-v1\u0000$remoteResourceId\u0000'
            '$remoteContentVersion\u0000$remotePageIndex';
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
          .split(RegExp(r'[·、,/，]')) // l10n-ignore
          .map((v) => v.trim().replaceAll('臺版', '台版')) // l10n-ignore
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  final result = labels.join(' · ');
  if (result.length > 80) throw ArgumentError(tr('版本名称不能超过 80 个字符'));
  return result.isEmpty ? null : result;
}
