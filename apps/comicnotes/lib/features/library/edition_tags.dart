// l10n-ignore-file
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_core/comicnotes_core.dart'
    show normalizeDocumentEdition;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'document_edition_editor.dart' show fileEdition;
import 'import_title.dart' show ImportTitle;
import 'publication_names.dart' show originalVolumeFilename;

const _aliases = <String, String>{
  '臺版': '台版',
  '台湾版': '台版',
  '臺灣版': '台版',
  '日本版': '日版',
  '日文': '日版',
  '香港版': '港版',
  '大陆版': '陆版',
  '大陸版': '陆版',
  '陸版': '陆版',
  '简中': '简体版',
  '簡中': '简体版',
  '簡體版': '简体版',
  '繁中': '繁体版',
  '繁體版': '繁体版',
  '民间版': '民间',
  '民間版': '民间',
  '民間': '民间',
  '全彩版': '彩版',
  '全彩': '彩版',
  '黑白版': '黑白',
  '新裝版': '新装版',
  '單頁': '单页',
  '雙頁': '双页',
  '連載版': '连载版',
  '東立': '东立',
  '东立出版社': '东立',
  '東立出版社': '东立',
  '尖端出版': '尖端',
  '尖端出版社': '尖端',
  '長鴻': '长鸿',
  '文化傳信': '文化传信',
  '講談社': '讲谈社',
  '小学館': '小学馆',
  '4k': '4K',
  '４Ｋ': '4K',
  '４ｋ': '4K',
};

enum _Tone {
  blue(0xFF1C5483, 0xFF9BCFFA),
  rose(0xFF922F5D, 0xFFF4AED0),
  purple(0xFF624394, 0xFFD7BDF6),
  teal(0xFF176653, 0xFF99E0C7),
  orange(0xFF844616, 0xFFEFBC82),
  slate(0xFF4B566A, 0xFFC3CDDB),
  green(0xFF406421, 0xFFBCE093);

  const _Tone(this.light, this.dark);
  final int light, dark;
}

const _tonesByLabel = <String, _Tone>{
  '台版': _Tone.teal,
  '日版': _Tone.blue,
  '港版': _Tone.orange,
  '陆版': _Tone.blue,
  '简体版': _Tone.blue,
  '繁体版': _Tone.teal,
  '民间': _Tone.purple,
  '连载版': _Tone.purple,
  '东立': _Tone.orange,
  '尖端': _Tone.rose,
  '彩版': _Tone.rose,
  '黑白': _Tone.slate,
  '单页': _Tone.blue,
  '双页': _Tone.purple,
  '4K': _Tone.green,
  '2K': _Tone.green,
  '1080P': _Tone.green,
};

const _compactLabels = <String, String>{
  '台版': '台',
  '日版': '日',
  '港版': '港',
  '陆版': '陆',
  '简体版': '简',
  '繁体版': '繁',
  '连载版': '连载',
  '彩版': '彩',
  '单页': '单',
  '双页': '双',
  '电子版': '电',
  '電子版': '电',
  '扫描': '扫',
  '扫描版': '扫',
  '掃描': '扫',
  '掃描版': '扫',
};

// Only localize known labels. Custom group names can coincide with arbitrary
// UI strings and must never be looked up in the general interface catalogue.
String editionTagAccessibleLabel(String label) {
  if (!AppLocale.isJapanese) return label;
  return switch (label) {
    '扫描' || '扫描版' || '掃描' || '掃描版' => tr('扫描版'),
    '电子版' || '電子版' => tr('电子版'),
    '小学馆' || '讲谈社' || '长鸿' || '文化传信' => tr(label),
    _
        when _tonesByLabel.containsKey(label) &&
            !const {'4K', '2K', '1080P'}.contains(label) =>
      tr(label),
    _ => label,
  };
}

String editionTagDisplayLabel(String label) => AppLocale.isJapanese
    ? editionTagAccessibleLabel(label)
    : _compactLabels[label] ?? label;

