import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'cp932_table.dart';

/// A page label only. Never use a guessed name for resource access, duplicate
/// detection, persisted page identity or re-exporting the original archive.
String? zipPageName(Uint8List bytes, Uint8List extra) {
  // The Unicode Path field is authoritative only for the original filename.
  final data = ByteData.sublistView(extra);
  int? crc;
  for (var i = 0; i + 4 <= extra.length;) {
    final tag = data.getUint16(i, Endian.little);
    final length = data.getUint16(i + 2, Endian.little);
    i += 4;
    final end = i + length;
    if (end > extra.length) break;
    if (tag == 0x7075 &&
        length > 5 &&
        extra[i] == 1 &&
        data.getUint32(i + 1, Endian.little) == (crc ??= getCrc32(bytes))) {
      try {
        final name = utf8.decode(Uint8List.sublistView(extra, i + 5, end));
        if (name.isNotEmpty && !name.contains('\u0000')) return name;
      } on FormatException {
        // Malformed optional fields must not make a readable archive fail.
      }
    }
    i = end;
  }
  if (bytes.every((b) => b < 0x80)) return null;
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _windowsJapaneseName(bytes);
  }
}

// No encoding flag and no valid Unicode hint. Require valid CP932 throughout,
// plus explicit Japanese text or a numbered page marker. Avoid guessing from
// an isolated accented Latin character or invalid sequences.
String? _windowsJapaneseName(Uint8List bytes) {
  final name = StringBuffer();
  var strong = false;
  for (var i = 0; i < bytes.length; i++) {
    final first = bytes[i];
    if (first < 0x80) {
      name.writeCharCode(first);
    } else if (first >= 0xa1 && first <= 0xdf) {
      name.writeCharCode(first - 0xa1 + 0xff61);
    } else {
      final lead = first >= 0x81 && first <= 0x9f
          ? first - 0x81
          : first >= 0xe0 && first <= 0xfc
          ? 31 + first - 0xe0
          : -1;
      if (lead < 0 || ++i >= bytes.length) return null;
      final second = bytes[i];
      if (second < 0x40 || second > 0xfc || second == 0x7f) return null;
      final trail = second - (second < 0x7f ? 0x40 : 0x41);
      final code = cp932Pairs.codeUnitAt(188 * lead + trail);
      if (code == 0xfffd) return null;
      if ((code >= 0x3041 && code <= 0x3096) ||
          (code >= 0x30a1 && code <= 0x30fa) ||
          (code >= 0xff10 && code <= 0xff19)) {
        strong = true;
      }
      name.writeCharCode(code);
    }
  }
  final decoded = name.toString();
  return strong || _pageMarker.hasMatch(decoded) ? decoded : null;
}

final _pageMarker = RegExp(r'第[0-9]+|[0-9]+頁|表紙|裏表紙|目次|漫画'); // l10n-ignore
