import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'comic_document.dart';

const _tags = {
  'title': 503,
  'author': 100,
  'publisher': 101,
  'description': 103,
};
const _maxRecord = 16 * 1024 * 1024;
const _blockSize = 1024 * 1024;

Never _unsupported() =>
    throw ComicDocumentException(tr('仅支持带 EXTH 资料的未加密单版本 MOBI 6 或 AZW3 文件。'));
Never _invalid() =>
    throw ComicDocumentException(tr('Kindle 文件的记录表、标题或 EXTH 资料不完整，无法安全另存。'));
Never _changed() =>
    throw ComicDocumentException(tr('Kindle 原件已变化或副本核对失败，请重新选择原文件。'));
Never _badText() =>
    throw ComicDocumentException(tr('Kindle 资料必须非空，且能用原文件的字符编码完整保存。'));

/// Reads the editable EXTH values and full-file digest in one bounded pass.
Future<Map<String, String>> readKindleMetadata(String path) async {
  if (!{'.mobi', '.azw3'}.contains(p.extension(path).toLowerCase()))
    _unsupported();
  final result = await _inspect(File(path));
  return {...result.metadata, 'sha256': result.digest};
}

/// Changes only the PalmDB record offsets, EXTH fields and full title. Record
/// numbers, attributes, unique IDs, text, index and image records stay intact.
Future<void> writeKindleMetadataCopy(
  String sourcePath,
  String outputPath,
  Map<String, String> changes, {
  required String expectedDigest,
}) async {
  final extension = p.extension(sourcePath).toLowerCase();
  if (!{'.mobi', '.azw3'}.contains(extension) ||
      extension != p.extension(outputPath).toLowerCase())
    _unsupported();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedDigest)) _changed();
  if (changes.isEmpty || changes.keys.any((key) => !_tags.containsKey(key)))
    _badText();
  final patch = {for (final e in changes.entries) e.key: e.value.trim()};
  for (final value in patch.values) {
    if (value.isEmpty ||
        value.length > 65536 ||
        value.runes.any((r) => r < 32 && r != 9 && r != 10 && r != 13))
      _badText();
  }
  final output = File(outputPath);
  if (await FileSystemEntity.type(outputPath, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw ComicDocumentException(tr('目标位置已有同名文件，请选择新文件名。'));
  }
  final directory = await output.parent.createTemp('.manjian-kindle-');
  try {
    final staged = File(p.join(directory.path, 'copy$extension'));
    final sink = await staged.open(mode: FileMode.writeOnly);
    late final _Inspection source;
    try {
      source = await _inspect(
        File(sourcePath),
        patch: patch,
        destination: sink,
      );
      if (source.digest != expectedDigest) _changed();
      await sink.flush();
    } finally {
      await sink.close();
    }
    final copy = await _inspect(staged);
    final expected = {...source.metadata, ...patch};
    if (copy.digest != source.plannedDigest ||
        copy.metadata.length != expected.length ||
        expected.entries.any((e) => copy.metadata[e.key] != e.value))
      _changed();
    // Reserve after verification. Another export choosing the same destination
    // during the streaming pass cannot replace an existing book.
    await output.create(exclusive: true);
    try {
      await staged.rename(outputPath);
    } catch (_) {
      await output.delete();
      rethrow;
    }
  } finally {
    await directory.delete(recursive: true);
  }
}

/// Optional metadata extraction for an already-opened MOBI 6 comic. Invalid
/// optional fields must not prevent the established image reader from opening.
ComicInfo? kindleComicInfo(Uint8List record) {
  try {
    final fields = _Record.parse(record, forCopy: false).metadata;
    if (fields.isEmpty) return null;
    return ComicInfo(
      title: fields['title'],
      writer: fields['author'],
      publisher: fields['publisher'],
      summary: fields['description'],
    );
  } on ComicDocumentException {
    return null;
  }
}

typedef _Inspection = ({
  Map<String, String> metadata,
  String digest,
  String? plannedDigest,
});