String canonicalEditionQualifier(String label) =>
    const {
      '電子版': '电子版',
      '数位版': '电子版',
      '數位版': '电子版',
      '扫描': '扫描版',
      '掃描': '扫描版',
      '掃描版': '扫描版',
      '長鴻': '长鸿',
      '文化傳信': '文化传信',
      '單行本': '单行本',
      '愛藏版': '爱藏版',
      '豪華版': '豪华版',
      '合訂本': '合订本',
      '精裝版': '精装版',
      '紀念版': '纪念版',
      '復刻版': '复刻版',
      '8k': '8K',
      '８Ｋ': '8K',
      '８ｋ': '8K',
    }[label] ??
    label;

const editionMarkets = {'台版', '日版', '港版', '陆版', '韩版', '英版', '美版', '民间'};
const _editionLanguages = {'简体版', '繁体版'};
const _knownPublishers = {
  '东立',
  '尖端',
  '长鸿',
  '青文',
  '玉皇朝',
  '文化传信',
  '大然',
  '集英社',
  '讲谈社',
  '小学馆',
  '秋田書店',
  '白泉社',
};
const _ordinaryEditions = {
  '普通版',
  '标准版',
  '標準版',
  '通常版',
  '单行本',
  '初版',
  '初刷',
  '首版',
  '再版',
  '普及版',
  '实体版',
  '實體版',
  '平装版',
  '平裝版',
  'Standard Edition',
  'Regular Edition',
};
const _fileQualifiers = {
  '电子版',
  '扫描版',
  '纸质版',
  '紙本版',
  '纸本版',
  '单页',
  '双页',
  '黑白',
  '1080P',
  '2K',
  '4K',
  '8K',
};
const _specialEditions = {
  '连载版',
  '完全版',
  '文库版',
  '新装版',
  '爱藏版',
  '豪华版',
  '合订本',
  '彩版',
  '珍藏版',
  '收藏版',
  '典藏版',
  '精装版',
  '限定版',
  '特装版',
  '纪念版',
  '复刻版',
  '附录',
  '外传',
  '番外',
};
final _publisherSuffix = RegExp(
  r'(?:出版社?|出版集团|出版集團|書店|书店|書房|书房|書局|书局|書院|書館|书馆)$',
);
final _namedEdition = RegExp(
  r'(?:版(?:本)?|edition)(?:\s*[(（][^()（）]+[)）])?$',
  caseSensitive: false,
);
final _translatorTag = RegExp(r'^[译譯]者\s*[:：]?\s*(.+)$');
final _translationGroupTag = RegExp(
  r'^(?:(?:翻[译譯]|[汉漢]化|[扫掃][译譯])(?:组|組)?|translator|scanlator)(?:\s*[:：]\s*|\s+)(.+)$',
  caseSensitive: false,
);
final _translationGroupName = RegExp(
  r'^(?:翻[译譯]|[汉漢]化|[扫掃][译譯])[组組]|(?:翻[译譯][组組]|[汉漢]化[组組]?|[扫掃][译譯][组組])$',
);

String? _translationName(String label) {
  final match =
      _translatorTag.firstMatch(label) ??
      _translationGroupTag.firstMatch(label);
  final remainder = match?.group(1)?.trim();
  if (remainder != null && remainder.isNotEmpty) return remainder;
  return _translationGroupName.hasMatch(label) ? label : null;
}

bool _isPublisher(String label) =>
    _knownPublishers.contains(label) || _publisherSuffix.hasMatch(label);

bool _isSpecialEdition(String label) =>
    !_ordinaryEditions.contains(label) &&
    !_fileQualifiers.contains(label) &&
    !editionMarkets.contains(label) &&
    !_editionLanguages.contains(label) &&
    (_specialEditions.contains(label) || _namedEdition.hasMatch(label));

String _publisherName(String label) => canonicalEditionQualifier(
  _displayLabel(label.trim().replaceAll(RegExp(r'\s+'), ' ')),
);

