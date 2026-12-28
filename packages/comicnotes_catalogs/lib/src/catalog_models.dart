import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'catalog_exception.dart';

const atomNamespace = 'http://www.w3.org/2005/Atom';
const opdsNamespace = 'http://opds-spec.org/2010/catalog';
const pseNamespace = 'http://vaemendis.net/opds-pse/ns';
const pseStreamRelation = 'http://vaemendis.net/opds-pse/stream';
const openSearchNamespace = 'http://a9.com/-/spec/opensearch/1.1/';

/// Public connection configuration. Credentials never belong in this object.
final class CatalogConnection {
  const CatalogConnection({
    required this.id,
    required this.name,
    required this.uri,
    required this.accountScope,
    this.allowInsecureHttp = false,
  });

  final String id;
  final String name;
  final Uri uri;

  /// A persisted opaque account identity, not a password or access token.
  final String accountScope;
  final bool allowInsecureHttp;

  bool get needsHttpConsent => uri.scheme == 'http' && !allowInsecureHttp;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'uri': uri.toString(),
    'accountScope': accountScope,
    'allowInsecureHttp': allowInsecureHttp,
  };

  factory CatalogConnection.fromJson(Map<String, dynamic> json) =>
      CatalogConnection(
        id: json['id'] as String,
        name: json['name'] as String,
        uri: Uri.parse(json['uri'] as String),
        accountScope: json['accountScope'] as String,
        allowInsecureHttp: json['allowInsecureHttp'] == true,
      );
}

enum CatalogAcquisitionKind {
  direct,
  openAccess,
  sample,
  purchase,
  borrow,
  subscription,
  indirect,
  other,
}

final class CatalogLink {
  const CatalogLink({
    required this.uri,
    required this.rel,
    this.mediaType,
    this.title,
    this.indirect = false,
  });

  final Uri uri;
  final String rel;
  final String? mediaType;
  final String? title;
  final bool indirect;

  String get mimeType =>
      (mediaType ?? '').split(';').first.trim().toLowerCase();

  CatalogAcquisitionKind get acquisitionKind {
    if (indirect) return CatalogAcquisitionKind.indirect;
    return switch (rel) {
      'http://opds-spec.org/acquisition' => CatalogAcquisitionKind.direct,
      'http://opds-spec.org/acquisition/open-access' =>
        CatalogAcquisitionKind.openAccess,
      'http://opds-spec.org/acquisition/sample' ||
      'preview' => CatalogAcquisitionKind.sample,
      'http://opds-spec.org/acquisition/buy' => CatalogAcquisitionKind.purchase,
      'http://opds-spec.org/acquisition/borrow' =>
        CatalogAcquisitionKind.borrow,
      'http://opds-spec.org/acquisition/subscribe' =>
        CatalogAcquisitionKind.subscription,
      _ => CatalogAcquisitionKind.other,
    };
  }

  /// This only describes acquisition intent; file format still needs checking.
  bool get isDirectAcquisition =>
      acquisitionKind == CatalogAcquisitionKind.direct ||
      acquisitionKind == CatalogAcquisitionKind.openAccess;

  Map<String, dynamic> toJson() => {
    'uri': uri.toString(),
    'rel': rel,
    if (mediaType != null) 'mediaType': mediaType,
    if (title != null) 'title': title,
    if (indirect) 'indirect': true,
  };

  factory CatalogLink.fromJson(Map<String, dynamic> json) => CatalogLink(
    uri: Uri.parse(json['uri'] as String),
    rel: json['rel'] as String,
    mediaType: json['mediaType'] as String?,
    title: json['title'] as String?,
    indirect: json['indirect'] == true,
  );
}

final class CatalogPseLink {
  const CatalogPseLink({
    required this.template,
    required this.count,
    required this.mediaType,
    this.lastRead,
    this.lastReadDate,
  });

  /// Absolute template; braces are preserved, never used as persistent identity.
  final String template;
  final int count;
  final String mediaType;

  /// Server observation, 1-based. It does not supersede local reading progress.
  final int? lastRead;
  final DateTime? lastReadDate;
  int? get lastReadIndex => lastRead == null ? null : lastRead! - 1;
  bool get hasWidthParameter => template.contains('{maxWidth}');

  Uri pageUri(int index, {int maxWidth = 2048}) {
    if (index < 0 || index >= count) {
      throw RangeError.range(index, 0, count - 1, 'index');
    }
    if (maxWidth < 1 || maxWidth > 8192) {
      throw ArgumentError.value(maxWidth, 'maxWidth');
    }
    return Uri.parse(
      template
          .replaceAll('{pageNumber}', '$index')
          .replaceAll('{maxWidth}', '$maxWidth'),
    );
  }

  Map<String, dynamic> toJson() => {
    'template': template,
    'count': count,
    'mediaType': mediaType,
    if (lastRead != null) 'lastRead': lastRead,
    if (lastReadDate != null) 'lastReadDate': lastReadDate!.toIso8601String(),
  };

