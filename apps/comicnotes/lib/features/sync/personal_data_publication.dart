part of 'personal_data_sync_data.dart';

typedef PreparedPersonalDataPublication = ({
  Uint8List manifest,
  String digest,
  Map<String, Uint8List> objects,
  Set<String> references,
});

final class PersonalDataPublication {
  PersonalDataPublication._inline(Uint8List manifest)
    : _inline = manifest.asUnmodifiableView(),
      _chunks = const {};

  PersonalDataPublication._chunked(this._chunks) : _inline = null;

  final Uint8List? _inline;
  late final String _inlineDigest = sha256.convert(_inline!).toString();
  final Map<String, ({Uint8List bytes, int records})> _chunks;

  /// An object can stay in the next head or retire. Even if its content returns
  /// later, a retired object name is never put back into a head.
  PreparedPersonalDataPublication forDevice(
    String device, {
    VerifiedPersonalDataSnapshot? previous,
  }) {
    if (_inline case final manifest?) {
      return (
        manifest: manifest,
        digest: _inlineDigest,
        objects: const {},
        references: const {},
      );
    }

    final previousHead = previous?._pointer;
    final reusable = <String, String>{
      if (previousHead?.device == device)
        for (final chunk in previousHead!.chunks) chunk.digest: chunk.objectId!,
    };
    final objects = <String, Uint8List>{};
    final references = <String>{};
    final descriptors = <_PersonalDataChunk>[];
    for (final MapEntry(key: digest, value: chunk) in _chunks.entries) {
      final String objectId;
      if (reusable[digest] case final current?) {
        objectId = current;
      } else {
        objectId = '${generateUuidV4()}-$digest';
        objects[objectId] = chunk.bytes;
      }
      references.add(objectId);
      descriptors.add((
        digest: digest,
        bytes: chunk.bytes.length,
        records: chunk.records,
        objectId: objectId,
      ));
    }
    final manifest = utf8.encode(
      personalDataCanonical(_PersonalDataPointer(device, descriptors).toJson()),
    );
    return (
      manifest: manifest.asUnmodifiableView(),
      digest: sha256.convert(manifest).toString(),
      objects: Map.unmodifiable(objects),
      references: Set.unmodifiable(references),
    );
  }
}

final class VerifiedPersonalDataSnapshot {
  VerifiedPersonalDataSnapshot._({
    required this.digest,
    required this.contentDigest,
    required this.versions,
    required this.bytes,
    required this.manifestBytes,
    required _PersonalDataPointer? pointer,
  }) : _pointer = pointer;

  final String digest;
  final String contentDigest;
  final List<PersonalDataVersion> versions;
  final int bytes;
  final int manifestBytes;
  final _PersonalDataPointer? _pointer;

  Set<String> get objectReferences => {
    for (final chunk in _pointer?.chunks ?? const <_PersonalDataChunk>[])
      ?chunk.objectId,
  };
}

typedef _PersonalDataChunk = ({
  String digest,
  int bytes,
  int records,
  String? objectId,
});

final class _PersonalDataPointer {
  const _PersonalDataPointer(this.device, this.chunks);

  static const maximumChunks = 32;
  static final digestPattern = RegExp(r'^[0-9a-f]{64}$');

  // V2 pointers have no device-owned objects.
  final String? device;
  final List<_PersonalDataChunk> chunks;

  String get contentDigest => sha256
      .convert(utf8.encode(chunks.map((chunk) => chunk.digest).join()))
      .toString();

  Map<String, Object?> toJson() => {
    'format': 'manjian-personal-data',
    'version': 3,
    'device': device,
    'records': chunks.fold<int>(0, (sum, chunk) => sum + chunk.records),
    'chunks': [
      for (final chunk in chunks)
        {
          'sha256': chunk.digest,
          'bytes': chunk.bytes,
          'records': chunk.records,
          'object': chunk.objectId,
        },
    ],
  };

  static _PersonalDataPointer fromJson(
    Map<String, Object?> raw, {
    required String? device,
  }) {
    final version = raw['version'];
    final owned = version == 3;
    if (raw
        case {
          'format': 'manjian-personal-data',
          'records': final int count,
          'chunks': final List<Object?> list,
        }
        when list.isNotEmpty &&
            count > 0 &&
            (owned
                ? raw.length == 5 && device != null && raw['device'] == device
                : version == 2 && raw.length == 4)) {
      final limit = owned ? maximumChunks : 16;
      if (list.length > limit ||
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
            when digestPattern.hasMatch(digest) &&
                bytes >= 3 &&
                size > 0 &&
                digests.add(digest)) {
          if (bytes > WebDavSyncStorage.maximumManifestBytes ||
              size > SqlitePersonalDataStore.maximumRecords) {
            throw const PersonalDataCapacityException();
          }
          final object = entry['object'];
          if (owned
              ? entry.length != 4 ||
                    object is! String ||
                    !WebDavSyncStorage.isPersonalDataObjectId(object) ||
                    !object.endsWith(digest)
              : entry.length != 3) {
            throw const FormatException('无效的个人资料分块路径。');
          }
          bytesRead += bytes;
          records += size;
          chunks.add((
            digest: digest,
            bytes: bytes,
            records: size,
            objectId: owned ? object as String : null,
          ));
        } else {
          throw const FormatException('无效的个人资料分块描述。');
        }
      }
      // Each array adds one comma per record (apart from the first)
      // and two delimiters. The tighter record-only quota is checked later.
      if (bytesRead >
          SqlitePersonalDataStore.maximumBytes +
              SqlitePersonalDataStore.maximumRecords +
              limit) {
        throw const PersonalDataCapacityException();
      }
      if (records == count) {
        return _PersonalDataPointer(owned ? device : null, chunks);
      }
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
    return PersonalDataPublication._inline(utf8.encode(result));
  }

  // Isolate frequent duration edits in stable buckets, so changes to the
  // clock or value cannot move a session into a different bucket.
  final buckets = List.generate(17, (_) => <PersonalDataVersion>[]);
  for (final row in rows) {
    final bucket = row.kind == 'reading-time'
        ? 1 + (sha256.convert(utf8.encode(row.id)).bytes.first & 15)
        : 0;
    buckets[bucket].add(row);
  }
  const chunkLimit = 4 * 1024 * 1024;
  final chunks = <String, ({Uint8List bytes, int records})>{};
  for (final bucket in buckets) {
    var begin = 0;
    var bytes = 2;
    void flush(int end) {
      if (begin == end) return;
      final encoded = utf8.encode(_encodeRows(bucket.getRange(begin, end)));
      final digest = sha256.convert(encoded).toString();
      if (chunks.containsKey(digest) ||
          chunks.length == _PersonalDataPointer.maximumChunks) {
        throw const PersonalDataCapacityException();
      }
      chunks[digest] = (
        bytes: encoded.asUnmodifiableView(),
        records: end - begin,
      );
      begin = end;
      bytes = 2;
    }

    for (var i = 0; i < bucket.length; i++) {
      final length = bucket[i].byteCount;
      if (bytes + length + 1 > chunkLimit) flush(i);
      bytes += length + (i == begin ? 0 : 1);
    }
    flush(bucket.length);
  }
  return PersonalDataPublication._chunked(chunks);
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