final _fileExtension = RegExp(
  r'\.(cbz|cbr|cb7|cbt|zip|rar|7z|tar|pdf|epub|mobi|azw3)$',
  caseSensitive: false,
);
final _bracketed = RegExp(r'[\[【(（［]([^\]】)）］]+)[\]】)）］]');
final _bracketedSuffix = RegExp(r'\s*[\[【(（［]([^\]】)）］]+)[\]】)）］]$');
final _editionFieldPattern = RegExp(
  r'[\[【(（［][^\]】)）］]+[\]】)）］]|([·・、,，/／|｜;；+＋]+)',
);
final _knownTerms = [
  ...{
    ..._aliases.keys,
    ..._tonesByLabel.keys,
    ...editionMarkets,
    ..._knownPublishers,
    ..._specialEditions.where(
      (label) => !const {'附录', '外传', '番外'}.contains(label),
    ),
  },
]..sort((a, b) => b.length.compareTo(a.length));
final _knownAlternation = _knownTerms.map(RegExp.escape).join('|');
final _knownGroup = RegExp('(?:$_knownAlternation)', caseSensitive: false);
final _filenameSuffix = RegExp(
  '[\\s·・、,，_+＋\\-]($_knownAlternation)\$',
  caseSensitive: false,
);

/// Splits the stored value for display or editing while preserving custom names.
List<String> splitEditionValue(String? value) {
  final trimmed = value?.trim() ?? '';
  final parts = <String>[];
  var start = 0;
  for (final match in _editionFieldPattern.allMatches(trimmed)) {
    if (match.group(1) == null) continue;
    parts.add(trimmed.substring(start, match.start));
    start = match.end;
  }
  parts.add(trimmed.substring(start));
  final fields = <String>[];
  for (final part in parts) {
    final text = part.trim();
    if (text.isEmpty) continue;
    final brackets = _bracketed.allMatches(text).toList();
    if (brackets.isNotEmpty && text.replaceAll(_bracketed, '').trim().isEmpty) {
      fields.addAll(
        brackets.expand((match) => splitEditionValue(match.group(1))),
      );
      continue;
    }
    final matches = _knownGroup.allMatches(text).toList();
    var end = 0;
    for (final match in matches) {
      if (text.substring(end, match.start).trim().isNotEmpty) break;
      end = match.end;
    }
    if (matches.isNotEmpty &&
        end == matches.last.end &&
        text.substring(end).trim().isEmpty) {
      fields.addAll(matches.map((match) => match.group(0)!));
    } else {
      fields.add(text);
    }
  }
  return fields;
}

String _displayLabel(String value) {
  final lower = value.toLowerCase();
  return _aliases[lower] ??
      (const {'2k', '1080p'}.contains(lower) ? lower.toUpperCase() : value);
}

({int start, List<String> labels})? _tagSuffix(String stem) {
  final bracket = _bracketedSuffix.firstMatch(stem);
  if (bracket != null) {
    final labels = splitEditionValue(
      bracket.group(1),
    ).map(_displayLabel).toList();
    if (labels.isNotEmpty && labels.every(_isKnownFilenameTag)) {
      return (start: bracket.start, labels: labels);
    }
    return null;
  }
  final match = _filenameSuffix.firstMatch(stem);
  return match == null
      ? null
      : (start: match.start, labels: [_displayLabel(match.group(1)!)]);
}

bool _isKnownFilenameTag(String label) =>
    _tonesByLabel.containsKey(label) ||
    editionMarkets.contains(label) ||
    (_translationName(label) == null && _isPublisher(_publisherName(label)));

/// Parent names in priority order. The archive name and filesystem root are
/// excluded.
List<String> editionDirectoriesForFilePath(String path) {
  final context = path.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(path)
      ? p.windows
      : p.posix;
  final normalized = context.normalize(path);
  final root = context.rootPrefix(normalized);
  return context
      .split(context.dirname(normalized))
      .reversed
      .where((name) => name != root && name != '.' && name != '..')
      .toList(growable: false);
}