Future<_Inspection> _inspect(
  File file, {
  Map<String, String> patch = const {},
  RandomAccessFile? destination,
}) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
      FileSystemEntityType.file)
    _unsupported();
  final before = await file.stat();
  final input = await file.open();
  try {
    final length = await input.length();
    if (length < 94 || length > 0xffffffff) _invalid();
    final header = await _read(input, 78);
    final view = ByteData.sublistView(header);
    if (!_at(header, 60, 'BOOKMOBI') ||
        view.getUint32(52) != 0 ||
        view.getUint32(56) != 0 ||
        view.getUint32(72) != 0)
      _unsupported();
    final count = view.getUint16(76);
    if (count < 2 || 78 + 8 * count >= length) _invalid();
    final table = await _read(input, 8 * count);
    final offsets = ByteData.sublistView(table);
    final starts = [
      for (var i = 0; i < count; i++) offsets.getUint32(i * 8),
      length,
    ];
    final gapSize = starts.first - 78 - table.length;
    if (gapSize < 0 ||
        gapSize > _blockSize ||
        starts[1] - starts[0] > _maxRecord)
      _invalid();
    final boundaries = <int>[];
    for (var i = 0; i < count; i++) {
      final size = starts[i + 1] - starts[i];
      if (size <= 0) _invalid();
      if (i > 0 && size == 8) boundaries.add(starts[i]);
    }
    final gap = await _read(input, gapSize);
    final first = await _read(input, starts[1] - starts[0]);
    final record = _Record.parse(first, forCopy: true);
    if (record.textCount == 0 || record.textCount >= count) _invalid();
    final metadata = record.metadata;
    late Digest digest;
    Digest? planned;
    final original = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((values) => digest = values.single),
    );
    final generated = destination == null
        ? null
        : sha256.startChunkedConversion(
            ChunkedConversionSink.withCallback(
              (values) => planned = values.single,
            ),
          );
    for (final piece in [header, table, gap, first]) {
      original.add(piece);
    }
    if (destination != null) {
      final updated = record.replace(patch);
      final delta = updated.length - first.length;
      if (length + delta > 0xffffffff) _invalid();
      final newTable = Uint8List.fromList(table);
      final positions = ByteData.sublistView(newTable);
      for (var i = 1; i < count; i++) {
        positions.setUint32(i * 8, starts[i] + delta);
      }
      for (final piece in [header, newTable, gap, updated]) {
        generated!.add(piece);
        await destination.writeFrom(piece);
      }
    }
    // The source digest binds all bytes to the preview. The planned digest
    // independently binds the staged prefix to precisely that same tail.
    var position = starts[1], boundary = 0;
    while (position < length) {
      var end = (position + _blockSize).clamp(0, length);
      // Keep the entire eight-byte record in one chunk, including when
      // several potential boundary records occur in the same chunk.
      for (
        var i = boundary;
        i < boundaries.length && boundaries[i] < end;
        i++
      ) {
        if (boundaries[i] + 8 > end) {
          end = boundaries[i];
          break;
        }
      }
      final chunk = await _read(input, end - position);
      while (boundary < boundaries.length && boundaries[boundary] < end) {
        final offset = boundaries[boundary++] - position;
        if (_at(chunk, offset, 'BOUNDARY')) _unsupported();
      }
      original.add(chunk);
      generated?.add(chunk);
      if (destination != null) await destination.writeFrom(chunk);
      position = end;
    }
    original.close();
    generated?.close();
    final after = await file.stat();
    if (before.size != length ||
        after.size != length ||
        before.modified != after.modified ||
        before.changed != after.changed)
      _changed();
    return (
      metadata: metadata,
      digest: digest.toString(),
      plannedDigest: planned?.toString(),
    );
  } finally {
    await input.close();
  }
}

Future<Uint8List> _read(RandomAccessFile input, int size) async {
  final bytes = Uint8List(size);
  var read = 0;
  while (read < size) {
    final n = await input.readInto(bytes, read, size);
    if (n == 0) _invalid();
    read += n;
  }
  return bytes;
}

bool _at(Uint8List bytes, int start, String token) {
  if (start < 0 || start + token.length > bytes.length) return false;
  for (var i = 0; i < token.length; i++) {
    if (bytes[start + i] != token.codeUnitAt(i)) return false;
  }
  return true;
}

// In Windows-1252, 0x80..0x9f are not the corresponding Latin-1 controls.
const _cp1252 = '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ';

String _decode(Uint8List bytes, int encoding) {
  var end = bytes.length;
  while (end > 0 && bytes[end - 1] == 0) {
    end--;
  }
  if (end > 256 * 1024) _badText();
  bytes = Uint8List.sublistView(bytes, 0, end);
  try {
    final text = encoding == 65001
        ? utf8.decode(bytes)
        : String.fromCharCodes(
            bytes.map(
              (b) => b >= 128 && b < 160 ? _cp1252.codeUnitAt(b - 128) : b,
            ),
          );
    if (text.contains('\x00')) _badText();
    return text.trim();
  } on FormatException {
    _badText();
  }
}

Uint8List _encode(String value, int encoding) {
  if (encoding == 65001) return utf8.encode(value);
  final bytes = Uint8List(value.length);
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (c < 128 || (c >= 160 && c <= 255)) {
      bytes[i] = c;
    } else {
      final index = _cp1252.indexOf(value[i]);
      if (index < 0) _badText();
      bytes[i] = 128 + index;
    }
  }
  return bytes;
}

typedef _Entry = ({int tag, Uint8List data});

final class _Record {
  _Record(
    this.bytes,
    this.start,
    this.entries,
    this.title,
    this.encoding,
    this.textCount,
  );
  final Uint8List bytes, title;
  final int start, encoding, textCount;
  final List<_Entry> entries;

