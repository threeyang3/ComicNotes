import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart'
    show generateUuidV4, normalizeDocumentEdition;
import 'package:crypto/crypto.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// User-authored information is an overlay on the existing document identity.
/// It never contains account credentials, local paths or a new book identity.
const editorialVersion = 1;
const maximumEditorialChapters = 4096;
const maximumEditorialHeads = 64;
final maximumEditorialActors = 256;

enum EditorialField {
  seriesTitle('中文／书库系列名'),
  originalTitle('系列原文名'),
  localizedTitle('本地化标题'),
  seriesStartYear('系列首次连载年'),
  genres('题材'),
  tags('书目标签'),
  aliases('补充别名（当前文件，每行一个）'),
  writer('作者／原作'),
  penciller('绘者'),
  translator('译者'),
  imprint('出版品牌'),
  issue('ComicInfo 期号（Number）'),
  comicInfoVolume('ComicInfo 系列分期（Volume）'),
  chapterRange('收录章节'),
  coverUrl('卷封面链接'),
  title('卷册名称'),
  number('单行本卷号'),
  edition('具体出版版本'),
  publisher('当前版本出版社'),
  releaseDate('当前版本发行日期'),
  japaneseReleaseDate('日版纸书发行日期'),
  japaneseEbookReleaseDate('日版电子版上线日期'),
  japanesePublisher('日版出版社'),
  japaneseIsbn('日版 ISBN'),
  isbn('当前版本 ISBN'),
  summary('本卷简介'),
  seriesSummary('系列简介'),
  originalLanguage('原始语言'),
  language('当前出版语言'),
  readingDirection('阅读方向'),
  sourceLinks('相关来源链接（每行一个）');

  const EditorialField(this._label);
  final String _label;
  String get label => tr(_label);

  /// These fields already have product tables and keep using their writers.
  bool get hasLibraryField => const {
    seriesTitle,
    originalTitle,
    writer,
    title,
    number,
    edition,
    seriesSummary,
  }.contains(this);
}

String? normalizeEditorialValue(EditorialField field, String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return null;
  if (text.contains('\u0000') || text.length > 16384) {
    throw FormatException(tr('资料包含无效字符或过长内容。'));
  }
  switch (field) {
    case EditorialField.seriesStartYear:
      if (!RegExp(r'^[1-9]\d{3}$').hasMatch(text)) {
        throw FormatException(tr('首次连载年请填写四位年份。'));
      }
      return text;
    case EditorialField.comicInfoVolume:
      final volume = int.tryParse(text, radix: 10);
      if (volume == null || volume < -2147483648 || volume > 2147483647) {
        throw FormatException(tr('ComicInfo 系列分期应为 32 位整数。'));
      }
      return '$volume';
    case EditorialField.edition:
      return normalizeDocumentEdition(text);
    case EditorialField.number:
      final number = int.tryParse(text);
      if (number == null || number < 0 || number > 1000000) {
        throw FormatException(tr('卷号应为非负整数。'));
      }
      return '$number';
    case EditorialField.releaseDate:
    case EditorialField.japaneseReleaseDate:
    case EditorialField.japaneseEbookReleaseDate:
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
        throw FormatException(tr('发行日期请使用 YYYY-MM-DD，不要填入连载开始日期。'));
      }
      final date = DateTime.tryParse('${text}T00:00:00Z');
      if (date == null ||
          date.toIso8601String().substring(0, 10) != text ||
          date.year < 1) {
        throw FormatException(tr('发行日期不是有效的日历日期。'));
      }
      return text;
    case EditorialField.isbn:
    case EditorialField.japaneseIsbn:
      final isbn = text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
      if (!validEditorialIsbn(isbn)) {
        throw FormatException(tr('ISBN-10／ISBN-13 校验失败，请核对当前出版版本。'));
      }
      return isbn;
    case EditorialField.language:
    case EditorialField.originalLanguage:
      if (!RegExp(r'^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$').hasMatch(text)) {
        throw FormatException(tr('语言请使用 ja、zh-Hans、zh-Hant 或 en 等代码。'));
      }
      return text;
    case EditorialField.readingDirection:
      if (text != 'rightToLeft' && text != 'leftToRight') {
        throw FormatException(tr('阅读方向应为 rightToLeft 或 leftToRight。'));
      }
      return text;
    case EditorialField.coverUrl:
      if (text.contains('\n')) throw FormatException(tr('卷封面只接受一个链接。'));
      return normalizeEditorialValue(EditorialField.sourceLinks, text);
    case EditorialField.sourceLinks:
      final links = text
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();
      for (final link in links) {
        final uri = Uri.tryParse(link);
        if (uri == null ||
            !{'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          throw FormatException(tr('来源链接仅接受不含凭据的 HTTP／HTTPS 网址。'));
        }
      }
      if (links.length > 32) throw FormatException(tr('来源链接过多。'));
      return links.join('\n');
    case EditorialField.aliases:
      final aliases = text
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();
      if (aliases.length > 64) throw FormatException(tr('别名过多。'));
      return aliases.join('\n');
    default:
      return text;
  }
}