enum _EditionHint {
  origin,
  group,
  market,
  language,
  edition,
  color,
  medium,
  layout,
  resolution,
}

_EditionHint? _editionHint(String label, {bool explicit = false}) {
  final value = canonicalEditionQualifier(_displayLabel(label));
  if (value == '民间') return _EditionHint.origin;
  if (_translationName(label) != null) return _EditionHint.group;
  if (_isPublisher(value)) return _EditionHint.origin;
  if (editionMarkets.contains(value)) return _EditionHint.market;
  if (_editionLanguages.contains(value)) return _EditionHint.language;
  if (value == '黑白' || value == '彩版') return _EditionHint.color;
  if (value == '单页' || value == '双页') return _EditionHint.layout;
  if (const {'1080P', '2K', '4K', '8K'}.contains(value)) {
    return _EditionHint.resolution;
  }
  if (_fileQualifiers.contains(value)) return _EditionHint.medium;
  if (_ordinaryEditions.contains(value) ||
      _specialEditions.contains(value) ||
      (explicit && _isSpecialEdition(value))) {
    return _EditionHint.edition;
  }
  return null;
}

bool _isFanGroupHint(String label) =>
    _translationGroupTag.hasMatch(label) ||
    _translationGroupName.hasMatch(label);

List<String> _knownHints(String text) {
  final labels = splitEditionValue(text).map(_displayLabel).toList();
  return labels.every(
        (label) => label.length <= 80 && _editionHint(label) != null,
      )
      ? labels
      : const [];
}

({String series, List<String> labels}) _parseEditionDirectory(String name) {
  final whole = _knownHints(name);
  if (whole.isNotEmpty) return (series: '', labels: whole);
  final labels = <String>[];
  var series = name.replaceAllMapped(_bracketed, (match) {
    final bracket = _knownHints(match.group(1)!);
    if (bracket.isEmpty) return match.group(0)!;
    labels.addAll(bracket);
    return '';
  }).trim();
  while (series.isNotEmpty) {
    final whole = _knownHints(series);
    if (whole.isNotEmpty) {
      labels.addAll(whole);
      series = '';
      break;
    }
    final suffix = editionHintSuffix(series);
    if (suffix == null) break;
    labels.addAll(suffix.labels);
    series = series.substring(0, suffix.start).trimRight();
  }
  return (series: series, labels: labels);
}

/// Returns the possible series name, or an empty string for a version-only
/// directory.
String editionDirectorySeriesName(String name) =>
    _parseEditionDirectory(name).series;

/// A recognized suffix can be removed from an import title without removing
/// arbitrary comments or unmarked series-name text.
({int start, List<String> labels})? editionHintSuffix(String name) {
  final bracket = _bracketedSuffix.firstMatch(name);
  if (bracket != null) {
    final labels = _knownHints(bracket.group(1)!);
    return labels.isEmpty ? null : (start: bracket.start, labels: labels);
  }
  return _tagSuffix(name);
}

List<String> _filenameHints(String? fileName) {
  if (fileName == null) return const [];
  var stem = fileName.replaceFirst(_fileExtension, '').trimRight();
  final labels = <String>{
    for (final match in _bracketed.allMatches(stem))
      ..._knownHints(match.group(1)!),
  };
  while (true) {
    final hint = editionHintSuffix(stem);
    if (hint == null) break;
    labels.addAll(hint.labels);
    stem = stem.substring(0, hint.start).trimRight();
  }
  return labels.toList(growable: false);
}