  factory _Record.parse(Uint8List bytes, {required bool forCopy}) {
    if (bytes.length < 132 ||
        bytes.length > _maxRecord ||
        !_at(bytes, 16, 'MOBI'))
      _invalid();
    final data = ByteData.sublistView(bytes);
    final start = 16 + data.getUint32(20);
    if (start < 132 || start > bytes.length) _invalid();
    final encoding = data.getUint32(28);
    final version = data.getUint32(36);
    if (!{1, 2, 17480}.contains(data.getUint16(0)) ||
        (encoding != 65001 && encoding != 1252) ||
        !{6, 8}.contains(version) ||
        data.getUint16(12) != 0)
      _unsupported();
    if (forCopy &&
        start >= 180 &&
        (!{0, 0xffffffff}.contains(data.getUint32(168)) ||
            data.getUint32(172) != 0 ||
            data.getUint32(176) != 0))
      _unsupported();
    final entries = <_Entry>[];
    var end = start;
    if (data.getUint32(128) & 0x40 != 0) {
      if (!_at(bytes, start, 'EXTH') || start + 12 > bytes.length) _invalid();
      end = start + data.getUint32(start + 4);
      final count = data.getUint32(start + 8);
      var pos = start + 12;
      if (end > bytes.length ||
          pos > end ||
          count > 65535 ||
          count > (end - pos) ~/ 8)
        _invalid();
      for (var i = 0; i < count; i++) {
        if (pos + 8 > end) _invalid();
        final tag = data.getUint32(pos);
        final size = data.getUint32(pos + 4);
        if (size < 8 || pos + size > end) _invalid();
        if (forCopy &&
            tag == 121 &&
            (size != 12 || !{0, 0xffffffff}.contains(data.getUint32(pos + 8))))
          _unsupported();
        entries.add((
          tag: tag,
          data: Uint8List.sublistView(bytes, pos + 8, pos + size),
        ));
        pos += size;
      }
      if (forCopy && !_padding(bytes, pos, end)) _invalid();
    } else if (forCopy) {
      _unsupported();
    }
    final offset = data.getUint32(84);
    final size = data.getUint32(88);
    final position = size == 0 ? end : offset;
    if (position < end || position + size > bytes.length) _invalid();
    if (forCopy &&
        (!_padding(bytes, end, position) ||
            !_padding(bytes, position + size, bytes.length)))
      _unsupported();
    return _Record(
      bytes,
      start,
      entries,
      Uint8List.sublistView(bytes, position, position + size),
      encoding,
      data.getUint16(8),
    );
  }

  static bool _padding(Uint8List bytes, int begin, int end) {
    for (var i = begin; i < end; i++) {
      if (bytes[i] != 0) return false;
    }
    return true;
  }

  Map<String, String> get metadata {
    final result = <String, String>{};
    for (final field in _tags.entries) {
      final values = entries
          .where((entry) => entry.tag == field.value)
          .map((entry) => _decode(entry.data, encoding))
          .where((v) => v.isNotEmpty);
      final value = field.key == 'author'
          ? values.join(' & ')
          : values.firstOrNull;
      if (value != null && value.isNotEmpty) result[field.key] = value;
    }
    if (!result.containsKey('title') && title.isNotEmpty) {
      final full = _decode(title, encoding);
      if (full.isNotEmpty) result['title'] = full;
    }
    return result;
  }

  Uint8List replace(Map<String, String> patch) {
    final replacement = {
      for (final entry in patch.entries)
        _tags[entry.key]!: _encode(entry.value, encoding),
    };
    final editedTags = replacement.keys.toSet();
    final newTitle = replacement[503] ?? title;
    final changed = <_Entry>[];
    for (final entry in entries) {
      if (!editedTags.contains(entry.tag)) {
        changed.add(entry);
      } else if (replacement.remove(entry.tag) case final value?) {
        changed.add((tag: entry.tag, data: value));
      }
    }
    changed.addAll(replacement.entries.map((e) => (tag: e.key, data: e.value)));
    final exthLength =
        12 +
        changed.fold<int>(0, (size, entry) => size + 8 + entry.data.length);
    final titleStart = (start + exthLength + 3) & ~3;
    final needed = (titleStart + newTitle.length + 3) & ~3;
    final size = needed > bytes.length ? needed : bytes.length;
    if (size > _maxRecord || changed.length > 65535) _invalid();
    final result = Uint8List(size)..setRange(0, start + 4, bytes);
    final data = ByteData.sublistView(result);
    data.setUint32(84, newTitle.isEmpty ? 0 : titleStart);
    data.setUint32(88, newTitle.length);
    data.setUint32(start + 4, exthLength);
    data.setUint32(start + 8, changed.length);
    var pos = start + 12;
    for (final entry in changed) {
      data.setUint32(pos, entry.tag);
      data.setUint32(pos + 4, 8 + entry.data.length);
      result.setRange(pos + 8, pos + 8 + entry.data.length, entry.data);
      pos += 8 + entry.data.length;
    }
    result.setRange(titleStart, titleStart + newTitle.length, newTitle);
    return result;
  }
}