bool validEditorialIsbn(String value) {
  if (RegExp(r'^\d{9}[\dX]$').hasMatch(value)) {
    var total = 0;
    for (var i = 0; i < 10; i++) {
      total += (10 - i) * (value[i] == 'X' ? 10 : int.parse(value[i]));
    }
    return total % 11 == 0;
  }
  if (!RegExp(r'^97[89]\d{10}$').hasMatch(value)) return false;
  var total = 0;
  for (var i = 0; i < 13; i++) {
    total += int.parse(value[i]) * (i.isEven ? 1 : 3);
  }
  return total % 10 == 0;
}

/// Coordinates and page IDs belong to the established document, not OCR boxes.
final class EditorialChapter {
  EditorialChapter({
    required this.id,
    required this.title,
    required this.pageIndex,
    this.pageId,
    this.resource,
    this.number,
    this.parentId,
    this.fragment,
    this.source = 'manual',
    this.evidence,
  }) {
    if (!_identifier(id) ||
        title.trim().isEmpty ||
        title.length > 4096 ||
        title.contains('\u0000') ||
        pageIndex < 0 ||
        (pageId != null && !_identifier(pageId!)) ||
        (parentId != null && (!_identifier(parentId!) || parentId == id)) ||
        (fragment != null && !_identifier(fragment!)) ||
        (resource != null &&
            (resource!.length > 2048 || resource!.contains('\u0000'))) ||
        (number != null &&
            (number!.length > 64 || number!.contains('\u0000'))) ||
        !const {
          'manual',
          'native',
          'sidecar',
          'filename',
          'ocr-title',
          'ocr-toc',
        }.contains(source) ||
        (evidence != null &&
            (evidence!.length > 4096 || evidence!.contains('\u0000')))) {
      throw FormatException(tr('章节身份、标题或起始位置无效。'));
    }
  }

  factory EditorialChapter.manual({
    required String title,
    required int pageIndex,
    required String pageId,
    String? resource,
    String? number,
    String? parentId,
    String? fragment,
  }) => EditorialChapter(
    id: generateUuidV4(),
    title: title.trim(),
    pageIndex: pageIndex,
    pageId: pageId,
    resource: resource,
    number: number,
    parentId: parentId,
    fragment: fragment,
  );

  final String id, title, source;
  final int pageIndex;
  final String? pageId, resource, number, parentId, evidence, fragment;
  String get displayTitle =>
      number == null || number!.isEmpty ? title : '$number · $title';

  EditorialChapter copyWith({
    String? title,
    int? pageIndex,
    String? pageId,
    String? resource,
    String? number,
    String? parentId,
    bool clearParent = false,
    String? fragment,
    bool clearFragment = false,
  }) => EditorialChapter(
    id: id,
    title: title ?? this.title,
    pageIndex: pageIndex ?? this.pageIndex,
    pageId: pageId ?? this.pageId,
    resource: resource ?? this.resource,
    number: number ?? this.number,
    parentId: clearParent ? null : (parentId ?? this.parentId),
    fragment:
        clearFragment ||
            (fragment == null && pageId != null && pageId != this.pageId)
        ? null
        : fragment ?? this.fragment,
    source: source,
    evidence: evidence,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'page': pageIndex,
    if (pageId != null) 'pageId': pageId,
    if (resource != null) 'resource': resource,
    if (number != null) 'number': number,
    if (parentId != null) 'parent': parentId,
    if (fragment != null) 'fragment': fragment,
    'source': source,
    if (evidence != null) 'evidence': evidence,
  };

