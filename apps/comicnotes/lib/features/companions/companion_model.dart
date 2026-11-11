import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:crypto/crypto.dart';

const companionSuffix = '.manjian.json';
const companionMaxBytes = 8 * 1024 * 1024;
const companionMaxRevisions = 64;
const companionBundleMaxBytes = 32 * 1024 * 1024;
final _sha = RegExp(r'^[a-f0-9]{64}$');

/// Canonical JSON is a checksum, not a signature or a grant of authority.
String companionCanonical(Object? value) {
  Object? sorted(Object? v) {
    if (v is Map) {
      if (v.keys.any((key) => key is! String)) {
        throw const FormatException('资料对象的键必须为文字。');
      }
      final keys = v.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: sorted(v[key])};
    }
    if (v is List) return v.map(sorted).toList();
    return v;
  }

  return jsonEncode(sorted(value));
}

String companionDigest(Object? value) =>
    sha256.convert(utf8.encode(companionCanonical(value))).toString();

Map<String, Object?> _object(Object? value, Set<String> keys) {
  if (value is! Map || value.keys.any((key) => !keys.contains(key))) {
    throw const FormatException('外挂资料包含未知结构；已保留原文件。');
  }
  return Map<String, Object?>.from(value);
}

String _text(Object? value, {int limit = 2048}) {
  if (value is! String ||
      value.isEmpty ||
      value.length > limit ||
      value.contains('\u0000')) {
    throw const FormatException('外挂资料文字无效。');
  }
  return value;
}

String _digest(Object? value) {
  final text = _text(value, limit: 64);
  if (!_sha.hasMatch(text)) throw const FormatException('外挂资料摘要无效。');
  return text;
}

/// Portable page evidence. Internal UUIDs and physical ZIP offsets are not
/// needed to recover chapters in a new library. Duplicate entries use index.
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

final class CompanionIdentity {
  CompanionIdentity({
    required this.format,
    required this.fingerprint,
    required this.pageCount,
    required this.pageMapDigest,
    required this.fileSha256,
    this.pageContentDigest,
  }) {
    if (!const {'cbz', 'epub', 'pdf', 'mobi'}.contains(format) ||
        fingerprint.isEmpty ||
        fingerprint.length > 512 ||
        fingerprint.contains('\u0000') ||
        pageCount < 1 ||
        pageCount > 1000000 ||
        !_sha.hasMatch(pageMapDigest) ||
        !_sha.hasMatch(fileSha256) ||
        (pageContentDigest != null && !_sha.hasMatch(pageContentDigest!))) {
      throw const FormatException('漫画内容身份证据不完整。');
    }
  }

  final String format, fingerprint, pageMapDigest, fileSha256;
  final int pageCount;
  final String? pageContentDigest;

  /// The indexed fingerprint is only a filter. Full byte equality, or both
  /// CBZ page-content equality AND identical page mapping, is required.
  bool sameContent(CompanionIdentity other) {
    if (format != other.format ||
        fingerprint != other.fingerprint ||
        pageCount != other.pageCount ||
        pageMapDigest != other.pageMapDigest) {
      return false;
    }
    return fileSha256 == other.fileSha256 ||
        (format == 'cbz' &&
            pageContentDigest != null &&
            pageContentDigest == other.pageContentDigest);
  }

  Map<String, Object?> toJson() => {
    'format': format,
    'fingerprint': fingerprint,
    'pageCount': pageCount,
    'pageMapDigest': pageMapDigest,
    'fileSha256': fileSha256,
    if (pageContentDigest != null) 'pageContentDigest': pageContentDigest,
  };

