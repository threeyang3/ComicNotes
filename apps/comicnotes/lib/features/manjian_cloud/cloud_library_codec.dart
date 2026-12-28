part of 'cloud_library.dart';

// Each fragment is one standard gzip member. Concatenating them produces a
// single V2 JSON document for the existing gzip reader. No book contents,
// credentials or uncompressed catalog need to be kept in the checkpoint.
final class _Chunk {
  const _Chunk(this.bytes, this.size);
  final Uint8List bytes;
  final int size;

  factory _Chunk.text(String text, {String prefix = ''}) {
    final sink = _GzipChunk();
    if (prefix.isNotEmpty) sink.add(utf8.encode(prefix));
    final input = utf8.encoder.startChunkedConversion(sink);
    // The chunked UTF-8 converter carries a split surrogate to the next slice.
    const size = 64 * 1024;
    for (var start = 0; start < text.length; start += size) {
      input.addSlice(text, start, (start + size).clamp(0, text.length), false);
    }
    input.close();
    return sink.finish();
  }

  factory _Chunk.join(Iterable<_Chunk> parts) {
    final bytes = BytesBuilder(copy: false);
    var size = 0;
    for (final part in parts) {
      size += part.size;
      if (size > _maxBytes) {
        throw _capacity;
      }
      bytes.add(part.bytes);
    }
    return _Chunk(bytes.takeBytes(), size);
  }
}

/// Keep only the compressed output. A JSON encoder may close its own sink
/// before the final field of this gzip member has been written.
final class _GzipChunk implements Sink<List<int>> {
  int _size = 0;
  late Uint8List _bytes;
  late final _encoder = gzip.encoder.startChunkedConversion(
    ByteConversionSink.withCallback(
      (bytes) => _bytes = Uint8List.fromList(bytes),
    ),
  );

  @override
  void add(List<int> bytes) {
    _size += bytes.length;
    _encoder.add(bytes);
  }

  @override
  void close() {}

  _Chunk finish() {
    _encoder.close();
    if (_size > _maxBytes) throw _capacity;
    return _Chunk(_bytes, _size);
  }
}

const _sections = [
  'history',
  'personal',
  'reading',
  'notes',
  'settings',
  'web',
];
const _snapshotKeys = [
  'version',
  'books',
  'removed',
  'organization',
  'remarks',
  'extras',
  'opds',
  ..._sections,
];

typedef _Frame = ({
  Map<String, _Chunk> sections,
  String payload,
  String? prefixDigest,
  String? legacyDigest,
});
typedef _Encoded = ({_Frame frame, LibraryPatch? splice});

LibraryPatch? _splice(String previous, String next) {
  final common = previous.length < next.length ? previous.length : next.length;
  var start = 0;
  while (start < common &&
      previous.codeUnitAt(start) == next.codeUnitAt(start)) {
    start++;
  }
  var suffix = 0;
  while (suffix < common - start &&
      previous.codeUnitAt(previous.length - 1 - suffix) ==
          next.codeUnitAt(next.length - 1 - suffix)) {
    suffix++;
  }
  // A tiny difference must still save the cost of the patch envelope.
  if (start + suffix <= 192) return null;
  return (
    start: start,
    end: previous.length - suffix,
    replacement: next.substring(start, next.length - suffix),
    digest: sha256.convert(utf8.encode(next)).toString(),
  );
}

String _fragment(String key, Object? value) {
  if (key == 'pages') {
    return (value as List).isEmpty ? '}' : ',"pages":${jsonEncode(value)}}';
  }
  return ',"$key":${jsonEncode(value)}${key == 'web' ? '}' : ''}';
}