  factory EditorialChapter.fromJson(Object? raw) {
    if (raw is! Map<String, Object?> ||
        raw['id'] is! String ||
        raw['title'] is! String ||
        raw['page'] is! int) {
      throw FormatException(tr('无效章节记录。'));
    }
    return EditorialChapter(
      id: raw['id'] as String,
      title: raw['title'] as String,
      pageIndex: raw['page'] as int,
      pageId: _optionalString(raw, 'pageId'),
      resource: _optionalString(raw, 'resource'),
      number: _optionalString(raw, 'number'),
      parentId: _optionalString(raw, 'parent'),
      fragment: _optionalString(raw, 'fragment'),
      source: _optionalString(raw, 'source') ?? 'manual',
      evidence: _optionalString(raw, 'evidence'),
    );
  }
}

/// One reviewed snapshot. Empty overrides are intentional deletions. Missing
/// overrides leave file-native chapters alone; null metadata means user clear.
final class EditorialContent {
  EditorialContent({
    this.overridesChapters = false,
    Iterable<EditorialChapter> chapters = const [],
    Map<EditorialField, String?> metadata = const {},
    Map<EditorialField, String> provenance = const {},
  }) : provenance = Map.unmodifiable(provenance),
       chapters = List.unmodifiable(chapters),
       metadata = Map.unmodifiable({
         for (final item in metadata.entries)
           item.key: normalizeEditorialValue(item.key, item.value),
       }) {
    if (provenance.values.any(
      (value) => value.length > 4096 || value.contains('\u0000'),
    )) {
      throw FormatException(tr('资料来源说明无效。'));
    }
    if (this.chapters.length > maximumEditorialChapters ||
        this.chapters.map((c) => c.id).toSet().length != this.chapters.length) {
      throw FormatException(tr('章节过多或章节身份重复。'));
    }
    final byId = {for (final c in this.chapters) c.id: c};
    for (final chapter in this.chapters) {
      final seen = <String>{chapter.id};
      var parent = chapter.parentId;
      while (parent != null) {
        if (!seen.add(parent) || !byId.containsKey(parent)) {
          throw FormatException(tr('章节层级存在循环或缺失父章节。'));
        }
        parent = byId[parent]!.parentId;
      }
    }
  }

  final bool overridesChapters;
  final List<EditorialChapter> chapters;
  final Map<EditorialField, String?> metadata;
  final Map<EditorialField, String> provenance;

  EditorialContent copyWith({
    bool? overridesChapters,
    Iterable<EditorialChapter>? chapters,
    Map<EditorialField, String?>? metadata,
    Map<EditorialField, String>? provenance,
  }) => EditorialContent(
    overridesChapters: overridesChapters ?? this.overridesChapters,
    chapters: chapters ?? this.chapters,
    metadata: metadata ?? this.metadata,
    provenance: provenance ?? this.provenance,
  );

  Map<String, Object?> toJson() => {
    'overridesChapters': overridesChapters,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'provenance': {
      for (final field in EditorialField.values)
        if (provenance.containsKey(field)) field.name: provenance[field],
    },
    'metadata': {
      for (final field in EditorialField.values)
        if (metadata.containsKey(field)) field.name: metadata[field],
    },
  };

