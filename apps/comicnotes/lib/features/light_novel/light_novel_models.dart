import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// A bibliographic description never merges documents that share its values.
enum LightNovelEditionKind {
  unspecified,
  original,
  officialTranslation,
  fanTranslation,
}

enum LightNovelNoteKind { excerpt, note }

class LightNovelEdition {
  const LightNovelEdition({
    required this.seriesId,
    required this.publicationId,
    required this.documentId,
    this.language = '',
    this.kind = LightNovelEditionKind.unspecified,
    this.translator = '',
    this.publisher = '',
    this.imprint = '',
    this.revision = '',
    this.extras = '',
  });

  final SeriesId seriesId;
  final PublicationId publicationId;
  final DocumentId documentId;
  final LightNovelEditionKind kind;
  final String language, translator, publisher, imprint, revision, extras;

  factory LightNovelEdition.fromJson(Object? value) {
    final json = lightNovelObject(value, tr('版本资料'));
    final language = lightNovelText(
      json['language'] ?? '',
      tr('版本语言'),
      maximum: 64,
    ).trim();
    if (language.isNotEmpty &&
        !RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$').hasMatch(language)) {
      throw FormatException(tr('版本语言需要语言代码，例如 ja、zh-Hans 或 en。'));
    }
    return LightNovelEdition(
      seriesId: SeriesId(lightNovelIdentifier(json['seriesId'], tr('系列 ID'))),
      publicationId: PublicationId(
        lightNovelIdentifier(json['publicationId'], tr('卷册 ID')),
      ),
      documentId: DocumentId(lightNovelIdentifier(json['documentId'], '文档 ID')),
      language: language,
      kind: lightNovelEnum(
        json['kind'] ?? LightNovelEditionKind.unspecified.name,
        LightNovelEditionKind.values,
        tr('版本类型'),
      ),
      translator: _editionText(json['translator'], tr('译者')),
      publisher: _editionText(json['publisher'], '出版社'),
      imprint: _editionText(json['imprint'], tr('文库')),
      revision: _editionText(json['revision'], tr('修订版')),
      extras: _editionText(json['extras'], tr('电子特典')),
    );
  }

  LightNovelEdition copyWith({
    SeriesId? seriesId,
    PublicationId? publicationId,
    DocumentId? documentId,
    String? language,
    LightNovelEditionKind? kind,
    String? translator,
    String? publisher,
    String? imprint,
    String? revision,
    String? extras,
  }) => LightNovelEdition.fromJson({
    ...toJson(),
    'seriesId': (seriesId ?? this.seriesId).value,
    'publicationId': (publicationId ?? this.publicationId).value,
    'documentId': (documentId ?? this.documentId).value,
    'language': language ?? this.language,
    'kind': (kind ?? this.kind).name,
    'translator': translator ?? this.translator,
    'publisher': publisher ?? this.publisher,
    'imprint': imprint ?? this.imprint,
    'revision': revision ?? this.revision,
    'extras': extras ?? this.extras,
  });

  Map<String, Object?> toJson() => {
    'seriesId': seriesId.value,
    'publicationId': publicationId.value,
    'documentId': documentId.value,
    'language': language,
    'kind': kind.name,
    'translator': translator,
    'publisher': publisher,
    'imprint': imprint,
    'revision': revision,
    'extras': extras,
  };
}

/// A text anchor belongs to an exact document revision. The quote and its
/// context remain useful if a historical record has only a chapter href.
/// Neither viewport page numbers nor image coordinates are stored here.
class LightNovelTextAnchor {
  const LightNovelTextAnchor({
    required this.documentId,
    required this.fingerprint,
    required this.href,
    this.cfi,
    this.quote = '',
    this.prefix = '',
    this.suffix = '',
    this.chapterTitle = '',
  });

  final DocumentId documentId;
  final String fingerprint, href, quote, prefix, suffix, chapterTitle;
  final String? cfi;

  String get displayTarget => cfi ?? href;

  bool matches(DocumentId document, String contentFingerprint) =>
      documentId == document && fingerprint == contentFingerprint;