  factory CompanionIdentity.fromJson(Object? value) {
    final raw = _object(value, {
      'format',
      'fingerprint',
      'pageCount',
      'pageMapDigest',
      'fileSha256',
      'pageContentDigest',
    });
    if (raw['pageCount'] is! int) {
      throw const FormatException('外挂资料缺少有效页数。');
    }
    return CompanionIdentity(
      format: _text(raw['format']),
      fingerprint: _text(raw['fingerprint']),
      pageCount: raw['pageCount'] as int,
      pageMapDigest: _digest(raw['pageMapDigest']),
      fileSha256: _digest(raw['fileSha256']),
      pageContentDigest: raw['pageContentDigest'] == null
          ? null
          : _digest(raw['pageContentDigest']),
    );
  }
}

/// Public editorial snapshot only: no notes, ratings, progress, accounts,
/// absolute paths, access tokens, sync clocks or executable instructions.
final class ManjianCompanion {
  ManjianCompanion._(
    this.identity,
    this.documentHint,
    this.content,
    this.parents,
    this.revision,
  );

  factory ManjianCompanion.create({
    required CompanionIdentity identity,
    required String documentHint,
    required EditorialContent content,
    Iterable<String> parents = const [],
  }) {
    _text(documentHint, limit: 128);
    final ancestry = parents.toSet().toList()..sort();
    if (ancestry.length > companionMaxRevisions ||
        ancestry.any((v) => !_sha.hasMatch(v))) {
      throw const FormatException('外挂资料修订关系无效。');
    }
    final portable = _portableContent(content, identity.pageCount);
    final data = _payload(identity, documentHint, portable, ancestry);
    final result = ManjianCompanion._(
      identity,
      documentHint,
      portable,
      List.unmodifiable(ancestry),
      companionDigest(data),
    );
    if (utf8.encode(result.encode()).length > companionMaxBytes) {
      throw const FormatException('外挂资料超过 8 MiB。');
    }
    return result;
  }

  final CompanionIdentity identity;

  /// Only a hint. Never reuse an ID or import a causal clock from this value.
  final String documentHint;
  final EditorialContent content;
  final List<String> parents;
  final String revision;
  String get dataDigest => companionDigest(content.toJson());

  static Map<String, Object?> _payload(
    CompanionIdentity identity,
    String hint,
    EditorialContent content,
    List<String> parents,
  ) => {
    'schema': 'manjian-sidecar',
    'version': 1,
    'documentHint': hint,
    'identity': identity.toJson(),
    'content': content.toJson(),
    'parents': parents,
  };

  String encode() => companionCanonical({
    ..._payload(identity, documentHint, content, parents),
    'revision': revision,
  });

  factory ManjianCompanion.decode(String text) {
    if (utf8.encode(text).length > companionMaxBytes) {
      throw const FormatException('外挂资料超过 8 MiB。');
    }
    final raw = _object(jsonDecode(text), {
      'schema',
      'version',
      'documentHint',
      'identity',
      'content',
      'parents',
      'revision',
    });
    if (raw['schema'] != 'manjian-sidecar' || raw['version'] != 1) {
      throw const FormatException('外挂资料版本不受支持，未覆盖或降级写入。');
    }
    final identity = CompanionIdentity.fromJson(raw['identity']);
    final hint = _text(raw['documentHint'], limit: 128);
    if (raw['parents'] is! List ||
        (raw['parents'] as List).length > companionMaxRevisions) {
      throw const FormatException('外挂资料修订关系无效。');
    }
    final parents = (raw['parents'] as List).map(_digest).toList();
    if (parents.toSet().length != parents.length) {
      throw const FormatException('外挂资料父修订重复。');
    }
    // Verify the exact supported data; do not discard unknown future fields.
    final contentRaw = _object(raw['content'], {
      'overridesChapters',
      'chapters',
      'metadata',
      'provenance',
    });
    if (contentRaw['chapters'] is! List ||
        (contentRaw['chapters'] as List).length > maximumEditorialChapters) {
      throw const FormatException('外挂目录无效。');
    }
    for (final chapter in contentRaw['chapters'] as List) {
      _object(chapter, {
        'id',
        'title',
        'page',
        'resource',
        'number',
        'parent',
        'source',
        'evidence',
      });
    }
    final content = EditorialContent.fromJson(contentRaw);
    final revision = _digest(raw['revision']);
    final payload = Map<String, Object?>.from(raw)..remove('revision');
    if (companionDigest(payload) != revision || parents.contains(revision)) {
      throw const FormatException('外挂资料摘要或修订关系校验失败。');
    }
    final portable = _portableContent(content, identity.pageCount);
    if (companionCanonical(portable.toJson()) !=
        companionCanonical(contentRaw)) {
      throw const FormatException('外挂资料不是可移植的章节快照。');
    }
    return ManjianCompanion._(
      identity,
      hint,
      portable,
      List.unmodifiable(parents),
      revision,
    );
  }