Future<_Encoded> _encodeChanges(
  ({
    _Chunk prefix,
    String? prefixDigest,
    String? legacyDigest,
    bool compareLegacy,
    Map<String, _Chunk> previous,
    _Json changes,
    String peer,
    bool canPatch,
  })
  input,
) async {
  final sections = {...input.previous};
  for (final MapEntry(key: key, value: value) in input.changes.entries) {
    if (key == 'opds') OpdsSync.validate(value, account: true);
    sections[key] = _Chunk.text(_fragment(key, value));
  }
  final combined = _Chunk.join([
    input.prefix,
    sections['pages']!,
    ?sections['opds'],
    for (final key in _sections) sections[key]!,
  ]);
  const limit = 3 * 1024 * 1024;
  final compact = combined.bytes.length > limit;
  final value = compact ? null : base64Encode(combined.bytes);
  // An equivalent V2 snapshot from a single-member writer needs no upload.
  // Only advertise a reusable prefix if the peer actually has our members.
  // A byte-identical frame needs no second JSON encoding or full-payload
  // digest. Defer normalizing older writers until the actual bytes differ.
  var digestOfLegacy = input.legacyDigest;
  if (input.compareLegacy && value != input.peer) {
    final raw = await _inflate(base64Decode(input.peer));
    final canonical = jsonEncode({
      for (final k in _snapshotKeys)
        if (raw.containsKey(k)) k: raw[k],
    });
    digestOfLegacy = sha256.convert(utf8.encode(canonical)).toString();
  }
  final plain = compact || (digestOfLegacy != null && value != input.peer)
      ? gzip.decode(combined.bytes)
      : null;
  final legacy =
      digestOfLegacy != null &&
      plain != null &&
      sha256.convert(plain).toString() == digestOfLegacy;
  // Near the size limit, a single gzip stream can still fit even if the
  // individual members would not. It cannot serve as a split download base.
  final payload = legacy
      ? input.peer
      : value ?? base64Encode(gzip.encode(plain!));
  if (payload.length > 4194304) throw _capacity;
  final digest = legacy || compact
      ? null
      : input.prefixDigest ??
            sha256
                .convert(
                  utf8.encode(
                    payload.substring(0, input.prefix.bytes.length ~/ 3 * 4),
                  ),
                )
                .toString();
  return (
    frame: (
      sections: sections,
      payload: payload,
      prefixDigest: digest,
      legacyDigest: legacy ? digestOfLegacy : null,
    ),
    splice: input.canPatch && input.peer.isNotEmpty && input.peer != payload
        ? _splice(input.peer, payload)
        : null,
  );
}

Future<String> _inflateText(
  Uint8List compressed, {
  int prefixSize = 0,
  String opening = '',
}) async {
  var length = prefixSize;
  // A peer can concatenate independent gzip members at any byte offset.
  // Feed them as one input and bound the decoder's output before UTF-8.
  final stream = Stream<List<int>>.value(compressed)
      .transform(gzip.decoder)
      .map((part) {
        length += part.length;
        if (length > _maxBytes) throw _capacity;
        return part;
      });
  // Count uncompressed bytes before decoding, even across UTF-8 boundaries.
  Stream<List<int>> document() async* {
    if (opening.isNotEmpty) yield utf8.encode(opening);
    yield* stream;
  }

  return document().transform(utf8.decoder).join();
}

Future<_Json> _inflate(
  Uint8List compressed, {
  int prefixSize = 0,
  String opening = '',
}) async =>
    jsonDecode(
          await _inflateText(
            compressed,
            prefixSize: prefixSize,
            opening: opening,
          ),
        )
        as _Json;

typedef _Incoming = ({
  _Json raw,
  List<LibraryEntry>? books,
  Set<String>? changes,
  _StagedImport? staged,
  bool compareLegacy,
});

// Only read our own bounded, previously validated members here. Replaying
// the changed sections preserves the same merge policy as a full exchange.
_Json _cachedSections(Map<String, _Chunk> parts) {
  final result = <String, dynamic>{};
  for (final entry in parts.entries) {
    final fragment = utf8.decode(gzip.decode(entry.value.bytes));
    if (entry.key == 'pages') {
      result['extras'] = jsonDecode('{"base":true$fragment');
    } else {
      final end = entry.key == 'web' ? '' : '}';
      final section = jsonDecode('{"base":true$fragment$end') as _Json;
      result[entry.key] = section[entry.key];
    }
  }
  return result;
}

