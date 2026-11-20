import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../../platform/local_file_access.dart';
import 'sync_timestamp.dart';

List<Map<String, Object?>> encodeLibraryEntries(
  Iterable<LibraryEntry> entries,
) {
  final ordered = entries.toList()
    ..sort((a, b) {
      final document = a.document.id.value.compareTo(b.document.id.value);
      return document == 0
          ? a.publication.id.value.compareTo(b.publication.id.value)
          : document;
    });
  return [
    for (final entry in ordered)
      {
        'series': {
          'id': entry.series.id.value,
          'title': entry.series.title,
          'author': entry.series.author,
          'createdAt': entry.series.createdAt.toUtc().toIso8601String(),
          'updatedAt': entry.series.updatedAt.toUtc().toIso8601String(),
        },
        'publication': {
          'id': entry.publication.id.value,
          'title': entry.publication.title,
          'type': entry.publication.type.name,
          'number': entry.publication.number,
          'sortOrder': entry.publication.sortOrder,
          'releaseDate': entry.publication.releaseDate
              ?.toUtc()
              .toIso8601String(),
        },
        'document': {
          'id': entry.document.id.value,
          'format': entry.document.format.name,
          'title': entry.document.title,
          'pageCount': entry.document.pageCount,
          'fingerprint': _contentFingerprint(entry.document.fingerprint),
          'createdAt': entry.document.createdAt.toUtc().toIso8601String(),
          'updatedAt': entry.document.updatedAt.toUtc().toIso8601String(),
        },
        'edition': entry.edition,
        'editionIsManual': entry.editionIsManual,
        'locations': _displayLocations(entry.originLocations),
        if (entry.baiduUpload case final link? when link.isValid)
          'baiduUpload': {'accountKey': link.accountKey, 'fsid': link.fsid},
      },
  ];
}

List<LibraryEntry> decodeLibraryEntries(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('Invalid library entries');
  }
  return [for (final row in value) _decodeEntry(row)];
}

List<String> encodeLibraryDeletions(Iterable<DocumentId> ids) =>
    ids.map((id) => id.value).toSet().toList()..sort();

List<DocumentId> decodeLibraryDeletions(Object? value) => [
  for (final id in _value<List<Object?>>(value)) DocumentId(_id(id)),
];

LibraryEntry _decodeEntry(Object? value) {
  final row = _object(value, {
    'series',
    'publication',
    'document',
    'edition',
    'editionIsManual',
    'locations',
    'baiduUpload',
  });
  final series = _object(row['series'], {
    'id',
    'title',
    'author',
    'createdAt',
    'updatedAt',
  });
  final publication = _object(row['publication'], {
    'id',
    'title',
    'type',
    'number',
    'sortOrder',
    'releaseDate',
  });
  final document = _object(row['document'], {
    'id',
    'format',
    'title',
    'pageCount',
    'fingerprint',
    'createdAt',
    'updatedAt',
  });
  final seriesId = SeriesId(_id(series['id']));
  final pageCount = _value<int>(document['pageCount']);
  if (pageCount < 0) throw const FormatException('Invalid page count');
  final fingerprint = _value<String?>(document['fingerprint']);
  if (fingerprint != null && _contentFingerprint(fingerprint) == null) {
    throw const FormatException('Unknown library fingerprint');
  }
  final locations = _value<List<Object?>>(row['locations']).map(_value<String>);
  if (!locations.every(_isDisplayLocation)) {
    throw const FormatException('Invalid library location');
  }
  return LibraryEntry(
    series: Series(
      id: seriesId,
      title: _value<String>(series['title']),
      author: _value<String?>(series['author']),
      createdAt: readSyncTimestamp(series['createdAt']),
      updatedAt: readSyncTimestamp(series['updatedAt']),
    ),
    publication: Publication(
      id: PublicationId(_id(publication['id'])),
      seriesId: seriesId,
      title: _value<String>(publication['title']),
      type: _enum(PublicationType.values, publication['type']),
      number: _value<int?>(publication['number']),
      sortOrder: _value<int>(publication['sortOrder']),
      releaseDate: publication['releaseDate'] == null
          ? null
          : readSyncTimestamp(publication['releaseDate']),
    ),
    document: Document(
      id: DocumentId(_id(document['id'])),
      format: _enum(DocumentFormat.values, document['format']),
      title: _value<String?>(document['title']),
      pageCount: pageCount,
      fingerprint: fingerprint,
      createdAt: readSyncTimestamp(document['createdAt']),
      updatedAt: readSyncTimestamp(document['updatedAt']),
    ),
    edition: _edition(row['edition']),
    editionIsManual: _value<bool>(row['editionIsManual']),
    originLocations: _displayLocations(locations),
    isSyncedOnly: true,
    baiduUpload: _baiduUpload(row['baiduUpload']),
  );
}

BaiduUploadedReplica? _baiduUpload(Object? value) {
  if (value == null) return null;
  final row = _object(value, {'accountKey', 'fsid'});
  final link = BaiduUploadedReplica(
    accountKey: _value<String>(row['accountKey']),
    fsid: _value<String>(row['fsid']),
  );
  if (link.isValid) return link;
  throw const FormatException('Invalid Baidu upload identity');
}

T _value<T>(Object? value) {
  if (value is T) return value;
  throw const FormatException('Invalid library entry');
}

Map<String, Object?> _object(Object? value, Set<String> fields) {
  final row = _value<Map<String, Object?>>(value);
  if (!row.keys.every(fields.contains)) {
    throw const FormatException('Unknown library entry field');
  }
  return row;
}

T _enum<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw const FormatException('Unknown library entry type');
}

final _identifier = RegExp(r'^[A-Za-z0-9_=-]{1,512}$');

String _id(Object? value) {
  final id = _value<String>(value);
  if (_identifier.hasMatch(id)) return id;
  throw const FormatException('Invalid library entry identity');
}

String? _edition(Object? value) {
  try {
    return normalizeDocumentEdition(_value<String?>(value));
  } on ArgumentError {
    throw const FormatException('Invalid library entry edition');
  }
}

final _hash = RegExp(
  r'^(?:(?:epub-v1|mobi-sha256|pdf-sha256):)?[a-f0-9]{64}$'
  r'|^pdf-range-v1:[a-f0-9]{64}(?::[a-f0-9]{64})?$',
);

String? _contentFingerprint(String? value) =>
    value != null && _hash.hasMatch(value) ? value : null;

final _driveLocator = RegExp(
  r"^onedrive:item:[A-Za-z0-9_.~%!'()*-]+:[A-Za-z0-9_.~%!'()*-]+$",
);
final _baiduLocator = RegExp(r'^file:[0-9]+$');
final _windowsPath = RegExp(r'^[A-Za-z]:[/\\]');

// These are labels only. Do not accept authenticated/download URLs as labels.
List<String> _displayLocations(Iterable<String> locations) =>
    locations.where(_isDisplayLocation).toSet().toList()..sort();

bool _isDisplayLocation(String value) {
  if (value.contains('\u0000') || LocalFileAccess.isAndroidSelection(value)) {
    return false;
  }
  if ((value.startsWith('/') && !value.startsWith('//')) ||
      _windowsPath.hasMatch(value) ||
      _driveLocator.hasMatch(value) ||
      _baiduLocator.hasMatch(value)) {
    return true;
  }
  if (!value.startsWith('webdav:/') || value.startsWith('webdav://')) {
    return false;
  }
  final uri = Uri.tryParse(value);
  return uri != null && !uri.hasAuthority && !uri.hasQuery && !uri.hasFragment;
}