  factory LightNovelTextAnchor.fromJson(Object? value) {
    final json = lightNovelObject(value, tr('文字位置'));
    final rawCfi = json['cfi'];
    String? cfi;
    if (rawCfi != null) {
      cfi = lightNovelText(rawCfi, 'EPUB CFI', maximum: 4096);
      if (!cfi.startsWith('epubcfi(') ||
          !cfi.endsWith(')') ||
          cfi.length <= 9) {
        throw FormatException(tr('文字位置的 EPUB CFI 无效。'));
      }
    }
    final href = lightNovelText(json['href'], tr('章节路径'), maximum: 4096);
    _validateHref(href);
    return LightNovelTextAnchor(
      documentId: DocumentId(
        lightNovelIdentifier(json['documentId'], tr('文字位置的文档 ID')),
      ),
      fingerprint: lightNovelIdentifier(json['fingerprint'], tr('文件指纹')),
      cfi: cfi,
      href: href,
      quote: lightNovelText(
        json['quote'] ?? '',
        tr('摘录'),
        maximum: 8192,
        multiline: true,
      ),
      prefix: lightNovelText(
        json['prefix'] ?? '',
        tr('摘录前文'),
        maximum: 128,
        multiline: true,
      ),
      suffix: lightNovelText(
        json['suffix'] ?? '',
        tr('摘录后文'),
        maximum: 128,
        multiline: true,
      ),
      chapterTitle: lightNovelText(
        json['chapterTitle'] ?? '',
        '章节标题',
        maximum: 256,
      ).trim(),
    );
  }

  LightNovelTextAnchor copyWith({
    DocumentId? documentId,
    String? fingerprint,
    String? cfi,
    String? href,
    String? quote,
    String? prefix,
    String? suffix,
    String? chapterTitle,
  }) => LightNovelTextAnchor.fromJson({
    ...toJson(),
    'documentId': (documentId ?? this.documentId).value,
    'fingerprint': fingerprint ?? this.fingerprint,
    'cfi': cfi ?? this.cfi,
    'href': href ?? this.href,
    'quote': quote ?? this.quote,
    'prefix': prefix ?? this.prefix,
    'suffix': suffix ?? this.suffix,
    'chapterTitle': chapterTitle ?? this.chapterTitle,
  });

  Map<String, Object?> toJson() => {
    'documentId': documentId.value,
    'fingerprint': fingerprint,
    if (cfi != null) 'cfi': cfi,
    'href': href,
    'quote': quote,
    'prefix': prefix,
    'suffix': suffix,
    'chapterTitle': chapterTitle,
  };
}

class LightNovelTextNote {
  LightNovelTextNote({
    required this.id,
    required this.seriesId,
    required this.publicationId,
    required this.anchor,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    this.body = '',
    Iterable<String> tags = const [],
  }) : tags = List.unmodifiable(tags);

  final String id, body;
  final SeriesId seriesId;
  final PublicationId publicationId;
  final LightNovelTextAnchor anchor;
  final LightNovelNoteKind kind;
  final List<String> tags;
  final DateTime createdAt, updatedAt;

  DocumentId get documentId => anchor.documentId;
  String get fingerprint => anchor.fingerprint;