Future<_Incoming> _decodeIncoming(
  ({
    String payload,
    _Chunk? prefix,
    Map<String, _Chunk>? previous,
    _StageInput? stage,
  })
  input,
) async {
  if (input.payload.length > 4194304) throw _capacity;
  final bytes = base64Decode(input.payload);
  final prefix = input.prefix;
  if (prefix != null &&
      bytes.length > prefix.bytes.length &&
      listEquals(
        Uint8List.sublistView(bytes, 0, prefix.bytes.length),
        prefix.bytes,
      )) {
    // The already validated prefix ends inside extras, just before optional
    // page evidence. Reject extra fields, including replacement catalog keys.
    final delta = await _inflate(
      Uint8List.sublistView(bytes, prefix.bytes.length),
      prefixSize: prefix.size,
      opening: '{"extras":{"base":true',
    );
    final hasOpds = delta.containsKey('opds');
    final extra = delta['extras'];
    if (delta.length != _sections.length + (hasOpds ? 2 : 1) ||
        !_sections.every(delta.containsKey) ||
        extra is! _Json ||
        extra['base'] != true ||
        extra.keys.any((k) => k != 'base' && k != 'pages')) {
      throw const FormatException('Invalid library changes');
    }
    if (extra.containsKey('pages') && extra['pages'] is! List) {
      throw const FormatException('Invalid page proofs');
    }
    bool differs(String key, Object? value) =>
        _fragment(key, value) !=
        utf8.decode(gzip.decode(input.previous![key]!.bytes));
    // Importing a changed OPDS section may create document and collection
    // identities. Reuse the ordinary catalog only for an unchanged section.
    if (hasOpds != input.previous!.containsKey('opds') ||
        (hasOpds && differs('opds', delta['opds']))) {
      return _decodeFull(bytes, input.stage);
    }
    final changes = {
      for (final key in _sections)
        if (differs(key, delta[key])) key,
      if (differs('pages', extra['pages'] ?? const [])) ...[
        'notes',
        'personal',
      ],
    };
    return (
      raw: delta,
      books: null,
      compareLegacy: false,
      changes: changes,
      staged: null,
    );
  }
  return _decodeFull(bytes, input.stage);
}

Future<_Incoming> _decodeFull(Uint8List bytes, _StageInput? stage) async {
  final (data, entries) = await _readCatalog(bytes);
  final staged = _stageIncoming(stage, data, entries);
  return (
    raw: data,
    books: staged == null ? entries : const <LibraryEntry>[],
    compareLegacy: data['version'] == 2,
    changes: null,
    staged: staged,
  );
}

// Isolate the large source text from the subsequent SQL merge. A current
// V2 frame has three large arrays separated by fixed top-level fields.
// Decode them individually so book maps, revision heads and journal rows
// never have to coexist as full JSON trees. Older key orders stay supported.
Future<(_Json, List<LibraryEntry>)> _readCatalog(Uint8List bytes) async {
  final text = await _inflateText(bytes);
  const start = '{"version":2,"books":';
  const removed = '],"removed":';
  const org = '],"organization":';
  const remarks = '],"remarks":';
  const end = '],"extras":';
  if (text.length >= 256 * 1024 && text.startsWith('$start[')) {
    final a = text.indexOf(removed, start.length);
    final b = text.indexOf(org, a + removed.length);
    final c = text.indexOf(remarks, b + org.length);
    final d = text.indexOf(end, c + remarks.length);
    if (a >= 0 && b > a && c > b && d > c) {
      // Each slice must be a complete, valid JSON array. A nested object
      // matching a delimiter cannot truncate its enclosing array.
      final data =
          jsonDecode(
                '{"version":2${text.substring(a + 1, b + 1)}${text.substring(d + 1)}',
              )
              as _Json;
      if (data.containsKey('books') ||
          data.containsKey('organization') ||
          data.containsKey('remarks')) {
        throw const FormatException('Duplicate catalog section');
      }
      // A peer can place a section such as history between two arrays.
      // Only take the fast path when all other sections are accounted for.
      if (_sections.every(data.containsKey)) {
        final books = decodeLibraryJsonArray(
          text.substring(start.length, a + 1),
        ).map(decodeLibraryEntry).toList();
        data['organization'] = OrganizationSnapshot.fromJsonText(
          text.substring(b + org.length, c + 1),
        );
        data['remarks'] = OrganizationSnapshot.fromJsonText(
          text.substring(c + remarks.length, d + 1),
          remarks: true,
        );
        data['books'] = null;
        _validateCatalog(data);
        data.remove('books');
        return (data, books);
      }
    }
  }
  final data = jsonDecode(text) as _Json;
  _validateCatalog(data);
  data['organization'] = OrganizationSnapshot.fromJson(data['organization']);
  data['remarks'] = OrganizationSnapshot.fromJson(
    data['remarks'],
    remarks: true,
  );
  final entries = decodeLibraryEntries(data.remove('books'));
  return (data, entries);
}

