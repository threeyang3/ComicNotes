import 'package:comicnotes_database/comicnotes_database.dart'
    show validEditorialIsbn;

/// Numeric page IDs are meaningful only within their issuing catalog. Records
/// predating multiple providers were always Bangumi records.
typedef MetadataIdentity = ({String provider, int id});

String metadataProvider(Map<String, dynamic> data) =>
    switch (data['provider']) {
      null => 'bangumi',
      final String name => name.trim(),
      _ => '',
    };

MetadataIdentity? metadataIdentity(Map<String, dynamic>? data) {
  if (data == null || data['id'] is! int) return null;
  final id = data['id'] as int;
  final provider = metadataProvider(data);
  return id > 0 && provider.isNotEmpty ? (provider: provider, id: id) : null;
}

int? bangumiSubjectId(Map<String, dynamic>? data) =>
    switch (metadataIdentity(data)) {
      (provider: 'bangumi', id: final id) => id,
      _ => null,
    };

String? japaneseCoverIsbn(Map<String, dynamic> data) {
  final value = data['isbn'];
  return metadataProvider(data) == 'ja_wikipedia' &&
          value is String &&
          RegExp(r'^97[89]4[0-9]{9}$').hasMatch(value) &&
          validEditorialIsbn(value)
      ? value
      : null;
}