  factory LightNovelTextNote.fromJson(Object? value) {
    final json = lightNovelObject(value, tr('文字笔记'));
    final anchor = LightNovelTextAnchor.fromJson(json['anchor']);
    final kind = lightNovelEnum(
      json['kind'],
      LightNovelNoteKind.values,
      tr('笔记类型'),
    );
    final body = lightNovelText(
      json['body'] ?? '',
      '笔记正文',
      maximum: 16000,
      multiline: true,
    );
    if (kind == LightNovelNoteKind.excerpt && anchor.quote.trim().isEmpty) {
      throw FormatException(tr('摘录需要保留所选正文。'));
    }
    if (body.trim().isEmpty && anchor.quote.trim().isEmpty) {
      throw FormatException(tr('文字笔记需要填写正文或摘录。'));
    }
    final rawTags = json['tags'] ?? const <Object?>[];
    if (rawTags is! List || rawTags.length > 16) {
      throw FormatException(tr('每则文字笔记最多保存 16 个标签。'));
    }
    final tags = <String>{};
    for (final item in rawTags) {
      final tag = lightNovelText(item, tr('笔记标签'), maximum: 64).trim();
      if (tag.isNotEmpty) tags.add(tag);
    }
    final createdAt = _date(json['createdAt'], tr('创建时间'));
    final updatedAt = _date(json['updatedAt'], tr('修改时间'));
    if (updatedAt.isBefore(createdAt)) {
      throw FormatException(tr('笔记修改时间不能早于创建时间。'));
    }
    return LightNovelTextNote(
      id: lightNovelIdentifier(json['id'], '笔记 ID', maximum: 128),
      seriesId: SeriesId(lightNovelIdentifier(json['seriesId'], tr('笔记系列 ID'))),
      publicationId: PublicationId(
        lightNovelIdentifier(json['publicationId'], tr('笔记卷册 ID')),
      ),
      anchor: anchor,
      kind: kind,
      body: body,
      tags: tags,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  LightNovelTextNote copyWith({
    LightNovelTextAnchor? anchor,
    LightNovelNoteKind? kind,
    String? body,
    Iterable<String>? tags,
    DateTime? updatedAt,
  }) => LightNovelTextNote.fromJson({
    ...toJson(),
    'anchor': (anchor ?? this.anchor).toJson(),
    'kind': (kind ?? this.kind).name,
    'body': body ?? this.body,
    'tags': (tags ?? this.tags).toList(),
    'updatedAt': (updatedAt ?? this.updatedAt).toUtc().toIso8601String(),
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'seriesId': seriesId.value,
    'publicationId': publicationId.value,
    'anchor': anchor.toJson(),
    'kind': kind.name,
    'body': body,
    'tags': tags.toList(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

Map<Object?, Object?> lightNovelObject(Object? value, String field) {
  if (value is! Map) {
    throw FormatException(trf('{field} 必须是 JSON 对象。', {'field': field}));
  }
  return value;
}

String lightNovelIdentifier(Object? value, String field, {int maximum = 512}) {
  final text = lightNovelText(value, field, maximum: maximum);
  if (text.trim().isEmpty) {
    throw FormatException(trf('{field} 不能为空。', {'field': field}));
  }
  return text;
}

String lightNovelText(
  Object? value,
  String field, {
  required int maximum,
  bool multiline = false,
}) {
  if (value is! String || value.length > maximum) {
    throw FormatException(
      trf('{field} 需要是长度不超过 {maximum} 的文字。', {
        'field': field,
        'maximum': maximum,
      }),
    );
  }
  final forbidden = multiline
      ? RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]')
      : RegExp(r'[\x00-\x1f\x7f]');
  if (forbidden.hasMatch(value)) {
    throw FormatException(trf('{field} 包含无效控制字符。', {'field': field}));
  }
  return value;
}

T lightNovelEnum<T extends Enum>(Object? value, List<T> values, String field) {
  for (final item in values) {
    if (item.name == value) return item;
  }
  throw FormatException(trf('{field} 不受支持。', {'field': field}));
}

String _editionText(Object? value, String name) =>
    lightNovelText(value ?? '', name, maximum: 256).trim();

DateTime _date(Object? value, String field) {
  final text = lightNovelText(value, field, maximum: 40);
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw FormatException(trf('{field} 无效。', {'field': field}));
  }
  return parsed.toUtc();
}

void _validateHref(String value) {
  final uri = Uri.tryParse(value);
  if (value.isEmpty ||
      value.startsWith('/') ||
      value.contains('\\') ||
      uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasQuery ||
      uri.path.isEmpty) {
    throw FormatException(tr('文字位置需要 EPUB 内部的章节路径。'));
  }
  // Inspect the original path before Uri can normalize encoded dot segments.
  // A literal %252e is a filename, never a second round of path decoding.
  final segments = value.split('#').first.split('/').map(Uri.decodeComponent);
  if (segments.any(
    (part) =>
        part.isEmpty ||
        part == '.' ||
        part == '..' ||
        part.contains('/') ||
        part.contains('\\') ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(part),
  )) {
    throw FormatException(tr('文字位置的章节路径不能跳出书籍。'));
  }
}