  factory CatalogPseLink.fromJson(Map<String, dynamic> json) => CatalogPseLink(
    template: json['template'] as String,
    count: json['count'] as int,
    mediaType: json['mediaType'] as String,
    lastRead: json['lastRead'] as int?,
    lastReadDate: json['lastReadDate'] == null
        ? null
        : DateTime.tryParse(json['lastReadDate'] as String),
  );
}

final class CatalogEntry {
  const CatalogEntry({
    required this.id,
    required this.title,
    required this.sourceUri,
    this.authors = const [],
    this.summary,
    this.links = const [],
    this.pse,
    this.detailUri,
    this.navigationUri,
    this.imageUri,
    this.thumbnailUri,
    this.updated,
    this.published,
    this.identityIsStable = true,
  });

  final String id;
  final String title;
  final Uri sourceUri;
  final List<String> authors;
  final String? summary;
  final List<CatalogLink> links;
  final CatalogPseLink? pse;
  final Uri? detailUri;
  final Uri? navigationUri;
  final Uri? imageUri;
  final Uri? thumbnailUri;

  /// Metadata observation only, never a document content revision.
  final String? updated;
  final String? published;

  /// False for malformed entries without atom:id. They are not deduplicated.
  final bool identityIsStable;

  List<CatalogLink> get acquisitions =>
      List.unmodifiable(links.where((link) => link.isDirectAcquisition));

  CatalogEntry mergeDetails(CatalogEntry details) {
    if (identityIsStable && (!details.identityIsStable || details.id != id)) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('完整条目与目录条目标识不同'),
      );
    }
    String linkKind(CatalogLink link) =>
        '${link.rel}\u0000${link.isDirectAcquisition ? link.mimeType : link.mediaType ?? ''}\u0000${link.indirect}';
    final observedKinds = details.links.map(linkKind).toSet();
    final mergedLinks = [
      ...links.where((link) => !observedKinds.contains(linkKind(link))),
      ...details.links,
    ];
    return CatalogEntry(
      id: id,
      title: details.title.trim().isEmpty ? title : details.title,
      // A standalone Atom entry may live behind a temporary signed link.
      // Retain the page which advertised it so the link can be reacquired.
      sourceUri: detailUri == null ? details.sourceUri : sourceUri,
      authors: details.authors.isEmpty ? authors : details.authors,
      summary: details.summary?.trim().isNotEmpty == true
          ? details.summary
          : summary,
      links: List.unmodifiable(mergedLinks),
      pse: details.pse ?? pse,
      detailUri: details.detailUri ?? detailUri,
      navigationUri: details.navigationUri ?? navigationUri,
      imageUri: details.imageUri ?? imageUri,
      thumbnailUri: details.thumbnailUri ?? thumbnailUri,
      updated: details.updated ?? updated,
      published: details.published ?? published,
      identityIsStable: identityIsStable,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sourceUri': sourceUri.toString(),
    'authors': authors,
    if (summary != null) 'summary': summary,
    'links': links.map((link) => link.toJson()).toList(),
    if (pse != null) 'pse': pse!.toJson(),
    if (detailUri != null) 'detailUri': detailUri.toString(),
    if (navigationUri != null) 'navigationUri': navigationUri.toString(),
    if (imageUri != null) 'imageUri': imageUri.toString(),
    if (thumbnailUri != null) 'thumbnailUri': thumbnailUri.toString(),
    if (updated != null) 'updated': updated,
    if (published != null) 'published': published,
    'identityIsStable': identityIsStable,
  };

  factory CatalogEntry.fromJson(Map<String, dynamic> json) => CatalogEntry(
    id: json['id'] as String,
    title: json['title'] as String,
    sourceUri: Uri.parse(json['sourceUri'] as String),
    authors: (json['authors'] as List? ?? const []).cast<String>(),
    summary: json['summary'] as String?,
    links: (json['links'] as List? ?? const [])
        .map(
          (link) =>
              CatalogLink.fromJson(Map<String, dynamic>.from(link as Map)),
        )
        .toList(growable: false),
    pse: json['pse'] == null
        ? null
        : CatalogPseLink.fromJson(
            Map<String, dynamic>.from(json['pse'] as Map),
          ),
    detailUri: _uri(json['detailUri']),
    navigationUri: _uri(json['navigationUri']),
    imageUri: _uri(json['imageUri']),
    thumbnailUri: _uri(json['thumbnailUri']),
    updated: json['updated'] as String?,
    published: json['published'] as String?,
    identityIsStable: json['identityIsStable'] != false,
  );

  static Uri? _uri(Object? value) =>
      value == null ? null : Uri.parse(value as String);
}

final class CatalogFeed {
  const CatalogFeed({
    required this.uri,
    required this.title,
    required this.entries,
    this.nextUri,
    this.searchUri,
    this.isEntry = false,
  });

  final Uri uri;
  final String title;
  final List<CatalogEntry> entries;
  final Uri? nextUri;
  final Uri? searchUri;
  final bool isEntry;
}