  /// Resolve page UUIDs only after content verification. Do not trust IDs
  /// created by another library or carry an old page UUID into a new one.
  EditorialContent forPages(List<DocumentPage> pages) {
    if (pages.length != identity.pageCount ||
        companionDigest(companionPageMap(pages)) != identity.pageMapDigest) {
      throw StateError('页面映射不符，未采用旧目录。');
    }
    return content.copyWith(
      chapters: [
        for (final chapter in content.chapters)
          chapter.copyWith(
            pageId: pages[chapter.pageIndex].id.value,
            resource: pages[chapter.pageIndex].sourceName,
          ),
      ],
    );
  }
}

EditorialContent _portableContent(EditorialContent content, int count) {
  if (content.chapters.any((c) => c.pageIndex < 0 || c.pageIndex >= count)) {
    throw const FormatException('外挂目录页码越界。');
  }
  return content.copyWith(
    chapters: [
      for (final c in content.chapters)
        EditorialChapter(
          id: c.id,
          title: c.title,
          pageIndex: c.pageIndex,
          resource: c.resource,
          number: c.number,
          parentId: c.parentId,
          source: c.source,
          evidence: c.evidence,
        ),
    ],
  );
}

String companionRevisionName(String bookName, String revision) {
  if (!_sha.hasMatch(revision)) throw ArgumentError('Invalid revision');
  return '$bookName.manjian.$revision.json';
}

bool isCompanionName(String name, String bookName) =>
    name == '$bookName$companionSuffix' ||
    RegExp(
      '^${RegExp.escape(bookName)}\\.manjian\\.[a-f0-9]{64}\\.json\$',
    ).hasMatch(name);

/// An immutable revision set is safe even without server compare-and-swap.
/// Children supersede parents; wall-clock timestamps never pick a winner.
final class CompanionBundle {
  CompanionBundle(
    Iterable<ManjianCompanion> records, {
    Map<String, String> names = const {},
  }) : records = List.unmodifiable(records),
       names = Map.unmodifiable(names) {
    if (this.records.length > companionMaxRevisions) {
      throw StateError('外挂修订过多，请先人工整理；不会忽略较旧文件后覆盖。');
    }
    final unique = <String, ManjianCompanion>{};
    for (final record in this.records) {
      final previous = unique[record.revision];
      if (previous != null && previous.encode() != record.encode()) {
        throw StateError('同一外挂修订有不同内容。');
      }
      unique[record.revision] = record;
    }
    final parents = {for (final r in unique.values) ...r.parents};
    heads = List.unmodifiable(
      unique.values.where((r) => !parents.contains(r.revision)),
    );
    if (unique.isNotEmpty && heads.isEmpty) {
      throw StateError('外挂资料修订存在循环。');
    }
  }
  final List<ManjianCompanion> records;
  final Map<String, String> names;
  late final List<ManjianCompanion> heads;
  Set<String> get headIds => heads.map((r) => r.revision).toSet();
  bool get hasConflicts => heads.length > 1;

  void verify(CompanionIdentity current) {
    if (records.any((r) => !r.identity.sameContent(current))) {
      throw StateError('同目录外挂资料对应不同漫画内容，已停止自动处理。');
    }
  }
}
