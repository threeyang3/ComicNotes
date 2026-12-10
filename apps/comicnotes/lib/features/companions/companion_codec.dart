import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

const companionSuffix = '.manjian.json';
const companionMaxBytes = 8 * 1024 * 1024;
const companionMaxRevisions = 64;
const companionBundleMaxBytes = 32 * 1024 * 1024;
final companionShaPattern = RegExp(r'^[a-f0-9]{64}$');

/// Canonical JSON is a checksum, not a signature or permission to change data.
String companionCanonical(Object? value) {
  Object? sorted(Object? current) {
    if (current is Map) {
      if (current.keys.any((key) => key is! String)) {
        throw FormatException(tr('资料对象的键必须为文字。'));
      }
      final keys = current.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: sorted(current[key])};
    }
    if (current is List) return current.map(sorted).toList();
    return current;
  }

  return jsonEncode(sorted(value));
}

String companionDigest(Object? value) =>
    sha256.convert(utf8.encode(companionCanonical(value))).toString();

Map<String, Object?> companionObject(Object? value, Set<String> keys) {
  if (value is! Map || value.keys.any((key) => !keys.contains(key))) {
    throw FormatException(tr('外挂资料包含未知结构；已保留原文件。'));
  }
  return Map<String, Object?>.from(value);
}

String companionText(Object? value, {int limit = 2048}) {
  if (value is! String ||
      value.isEmpty ||
      value.length > limit ||
      value.contains('\u0000')) {
    throw FormatException(tr('外挂资料文字无效。'));
  }
  return value;
}

String companionHash(Object? value) {
  final text = companionText(value, limit: 64);
  if (!companionShaPattern.hasMatch(text)) {
    throw FormatException(tr('外挂资料摘要无效。'));
  }
  return text;
}

/// Page UUIDs and physical ZIP offsets are deliberately not portable evidence.
List<Object?> companionPageMap(List<DocumentPage> pages) => [
  for (final page in pages)
    [
      page.pageIndex,
      page.sourceName,
      page.locator.entryName,
      page.locator.uncompressedSize,
      page.locator.crc32,
    ],
];