List<String> _mergeEditionHints(
  String? edition, {
  required Iterable<String> directories,
  String? fileName,
  String? publisher,
  String? translator,
  bool keepOpaqueEdition = false,
}) {
  final labels = splitEditionValue(edition).map(_displayLabel).toSet();
  final occupied = labels
      .map((label) => _editionHint(label, explicit: true))
      .nonNulls
      .toSet();
  if (keepOpaqueEdition && labels.isNotEmpty && occupied.isEmpty) {
    return labels.toList(growable: false);
  }
  if (!labels.contains('民间') &&
      !occupied.contains(_EditionHint.origin) &&
      labels.any(_isFanGroupHint) &&
      publisher?.trim().isNotEmpty != true) {
    labels.add('民间');
  }
  var origin = labels.contains('民间')
      ? '民间'
      : publisher?.trim().isNotEmpty == true
      ? _publisherName(publisher!)
      : labels.map(_publisherName).where(_isPublisher).firstOrNull;
  if (origin == '民间' && labels.any((label) => _editionHint(label) == null)) {
    occupied.add(_EditionHint.group);
  }
  final sourceGroup = translator
      ?.replaceAll(RegExp(r'[·、,/，|｜;；+＋\n]+'), ' ')
      .trim();

  void addSourceGroup() {
    if (origin == '民间' &&
        sourceGroup != null &&
        sourceGroup.isNotEmpty &&
        occupied.add(_EditionHint.group)) {
      labels.add('译者：$sourceGroup');
    }
  }

  void addHints(List<String> values) {
    final incoming = values
        .where((label) => _translationName(label) == null)
        .map(_publisherName)
        .where(_isPublisher)
        .firstOrNull;
    final incomingOrigin =
        values.contains('民间') ||
            (incoming == null && values.any(_isFanGroupHint))
        ? '民间'
        : incoming;
    if (origin != null && incomingOrigin != null && origin != incomingOrigin) {
      return;
    }
    if (origin == null && incomingOrigin != null) {
      origin = incomingOrigin;
      labels.add(incomingOrigin);
      occupied.add(_EditionHint.origin);
    }
    addSourceGroup();
    for (final label in values) {
      final kind = _editionHint(label);
      if (kind == null || kind == _EditionHint.origin) continue;
      if (kind == _EditionHint.group && origin != '民间') continue;
      if (!occupied.add(kind)) continue;
      labels.add(label);
    }
  }

  addSourceGroup();
  addHints(_filenameHints(fileName));
  for (final directory in directories) {
    addHints(_parseEditionDirectory(directory).labels);
  }
  return labels.toList(growable: false);
}

/// Uses closer directories first, filling only categories absent from the
/// explicit edition, source publisher or original filename.
String? editionWithDirectoryHints(
  String? edition, {
  required Iterable<String> directories,
  String? fileName,
  String? publisher,
  String? translator,
}) {
  final labels = _mergeEditionHints(
    edition,
    directories: directories,
    fileName: fileName,
    publisher: publisher,
    translator: translator,
    keepOpaqueEdition: true,
  );
  final kept = <String>[];
  var length = 0;
  for (final label in labels) {
    final added = label.length + (kept.isEmpty ? 0 : 3);
    if (length + added > 80) continue;
    kept.add(label);
    length += added;
  }
  return normalizeDocumentEdition(kept.join(' · '));
}

/// Keeps filename annotations out of a generated display subtitle.
String withoutEditionTagSuffix(String title) {
  final suffix = _fileExtension.firstMatch(title);
  var stem = title.substring(0, suffix?.start ?? title.length).trimRight();
  final original = stem;
  while (true) {
    final tag = _tagSuffix(stem);
    if (tag == null || tag.start == 0) break;
    stem = stem.substring(0, tag.start).trimRight();
  }
  return stem == original || stem.isEmpty
      ? title
      : '$stem${suffix?.group(0) ?? ''}';
}