void _validateCatalog(_Json data) {
  // Older V2 readers require exactly 12 fields and reject extra delta keys.
  // Keep the original envelope for empty catalogs and fail closed in older
  // apps as soon as there is an independently versioned OPDS section.
  final hasOpds = data.containsKey('opds');
  if (!((data['version'] == 1 && data.length == 11) ||
      (data['version'] == 2 &&
          data.length == (hasOpds ? 13 : 12) &&
          data['extras'] is _Json))) {
    throw const FormatException('Invalid library snapshot');
  }
  if (!_snapshotKeys.every(
    (k) =>
        k == 'opds' ||
        (k == 'extras' && data['version'] == 1) ||
        data.containsKey(k),
  )) {
    throw const FormatException('Missing snapshot section');
  }
  if (hasOpds) OpdsSync.validate(data['opds'], account: true);
}

_Scope _accountScope(
  AccountLibraryRows data,
  Set<String> hidden,
  Set<String> removed,
) {
  final all = data.books.toList();
  final blocked = {
    ...removed,
    for (final row in all)
      if (hidden.contains(row.series.id.value)) row.document.id.value,
  };
  final books = all
      .where((b) => !blocked.contains(b.document.id.value))
      .toList();
  return _Scope(
    books,
    {
      for (final id in data.series)
        if (!hidden.contains(id)) id,
    },
    {
      for (final row in books) row.publication.id.value,
      for (final (id, series) in data.unbound)
        if (!hidden.contains(series)) id,
    },
  );
}

typedef _CatalogPart = ({_Chunk chunk, _Scope scope});

_CatalogPart _encodeCatalog(
  ({
    String? path,
    String writer,
    AccountLibraryRows? rows,
    Set<String> hidden,
    Set<String> removed,
    _Namespace wire,
  })
  request,
) {
  final data =
      request.rows ??
      AccountLibraryRows.readFile(request.path!, request.writer);
  if (data == null) throw const CloudApiException('libraryConflict');
  final scope = _accountScope(data, request.hidden, request.removed);
  final wire = request.wire;
  // Sort references, never a second catalog of nested document/series maps.
  final books = scope.books;
  books.sort(
    (a, b) => _compare(
      wire.documents[a.document.id.value] ?? a.document.id.value,
      wire.publications[a.publication.id.value] ?? a.publication.id.value,
      wire.documents[b.document.id.value] ?? b.document.id.value,
      wire.publications[b.publication.id.value] ?? b.publication.id.value,
    ),
  );
  final removed = request.removed.toList()..sort();
  final sink = _GzipChunk()..add(utf8.encode('{"version":2,"books":'));
  JsonUtf8Encoder(
      null,
      (value) => _encodeBook(value as LibraryEntry, wire),
      64 * 1024,
    ).startChunkedConversion(sink)
    ..add(books)
    ..close();
  sink.add(utf8.encode(',"removed":${jsonEncode(removed)}'));
  return (scope: scope.compact(), chunk: sink.finish());
}

// An instance tear-off carries only detached values into the journal isolate.
final class _ProjectFields {
  _ProjectFields(this.scope, this.wire);
  final _Scope scope;
  final _Namespace wire;

  ({_Chunk chunk, Set<String> covers}) organization(
    OrganizationSnapshot snapshot,
  ) {
    final filtered = scope.fields(snapshot);
    final mapped = wire.fields(filtered).encodeJson();
    final keep = filtered.coverDigests.toSet();
    return (
      chunk: _Chunk.text(mapped, prefix: ',"organization":'),
      covers: keep,
    );
  }

  _Chunk remarks(OrganizationSnapshot snapshot) {
    final mapped = wire.fields(scope.fields(snapshot)).encodeJson();
    return _Chunk.text(mapped, prefix: ',"remarks":');
  }
}

_Chunk _extraPrefix(_Json extra) {
  final text = jsonEncode(extra);
  return _Chunk.text(',"extras":${text.substring(0, text.length - 1)}');
}
