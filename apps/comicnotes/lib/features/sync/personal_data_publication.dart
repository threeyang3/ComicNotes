part of 'personal_data_sync_data.dart';

final class PersonalDataPublication {
  PersonalDataPublication._(
    Uint8List manifest, [
    Map<String, Uint8List> chunks = const {},
  ]) : manifest = manifest.asUnmodifiableView(),
       chunks = Map.unmodifiable(chunks);

  final Uint8List manifest;
  final Map<String, Uint8List> chunks;
  late final String digest = sha256.convert(manifest).toString();
}

final class VerifiedPersonalDataSnapshot {
  VerifiedPersonalDataSnapshot._(
    this.digest,
    Iterable<PersonalDataVersion> versions,
    this.bytes,
  ) : versions = List.unmodifiable(versions);

  final String digest;
  final List<PersonalDataVersion> versions;
  final int bytes;
}

typedef _PersonalDataChunk = ({String digest, int bytes, int records});

final class _PersonalDataPointer {
  const _PersonalDataPointer(this.chunks);

  static const maximumChunks = 16;
  static final digestPattern = RegExp(r'^[0-9a-f]{64}$');
  final List<_PersonalDataChunk> chunks;

  Map<String, Object?> toJson() => {
    'format': 'manjian-personal-data',
    'version': 2,
    'records': chunks.fold<int>(0, (sum, chunk) => sum + chunk.records),
    'chunks': [
      for (final chunk in chunks)
        {
          'sha256': chunk.digest,
          'bytes': chunk.bytes,
          'records': chunk.records,
        },
    ],
  };

  static _PersonalDataPointer fromJson(Map<String, Object?> raw) {
    if (raw case {
      'format': 'manjian-personal-data',
      'version': 2,
      'records': final int count,
      'chunks': final List<Object?> list,
    } when raw.length == 4 && list.isNotEmpty && count > 0) {
      if (list.length > maximumChunks ||
          count > SqlitePersonalDataStore.maximumRecords) {
        throw const PersonalDataCapacityException();
      }
      final chunks = <_PersonalDataChunk>[];
      final digests = <String>{};
      var bytesRead = 0;
      var records = 0;
      for (final entry in list) {
        if (entry
            case {
              'sha256': final String digest,
              'bytes': final int bytes,
              'records': final int size,
            }
            when entry.length == 3 &&
                digestPattern.hasMatch(digest) &&
                bytes >= 3 &&
                size > 0 &&
                digests.add(digest)) {
          if (bytes > WebDavSyncStorage.maximumManifestBytes ||
              size > SqlitePersonalDataStore.maximumRecords) {
            throw const PersonalDataCapacityException();
          }
          bytesRead += bytes;
          records += size;
          chunks.add((digest: digest, bytes: bytes, records: size));
        } else {
          throw const FormatException('无效的个人资料分块描述。');
        }
      }
      // Each array adds one comma per record (apart from the first)
      // and two delimiters. The tighter record-only quota is checked later.
      if (bytesRead >
          SqlitePersonalDataStore.maximumBytes +
              SqlitePersonalDataStore.maximumRecords +
              maximumChunks) {
        throw const PersonalDataCapacityException();
      }
      if (records == count) return _PersonalDataPointer(chunks);
    }
    throw const FormatException('无法识别个人资料分块清单。');
  }
}

PersonalDataPublication _encodePersonalData(List<PersonalDataVersion> rows) {
  const prefix = '{"format":"manjian-personal-data","records":';
  const suffix = ',"version":1}';
  final size = rows.fold<int>(0, (sum, row) => sum + row.byteCount);
  if (size > SqlitePersonalDataStore.maximumBytes ||
      rows.length > SqlitePersonalDataStore.maximumRecords) {
    throw const PersonalDataCapacityException();
  }
  if (prefix.length +
          suffix.length +
          size +
          2 +
          (rows.length - 1).clamp(0, rows.length) <=
      WebDavSyncStorage.maximumManifestBytes) {
    final result = '$prefix${_encodeRows(rows)}$suffix';
    return PersonalDataPublication._(utf8.encode(result));
  }

  // Bound each fresh transfer to 4 MiB. Whole-record boundaries ensure
  // UTF-8 and JSON validation can proceed one chunk at a time.
  const chunkLimit = 4 * 1024 * 1024;
  final chunks = <String, Uint8List>{};
  final descriptors = <_PersonalDataChunk>[];
  var begin = 0;
  var bytes = 2;
  void flush(int end) {
    final encoded = utf8.encode(_encodeRows(rows.getRange(begin, end)));
    final digest = sha256.convert(encoded).toString();
    if (chunks.containsKey(digest) ||
        chunks.length == _PersonalDataPointer.maximumChunks) {
      throw const PersonalDataCapacityException();
    }
    chunks[digest] = encoded.asUnmodifiableView();
    descriptors.add((
      digest: digest,
      bytes: encoded.length,
      records: end - begin,
    ));
    begin = end;
    bytes = 2;
  }

  for (var i = 0; i < rows.length; i++) {
    final length = rows[i].byteCount;
    if (bytes + length + 1 > chunkLimit) flush(i);
    bytes += length + (i == begin ? 0 : 1);
  }
  flush(rows.length);
  return PersonalDataPublication._(
    utf8.encode(
      personalDataCanonical(_PersonalDataPointer(descriptors).toJson()),
    ),
    chunks,
  );
}

String _encodeRows(Iterable<PersonalDataVersion> rows) {
  final result = StringBuffer('[');
  var first = true;
  for (final row in rows) {
    if (!first) result.write(',');
    first = false;
    result.write(personalDataCanonical(row.toJson()));
  }
  result.write(']');
  return result.toString();
}