List<String> buildEditionLabels(
  String? edition, {
  String? fileName,
  String? publisher,
}) {
  final labels = <String>{...splitEditionValue(edition).map(_displayLabel)};
  if (fileName != null && fileName.isNotEmpty) {
    var base = fileName.replaceFirst(_fileExtension, '').trimRight();
    for (final match in _bracketed.allMatches(base)) {
      labels.addAll(
        splitEditionValue(
          match.group(1),
        ).map(_displayLabel).where(_isKnownFilenameTag),
      );
    }
    while (true) {
      final tag = _tagSuffix(base);
      if (tag == null) break;
      labels.addAll(tag.labels);
      base = base.substring(0, tag.start).trimRight();
    }
  }
  if (publisher?.trim() case final String name when name.isNotEmpty) {
    labels.add(_displayLabel(name));
  }
  return labels.toList(growable: false);
}

List<String> editionLabelsForEntry(
  LibraryEntry entry, {
  String? fallbackEdition,
  String? publisher,
  String? translator,
}) => _entryEdition(
  entry,
  fallbackEdition: fallbackEdition,
  publisher: publisher,
  translator: translator,
).visibleLabels;

typedef EditionIdentity = ({
  List<String> labels,
  String? publisher,
  String? translatorGroup,
});
typedef _EditionLabels = ({
  List<String> visibleLabels,
  String? publisher,
  String? translatorGroup,
});

EditionIdentity editionIdentityForEntry(LibraryEntry entry) =>
    _editionIdentity(_entryEdition(entry, inferFromTitle: false));

/// Edition choices use saved metadata only. Display tags elsewhere may infer
/// old filename hints; those hints cannot decide a user's reading edition.
({EditionIdentity identity, List<String> labels}) storedEditionMetadata(
  LibraryEntry entry,
) {
  final classified = entry.editionIsManual && entry.edition == null
      ? (visibleLabels: <String>[], publisher: null, translatorGroup: null)
      : _classifyEdition(
          buildEditionLabels(entry.edition),
          metadataPublisher: entry.editionPublisher,
          manual: entry.editionIsManual,
        );
  return (
    identity: _editionIdentity(classified),
    labels: List.unmodifiable(
      classified.visibleLabels.map(canonicalEditionQualifier),
    ),
  );
}

EditionIdentity editionIdentityForSource(String? edition, {String? fileName}) =>
    _editionIdentity(
      _classifyEdition(
        _mergeEditionHints(edition, directories: const [], fileName: fileName),
      ),
    );

EditionIdentity _editionIdentity(_EditionLabels edition) {
  final labels = edition.publisher == null
      ? {...edition.visibleLabels.map(canonicalEditionQualifier)}
      : {
          edition.publisher!,
          ...edition.visibleLabels
              .map(canonicalEditionQualifier)
              .where(_isSpecialEdition),
        };
  return (
    labels: labels.toList()..sort(),
    publisher: edition.publisher,
    translatorGroup: edition.translatorGroup,
  );
}

String? editionDisplayLabel(LibraryEntry entry) {
  final labels = editionIdentityForEntry(entry).labels;
  return labels.isEmpty
      ? null
      : labels.map(editionTagAccessibleLabel).join(' · ');
}

String? editionIdentityLabel(LibraryEntry entry) {
  final labels = editionIdentityForEntry(entry).labels;
  return labels.isEmpty ? null : labels.join(' · ');
}

_EditionLabels _entryEdition(
  LibraryEntry entry, {
  String? fallbackEdition,
  String? publisher,
  String? translator,
  bool inferFromTitle = true,
}) {
  if (entry.editionIsManual && entry.edition == null) {
    return (visibleLabels: const [], publisher: null, translatorGroup: null);
  }
  final fileName = entry.editionIsManual ? null : originalVolumeFilename(entry);
  final filenameEdition = entry.editionIsManual
      ? null
      : fileName != null
      ? ImportTitle.parse(fileName).edition
      : inferFromTitle
      ? fileEdition(entry)
      : null;
  final labels = _mergeEditionHints(
    entry.edition ?? fallbackEdition,
    directories: [?filenameEdition],
    fileName: fileName,
    publisher: entry.editionPublisher ?? publisher,
    translator: translator,
  );
  return _classifyEdition(
    labels,
    metadataPublisher: entry.editionPublisher ?? publisher,
    translator: translator,
    manual: entry.editionIsManual,
  );
}

