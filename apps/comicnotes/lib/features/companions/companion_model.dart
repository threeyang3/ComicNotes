import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'companion_codec.dart';
import 'companion_identity.dart';

export 'companion_codec.dart';
export 'companion_identity.dart';

/// Public editorial snapshot only. Sampled evidence uses v2 so an older client
/// cannot mistake a sample digest for a whole-file SHA-256. V1 remains readable.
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
    companionText(documentHint, limit: 128);
    final ancestry = parents.toSet().toList()..sort();
    if (ancestry.length > companionMaxRevisions ||
        ancestry.any((value) => !companionShaPattern.hasMatch(value))) {
      throw FormatException(tr('外挂资料修订关系无效。'));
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
      throw FormatException(tr('外挂资料超过 8 MiB。'));
    }
    return result;
  }

  final CompanionIdentity identity;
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
    'version': identity.isSampled ? 2 : 1,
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
      throw FormatException(tr('外挂资料超过 8 MiB。'));
    }
    final raw = companionObject(jsonDecode(text), {
      'schema',
      'version',
      'documentHint',
      'identity',
      'content',
      'parents',
      'revision',
    });
    if (raw['schema'] != 'manjian-sidecar' ||
        !const {1, 2}.contains(raw['version'])) {
      throw FormatException(tr('外挂资料版本不受支持，未覆盖或降级写入。'));
    }
    final identity = CompanionIdentity.fromJson(raw['identity']);
    if ((raw['version'] == 2) != identity.isSampled) {
      throw FormatException(tr('外挂版本与核验证据类型不一致。'));
    }
    final hint = companionText(raw['documentHint'], limit: 128);
    if (raw['parents'] is! List ||
        (raw['parents'] as List).length > companionMaxRevisions) {
      throw FormatException(tr('外挂资料修订关系无效。'));
    }
    final parents = (raw['parents'] as List).map(companionHash).toList();
    if (parents.toSet().length != parents.length) {
      throw FormatException(tr('外挂资料父修订重复。'));
    }
    final contentRaw = companionObject(raw['content'], {
      'overridesChapters',
      'chapters',
      'metadata',
      'provenance',
    });
    if (contentRaw['chapters'] is! List ||
        (contentRaw['chapters'] as List).length > maximumEditorialChapters) {
      throw FormatException(tr('外挂目录无效。'));
    }
    for (final chapter in contentRaw['chapters'] as List) {
      companionObject(chapter, {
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
    final revision = companionHash(raw['revision']);
    final payload = Map<String, Object?>.from(raw)..remove('revision');
    if (companionDigest(payload) != revision || parents.contains(revision)) {
      throw FormatException(tr('外挂资料摘要或修订关系校验失败。'));
    }
    final portable = _portableContent(content, identity.pageCount);
    if (companionCanonical(portable.toJson()) !=
        companionCanonical(contentRaw)) {
      throw FormatException(tr('外挂资料不是可移植的章节快照。'));
    }
    return ManjianCompanion._(
      identity,
      hint,
      portable,
      List.unmodifiable(parents),
      revision,
    );
  }

  EditorialContent forPages(List<DocumentPage> pages) {
    if (pages.length != identity.pageCount ||
        companionDigest(companionPageMap(pages)) != identity.pageMapDigest) {
      throw StateError(tr('页面映射不符，未采用旧目录。'));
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
  if (content.chapters.any(
    (chapter) => chapter.pageIndex < 0 || chapter.pageIndex >= count,
  )) {
    throw FormatException(tr('外挂目录页码越界。'));
  }
  return content.copyWith(
    chapters: [
      for (final chapter in content.chapters)
        EditorialChapter(
          id: chapter.id,
          title: chapter.title,
          pageIndex: chapter.pageIndex,
          resource: chapter.resource,
          number: chapter.number,
          parentId: chapter.parentId,
          source: chapter.source,
          evidence: chapter.evidence,
        ),
    ],
  );
}

String companionRevisionName(String bookName, String revision) {
  if (!companionShaPattern.hasMatch(revision)) {
    throw ArgumentError('Invalid revision');
  }
  return '$bookName.manjian.$revision.json';
}

bool isCompanionName(String name, String bookName) =>
    name == '$bookName$companionSuffix' ||
    RegExp(
      '^${RegExp.escape(bookName)}\\.manjian\\.[a-f0-9]{64}\\.json\$',
    ).hasMatch(name);

/// Immutable revisions retain old data even without server compare-and-swap.
final class CompanionBundle {
  CompanionBundle(
    Iterable<ManjianCompanion> records, {
    Map<String, String> names = const {},
  }) : records = List.unmodifiable(records),
       names = Map.unmodifiable(names) {
    if (this.records.length > companionMaxRevisions) {
      throw StateError(tr('外挂修订过多，请先人工整理；不会忽略较旧文件后覆盖。'));
    }
    final unique = <String, ManjianCompanion>{};
    for (final record in this.records) {
      final previous = unique[record.revision];
      if (previous != null && previous.encode() != record.encode()) {
        throw StateError(tr('同一外挂修订有不同内容。'));
      }
      unique[record.revision] = record;
    }
    final parents = {for (final record in unique.values) ...record.parents};
    heads = List.unmodifiable(
      unique.values.where((record) => !parents.contains(record.revision)),
    );
    if (unique.isNotEmpty && heads.isEmpty) {
      throw StateError(tr('外挂资料修订存在循环。'));
    }
  }

  final List<ManjianCompanion> records;
  final Map<String, String> names;
  late final List<ManjianCompanion> heads;
  Set<String> get headIds => heads.map((record) => record.revision).toSet();
  bool get hasConflicts => heads.length > 1;

  void verify(CompanionIdentity current) {
    if (current.isSampled &&
        records.any((record) => !record.identity.isSampled)) {
      throw StateError(
        tr(
          '此位置包含旧版全文件校验快照。旧文件已保留；'
          '抽样不能证明其 SHA-256，不会下载整本或静默转换旧证据。',
        ),
      );
    }
    if (records.any((record) => !record.identity.sameContent(current))) {
      throw StateError(tr('外挂资料与当前漫画的核验证据不符，已停止处理。'));
    }
  }
}