  factory EditorialContent.fromJson(Object? raw) {
    if (raw is! Map<String, Object?> ||
        raw['overridesChapters'] is! bool ||
        raw['chapters'] is! List<Object?> ||
        raw['metadata'] is! Map<String, Object?>) {
      throw FormatException(tr('无效资料修订。'));
    }
    final values = raw['metadata'] as Map<String, Object?>;
    final metadata = <EditorialField, String?>{};
    for (final item in values.entries) {
      final field = EditorialField.values
          .where((f) => f.name == item.key)
          .firstOrNull;
      if (field == null || (item.value != null && item.value is! String)) {
        throw FormatException(tr('资料包含当前版本不能理解的字段。'));
      }
      metadata[field] = item.value as String?;
    }
    final sources = raw['provenance'] ?? const <String, Object?>{};
    if (sources is! Map<String, Object?>) throw FormatException(tr('资料来源无效。'));
    final provenance = <EditorialField, String>{};
    for (final item in sources.entries) {
      final field = EditorialField.values
          .where((f) => f.name == item.key)
          .firstOrNull;
      if (field == null || item.value is! String)
        throw FormatException(tr('未知资料来源字段。'));
      provenance[field] = item.value as String;
    }
    return EditorialContent(
      overridesChapters: raw['overridesChapters'] as bool,
      chapters: (raw['chapters'] as List<Object?>).map(
        EditorialChapter.fromJson,
      ),
      metadata: metadata,
      provenance: provenance,
    );
  }
}

/// Causal versions, not wall-clock last-write-wins. Each device supplies its
/// installation UUID (outside the library backup) when authoring a revision.
final class EditorialRevision {
  EditorialRevision({
    required this.id,
    required Map<String, int> clock,
    required this.content,
    required this.updatedAt,
  }) : clock = Map.unmodifiable(clock) {
    if (!_identifier(id) ||
        clock.isEmpty ||
        clock.length > maximumEditorialActors ||
        clock.entries.any(
          (e) =>
              !_identifier(e.key) || e.value < 1 || e.value > 9007199254740991,
        ) ||
        !updatedAt.isUtc) {
      throw FormatException(tr('无效资料修订时钟。'));
    }
  }
  final String id;
  final Map<String, int> clock;
  final EditorialContent content;
  final DateTime updatedAt;

  bool observes(EditorialRevision other) =>
      other.clock.entries.every((e) => (clock[e.key] ?? 0) >= e.value) &&
      clock.entries.any((e) => e.value > (other.clock[e.key] ?? 0));

  Map<String, Object?> toJson() => {
    'id': id,
    'clock': {for (final key in clock.keys.toList()..sort()) key: clock[key]},
    'updated': updatedAt.toIso8601String(),
    'content': content.toJson(),
  };
  factory EditorialRevision.fromJson(Object? raw) {
    if (raw is! Map<String, Object?> ||
        raw['id'] is! String ||
        raw['clock'] is! Map<String, Object?> ||
        raw['updated'] is! String) {
      throw FormatException(tr('无效资料修订记录。'));
    }
    final clock = <String, int>{};
    for (final item in (raw['clock'] as Map<String, Object?>).entries) {
      if (item.value is! int) throw FormatException(tr('无效修订时钟。'));
      clock[item.key] = item.value as int;
    }
    final date = DateTime.tryParse(raw['updated'] as String);
    if (date == null || !date.isUtc) throw FormatException(tr('无效修订时间。'));
    return EditorialRevision(
      id: raw['id'] as String,
      clock: clock,
      content: EditorialContent.fromJson(raw['content']),
      updatedAt: date,
    );
  }
}

final class EditorialState {
  EditorialState({
    required this.fingerprint,
    required this.pageCount,
    Iterable<EditorialRevision> heads = const [],
  }) : heads = List.unmodifiable(_merge(heads)) {
    if (fingerprint.isEmpty ||
        fingerprint.length > 512 ||
        fingerprint.contains('\u0000') ||
        pageCount <= 0 ||
        pageCount > 1000000 ||
        this.heads.length > maximumEditorialHeads ||
        this.heads.any(
          (h) => h.content.chapters.any((c) => c.pageIndex >= pageCount),
        )) {
      throw FormatException(tr('资料修订与文档内容身份不一致。'));
    }
  }
  final String fingerprint;
  final int pageCount;
  final List<EditorialRevision> heads;
  bool get hasConflicts => heads.length > 1;
  String get revision =>
      sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();

  EditorialRevision? selected(String? selectedId) =>
      heads.where((head) => head.id == selectedId).firstOrNull ??
      heads.firstOrNull;