_EditionLabels _classifyEdition(
  List<String> labels, {
  String? metadataPublisher,
  String? translator,
  bool manual = false,
}) {
  final isFan = labels.contains('民间');
  final credited = translator?.trim();
  final namedPublisher = labels
      .where((label) => _translationName(label) == null)
      .map(_publisherName)
      .where(_isPublisher)
      .firstOrNull;
  final sourcePublisher = metadataPublisher?.trim() ?? '';
  final knownPublisher = isFan
      ? null
      : manual && namedPublisher != null
      ? namedPublisher
      : sourcePublisher.isEmpty
      ? namedPublisher
      : _publisherName(sourcePublisher);
  final groups = <String>{};
  final visible = <String>{};
  for (final label in labels) {
    final canonical = canonicalEditionQualifier(label);
    final credit = _translationName(label);
    final isCredit = credit != null || label == credited;
    if (knownPublisher != null &&
        (_isPublisher(canonical) || _publisherName(label) == knownPublisher)) {
      if (_publisherName(label) == knownPublisher) visible.add(knownPublisher);
      continue;
    }
    final ordinaryTag =
        editionMarkets.contains(canonical) ||
        _editionLanguages.contains(canonical) ||
        _fileQualifiers.contains(canonical) ||
        _ordinaryEditions.contains(canonical) ||
        _isSpecialEdition(canonical);
    if (isFan && (isCredit || (!ordinaryTag && !_isPublisher(canonical)))) {
      final group = credit ?? label;
      groups.add(group);
      visible.add(group);
    } else if (!isCredit && (knownPublisher == null || ordinaryTag)) {
      visible.add(label);
    }
  }
  if (isFan && credited != null && credited.isNotEmpty && groups.isEmpty) {
    groups.add(credited);
    visible.add(credited);
  }
  if (knownPublisher != null) visible.add(knownPublisher);
  return (
    visibleLabels: visible.toList(growable: false),
    publisher: knownPublisher,
    translatorGroup: groups.isEmpty
        ? null
        : (groups.toList()..sort()).join(' · '),
  );
}

/// Keep file credits separate from editions unless the source is explicitly
/// classified as a fan translation. Existing edition tags carry the fan label
/// to offline devices in the same form as manually assigned groups.
String? editionWithSourceTranslation(
  String? edition, {
  required String? fileName,
  required String? translator,
}) {
  final group = translator?.replaceAll(RegExp(r'[·、,/，|｜;；+＋\n]+'), ' ').trim();
  if (group == null || group.isEmpty) return edition;
  final labels = buildEditionLabels(edition, fileName: fileName);
  if (!labels.contains('民间') ||
      labels.any(
        (label) => label == group || _translationName(label) != null,
      )) {
    return edition;
  }
  final translated = [
    ?edition,
    if (!buildEditionLabels(edition).contains('民间')) '民间',
    '译者：$group',
  ].join(' · ');
  return translated.length > 80
      ? edition
      : normalizeDocumentEdition(translated);
}

Map<String, Object> nativeEditionTag(String label) {
  final tone = _tonesByLabel[label] ?? _Tone.slate;
  return {
    'label': editionTagAccessibleLabel(label),
    'displayLabel': editionTagDisplayLabel(label),
    'light': tone.light,
    'dark': tone.dark,
  };
}

class EditionTags extends StatelessWidget {
  const EditionTags({
    super.key,
    this.edition,
    this.fileName,
    this.publisher,
    this.compact = false,
  }) : labels = null;

  const EditionTags.labels(this.labels, {super.key, this.compact = false})
    : edition = null,
      fileName = null,
      publisher = null;

  factory EditionTags.fromEntry(
    LibraryEntry entry, {
    Key? key,
    bool compact = false,
  }) => EditionTags.labels(
    editionLabelsForEntry(entry),
    key: key,
    compact: compact,
  );

