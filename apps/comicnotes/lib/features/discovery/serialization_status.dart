// l10n-ignore-file
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:html/dom.dart';

/// Work-level evidence from an article's manga information box. Release rows,
/// volume counts and surrounding prose never establish serialization status.
class SerializationEvidence {
  const SerializationEvidence(this.status, this.field, this.value);

  final PublicationStatus status;
  final String field;
  final String value;

  String get label => switch (status) {
    PublicationStatus.ongoing => tr('连载中'),
    PublicationStatus.completed => tr('已完结'),
    PublicationStatus.unknown => tr('未知'),
  };

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'field': field,
    'value': value,
  };

  static SerializationEvidence? fromJson(Object? data) {
    if (data case {
      'status': final String status,
      'field': final String field,
      'value': final String value,
    }) {
      final parsed = PublicationStatus.fromName(status);
      if (parsed != PublicationStatus.unknown) {
        return SerializationEvidence(parsed, field, value);
      }
    }
    return null;
  }
}

SerializationEvidence? parseWikiSerialization(
  DocumentFragment document, {
  required DateTime today,
}) {
  final fields = wikiMangaInfoboxFields(document);
  return fields == null
      ? null
      : _fromFields({
          for (final (key, cell) in fields) key: _text(cell),
        }, today);
}

/// Returns the original manga fields in article order, preserving their markup.
List<(String, Element)>? wikiMangaInfoboxFields(
  DocumentFragment document, {
  bool primaryWikipediaOnly = false,
}) {
  final selector = primaryWikipediaOnly
      ? '.infobox,h2'
      : '.infobox,.moe-infobox';
  for (final box in document.querySelectorAll(selector)) {
    if (box.localName == 'h2') return null;
    final fields = <(String, Element)>[];
    if (box.classes.contains('moe-infobox')) {
      if (primaryWikipediaOnly) continue;
      // Moegirl also uses this box for novels. Verify the primary work type in
      // its adjacent introduction before reading the explicitly named field.
      var next = box.nextElementSibling;
      while (next != null && _text(next).isEmpty) {
        next = next.nextElementSibling;
      }
      if (next?.localName != 'p' || !_mangaIntroduction(_text(next!))) continue;
      final rows = box.localName == 'table'
          ? box.querySelectorAll('tr')
          : box.children;
      for (final row in rows) {
        if (row.children.length != 2) continue;
        fields.add((_text(row.children.first), row.children.last));
      }
    } else if (box.localName == 'table') {
      var manga = false;
      var foundManga = false;
      for (final row in box.querySelectorAll('tr')) {
        var owner = row.parent;
        while (owner != null && owner.localName != 'table') {
          owner = owner.parent;
        }
        if (owner != box) continue;
        final cells = row.children;
        if (cells.length == 1 && cells.single.attributes['colspan'] == '2') {
          final heading = _text(cells.single);
          if (RegExp(r'^(?:漫画|漫畫)(?:$|[：:])').hasMatch(heading)) {
            if (foundManga) break;
            if (primaryWikipediaOnly && _secondaryWork.hasMatch(heading)) {
              return null;
            }
            foundManga = manga = true;
          } else if (_otherMedium.hasMatch(heading)) {
            if (manga) break;
            if (primaryWikipediaOnly) return null;
          }
        } else if (manga && cells.length == 2) {
          fields.add((_text(cells.first), cells.last));
        }
      }
      if (!foundManga) continue;
    } else {
      continue;
    }
    return fields;
  }
  return null;
}

final _otherMedium = RegExp(
  r'^(?:電視|电视|电影|電影|[劇剧][場场]版|真人|実写|动画|動畫|テレビアニメ|アニメ|映画|小说|小說|輕小說|轻小说|遊戲|游戏|ゲーム|OVA|OAD)',
);
final _secondaryWork = RegExp(r'外[傳传]|前[傳传]|番外|[續续]作|衍生|改[編编]');

bool _mangaIntroduction(String text) {
  final statement = RegExp(r'(?:是|為|为|由)(.*)').firstMatch(text)?[1];
  if (statement == null) return false;
  final medium = RegExp(
    r'(?:漫画|漫畫)(?!家)|(?:轻小说|輕小說|小说|小說)(?!家)|(?:动画|動畫)(?!导演|導演)|游戏|遊戲',
  ).firstMatch(statement)?[0];
  return medium == '漫画' || medium == '漫畫';
}

SerializationEvidence? _fromFields(Map<String, String> fields, DateTime today) {
  for (final key in ['连载状态', '連載狀態', '連載状态', '连载狀態']) {
    final value = fields[key];
    if (value == null) continue;
    final status = _explicitStatus(value);
    return status == null ? null : SerializationEvidence(status, key, value);
  }
  for (final key in [
    '连载期间',
    '連載期間',
    '发表期间',
    '發表期間',
    '発表期間',
    if (fields.keys.any(
      (key) =>
          const {'连载网站', '連載網站', '连载杂志', '連載雜誌', '掲載誌', '掲載サイト'}.contains(key),
    )) ...[
      '出版期间',
      '出版期間',
    ],
    '连载结束',
    '連載結束',
  ]) {
    final value = fields[key];
    if (value == null || _paused.hasMatch(value)) continue;
    final parts = value.split(RegExp(r'[—－–〜～]|至|(?<=[年月日号號])-|\s+-\s+'));
    final end = parts.length == 2
        ? parts.last.trim()
        : (key == '连载结束' || key == '連載結束')
        ? value.trim()
        : null;
    if (end == null) continue;
    final status = _explicitStatus(end);
    if (status != null) return SerializationEvidence(status, key, value);
    final lastDay = _endOfPeriod(end);
    final now = today.toUtc();
    if (lastDay != null &&
        !lastDay.isAfter(DateTime.utc(now.year, now.month, now.day))) {
      return SerializationEvidence(PublicationStatus.completed, key, value);
    }
  }
  return null;
}

final _paused = RegExp(r'休止|休載|休载|停載|停载|暫停|暂停|中止|未定');

PublicationStatus? _explicitStatus(String value) {
  if (_paused.hasMatch(value)) return null;
  final label = value.replaceFirst(RegExp(r'\s*[（(].*[)）]$'), '').trim();
  return switch (label) {
    '连载中' ||
    '連載中' ||
    '出版中' ||
    '未完结' ||
    '未完結' ||
    '至今' ||
    '連載至今' => PublicationStatus.ongoing,
    '已完结' || '已完結' || '完结' || '完結' => PublicationStatus.completed,
    _ => null,
  };
}

DateTime? _endOfPeriod(String value) {
  final match = RegExp(
    r'^(\d{4})(?:年|-)(\d{1,2})(?:月|-)(?:(\d{1,2})日?)?(?:号|號)?$',
  ).firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.tryParse(match[3] ?? '');
  if (month < 1 || month > 12) return null;
  final result = day == null
      ? DateTime.utc(year, month + 1, 0)
      : DateTime.utc(year, month, day);
  return result.year == year && result.month == month ? result : null;
}

String _text(Element element) {
  final copy = element.clone(true);
  for (final note in copy.querySelectorAll(
    'sup, .reference, .mw-editsection',
  )) {
    note.remove();
  }
  return copy.text.replaceAll(RegExp(r'\s+'), ' ').trim();
}