  EditorialState merge(EditorialState other) {
    if (fingerprint != other.fingerprint || pageCount != other.pageCount) {
      throw FormatException(tr('不能合并不同文件版本的目录或资料。'));
    }
    return EditorialState(
      fingerprint: fingerprint,
      pageCount: pageCount,
      heads: [...heads, ...other.heads],
    );
  }

  EditorialState edit(
    EditorialContent content, {
    required String actor,
    required String expectedRevision,
    bool resolveConflicts = false,
    DateTime? now,
  }) {
    if (revision != expectedRevision) {
      throw StateError(tr('目录或资料已在其他位置更新。草稿已保留，请重新载入并比较。'));
    }
    if (hasConflicts && !resolveConflicts) {
      throw StateError(tr('目录或资料有并发修订，请先明确选择并确认要保留的版本。'));
    }
    if (!_identifier(actor)) throw FormatException(tr('缺少有效的本机编辑身份。'));
    final clock = <String, int>{};
    for (final head in heads) {
      for (final item in head.clock.entries) {
        if ((clock[item.key] ?? 0) < item.value) clock[item.key] = item.value;
      }
    }
    clock[actor] = (clock[actor] ?? 0) + 1;
    return EditorialState(
      fingerprint: fingerprint,
      pageCount: pageCount,
      heads: [
        EditorialRevision(
          id: generateUuidV4(),
          clock: clock,
          content: content,
          updatedAt: (now ?? DateTime.now()).toUtc(),
        ),
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'version': editorialVersion,
    'fingerprint': fingerprint,
    'pageCount': pageCount,
    'heads': heads.map((head) => head.toJson()).toList(),
  };
  factory EditorialState.fromJson(Object? raw) {
    if (raw is! Map<String, Object?> ||
        raw['version'] != editorialVersion ||
        raw['fingerprint'] is! String ||
        raw['pageCount'] is! int ||
        raw['heads'] is! List<Object?> ||
        (raw['heads'] as List).length > maximumEditorialHeads) {
      throw FormatException(tr('不支持的资料修订版本。'));
    }
    return EditorialState(
      fingerprint: raw['fingerprint'] as String,
      pageCount: raw['pageCount'] as int,
      heads: (raw['heads'] as List<Object?>).map(EditorialRevision.fromJson),
    );
  }

  static List<EditorialRevision> _merge(Iterable<EditorialRevision> input) {
    final unique = <String, EditorialRevision>{};
    for (final head in input) {
      final prior = unique[head.id];
      if (prior != null &&
          jsonEncode(prior.toJson()) != jsonEncode(head.toJson())) {
        throw FormatException(tr('同一修订身份对应不同内容，未应用。'));
      }
      unique[head.id] = head;
      if (unique.length > maximumEditorialHeads * 2) {
        throw FormatException(tr('并发修订过多，请先处理冲突。'));
      }
    }
    final values = unique.values.toList();
    return values
        .where(
          (candidate) => !values.any(
            (other) => other.id != candidate.id && other.observes(candidate),
          ),
        )
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }
}

/// Bounded, explicitly saved editor history. There is no background file scan.
final class EditorialHistory {
  EditorialHistory(EditorialContent initial) : _values = [initial];
  final List<EditorialContent> _values;
  int _index = 0;
  EditorialContent get current => _values[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index + 1 < _values.length;
  void push(EditorialContent value) {
    if (jsonEncode(value.toJson()) == jsonEncode(current.toJson())) return;
    _values.removeRange(_index + 1, _values.length);
    _values.add(value);
    if (_values.length > 50) _values.removeAt(0);
    _index = _values.length - 1;
  }

  void undo() {
    if (canUndo) _index--;
  }

  void redo() {
    if (canRedo) _index++;
  }
}

bool _identifier(String text) =>
    text.isNotEmpty && text.length <= 512 && !text.contains('\u0000');
String? _optionalString(Map<String, Object?> raw, String key) {
  final value = raw[key];
  if (value != null && value is! String) throw FormatException(tr('无效文字字段。'));
  return value as String?;
}