  final String? edition, fileName, publisher;
  final List<String>? labels;
  final bool compact;
  static const _spacing = 4.0;

  @override
  Widget build(BuildContext context) {
    final tags =
        labels ??
        buildEditionLabels(edition, fileName: fileName, publisher: publisher);
    if (tags.isEmpty) return const SizedBox.shrink();
    Widget wrap(Iterable<String> visible) => Wrap(
      spacing: _spacing,
      runSpacing: _spacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [for (final label in visible) EditionTag(label: label)],
    );
    if (!compact) return wrap(tags);
    if (tags.length == 1) {
      final label = tags.single;
      final tag = EditionTag(label: label);
      return editionTagDisplayLabel(label) == label
          ? Tooltip(message: editionTagAccessibleLabel(label), child: tag)
          : tag;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        double width(String label) {
          painter.text = TextSpan(
            text: editionTagDisplayLabel(label),
            style: EditionTag.textStyle(context),
          );
          painter.layout();
          return painter.width.ceilToDouble() +
              EditionTag.horizontalPadding * 2;
        }

        final widths = tags.map(width).toList(growable: false);
        var remaining =
            widths.fold<double>(0, (sum, size) => sum + size) +
            (tags.length - 1) * _spacing;
        var shown = tags.length;
        while (shown > 1) {
          final hidden = tags.length - shown;
          final moreWidth = hidden == 0 ? 0 : width('+$hidden') + _spacing;
          if (remaining + moreWidth <= constraints.maxWidth) break;
          shown--;
          remaining -= widths[shown] + _spacing;
        }
        painter.dispose();

        if (shown == tags.length && remaining <= constraints.maxWidth) {
          return wrap(tags);
        }
        final visible = tags.take(shown);
        return Tooltip(
          message: tags.map(editionTagAccessibleLabel).join(' · '),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: EditionTag(label: visible.first)),
              for (final label in visible.skip(1)) ...[
                const SizedBox(width: _spacing),
                EditionTag(label: label),
              ],
              if (shown < tags.length) ...[
                const SizedBox(width: _spacing),
                Flexible(child: EditionTag(label: '+${tags.length - shown}')),
              ],
            ],
          ),
        );
      },
    );
  }
}

class EditionTag extends StatelessWidget {
  const EditionTag({
    super.key,
    required this.label,
    this.selected = true,
    this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  static const horizontalPadding = 6.0;

  static TextStyle textStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        height: 1.2,
      );

  @override
  Widget build(BuildContext context) {
    final displayLabel = editionTagDisplayLabel(label);
    final palette = CNPalette.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final tone = _tonesByLabel[label] ?? _Tone.slate;
    final foreground = !selected
        ? palette.textSecondary
        : contrast
        ? palette.textPrimary
        : Color(palette.dark ? tone.dark : tone.light);
    final fill = selected && !contrast
        ? foreground.withValues(alpha: palette.dark ? .17 : .11)
        : palette.hover;
    const radius = BorderRadius.all(Radius.circular(6));
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(
        color: contrast
            ? foreground
            : foreground.withValues(alpha: selected ? .25 : .17),
        width: contrast ? 1 : .6,
      ),
    );
    final text = Text(
      displayLabel,
      semanticsLabel: editionTagAccessibleLabel(label),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: textStyle(context).copyWith(color: foreground),
    );
    final Widget chip;
    if (onPressed != null) {
      chip = Semantics(
        toggled: selected,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: shape,
            side: shape.side,
            foregroundColor: foreground,
            backgroundColor: fill,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onPressed,
          child: text,
        ),
      );
    } else {
      chip = DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 2,
          ),
          child: text,
        ),
      );
    }
    return displayLabel == label
        ? chip
        : Tooltip(
            message: editionTagAccessibleLabel(label),
            triggerMode: TooltipTriggerMode.manual,
            excludeFromSemantics: true,
            child: chip,
          );
  }
}
