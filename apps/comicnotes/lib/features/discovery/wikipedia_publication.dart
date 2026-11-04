import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

enum WikipediaVolumeStatus { released, scheduled, unknown }

class WikipediaVolumeRecord {
  const WikipediaVolumeRecord({
    required this.volume,
    required this.status,
    this.date,
  });

  final int volume;
  final WikipediaVolumeStatus status;
  final String? date;

  Map<String, dynamic> toJson() => {
    'volume': volume,
    'status': status.name,
    if (date != null) 'date': date,
  };

  factory WikipediaVolumeRecord.fromJson(Map<String, dynamic> json) {
    return WikipediaVolumeRecord(
      volume: json['volume'] as int,
      status: WikipediaVolumeStatus.values.byName(json['status'] as String),
      date: json['date'] as String?,
    );
  }
}

class WikipediaPublicationRange {
  WikipediaPublicationRange({
    required List<String> section,
    required List<String> headers,
    required List<WikipediaVolumeRecord> records,
    String? anchor,
  }) : this._(
         section: section,
         headers: headers,
         records: records,
         anchor: anchor,
         summary: _releasedSummary(records),
       );

  WikipediaPublicationRange._({
    required List<String> section,
    required List<String> headers,
    required List<WikipediaVolumeRecord> records,
    required this.anchor,
    required (int?, int) summary,
  }) : section = List.unmodifiable(section),
       headers = List.unmodifiable(headers),
       records = List.unmodifiable(records),
       highestReleasedVolume = summary.$1,
       releasedCount = summary.$2;

  final List<String> section;
  final List<String> headers;
  final List<WikipediaVolumeRecord> records;
  final String? anchor;
  final int? highestReleasedVolume;
  final int releasedCount;

  String get key => _rangeKey(section, headers);
  String get label => headers.join(' → ');

  bool get isJapaneseOriginal {
    if (headers.length < 2 ||
        _headerKey(headers.last) != '發售日期' ||
        !section.map(_sectionKey).any(_publicationSections.contains) ||
        section.any(
          (part) =>
              _nonComicHeading.hasMatch(part) || _nonOrdinary.hasMatch(part),
        )) {
      return false;
    }
    final scope = headers.take(headers.length - 1);
    return scope.any(_japaneseMarket.hasMatch) &&
        !scope.any(
          (part) =>
              _otherMarket.hasMatch(part) ||
              _nonOrdinary.hasMatch(part) ||
              part.replaceAll(_ordinaryEdition, '').contains('版'),
        );
  }

  /// A standard release count requires numbered rows starting at 1 and a
  /// consecutive run of releases before any unknown or scheduled records.
  int? get japaneseVolumeCount {
    if (!isJapaneseOriginal) return null;
    final ordered = records.toList()
      ..sort((a, b) => a.volume.compareTo(b.volume));
    var released = 0;
    for (final (index, record) in ordered.indexed) {
      if (record.volume != index + 1) return null;
      if (record.status != WikipediaVolumeStatus.released) continue;
      if (released != index) return null;
      released++;
    }
    return released == 0 ? null : released;
  }

  Map<String, dynamic> toJson() => {
    'section': section,
    'headers': headers,
    if (anchor != null) 'anchor': anchor,
    'highestReleasedVolume': highestReleasedVolume,
    'releasedCount': releasedCount,
    'records': [for (final record in records) record.toJson()],
  };

  factory WikipediaPublicationRange.fromJson(Map<String, dynamic> json) {
    final records = [
      for (final record in json['records'] as List<dynamic>)
        WikipediaVolumeRecord.fromJson(record as Map<String, dynamic>),
    ];
    final count = json['releasedCount'] as int?;
    return WikipediaPublicationRange._(
      section: (json['section'] as List<dynamic>).cast<String>(),
      headers: (json['headers'] as List<dynamic>).cast<String>(),
      anchor: json['anchor'] as String?,
      records: records,
      summary: count == null
          ? _releasedSummary(records)
          : (json['highestReleasedVolume'] as int?, count),
    );
  }

  static (int?, int) _releasedSummary(List<WikipediaVolumeRecord> records) {
    final volumes = <int>{};
    int? highest;
    for (final record in records) {
      if (record.status != WikipediaVolumeStatus.released) continue;
      volumes.add(record.volume);
      if (highest == null || record.volume > highest) highest = record.volume;
    }
    return (highest, volumes.length);
  }
}

class WikipediaPublicationParse {
  WikipediaPublicationParse({
    required List<WikipediaPublicationRange> ranges,
    required List<String> reasons,
  }) : ranges = List.unmodifiable(ranges),
       reasons = List.unmodifiable(reasons);

  final List<WikipediaPublicationRange> ranges;
  final List<String> reasons;
}

class WikipediaPublicationParser {
  static WikipediaPublicationParse parse(
    String html, {
    required DateTime today,
  }) {
    final headings = <int, ({String label, String? anchor})>{};
    final ranges = <WikipediaPublicationRange>[];
    final seenKeys = <String>{};
    final duplicateKeys = <String>{};
    final unqualifiedSections = <String>{};
    final ambiguousSections = <String>{};
    final reasons = <String>{};
    final japan = today.toUtc().add(const Duration(hours: 9));
    final currentDay = DateTime.utc(japan.year, japan.month, japan.day);

    final document = html_parser.parseFragment(html);
    for (final element in document.querySelectorAll(
      'h1,h2,h3,h4,h5,h6,table',
    )) {
      if (_insideTable(element)) continue;
      if (element.localName != 'table') {
        final level = int.parse(element.localName!.substring(1));
        headings.removeWhere((key, _) => key >= level);
        headings[level] = (
          label: _text(element),
          anchor:
              element.attributes['id'] ??
              element.querySelector('.mw-headline[id]')?.attributes['id'],
        );
        continue;
      }

      final section = headings.values.map((entry) => entry.label).toList();
      final semanticSection = section.map(_sectionKey).toList();
      final publication = semanticSection.indexWhere(
        _publicationSections.contains,
      );
      if (publication < 0 ||
          semanticSection
              .skip(publication + 1)
              .any((title) => !_publicationSections.contains(title)) ||
          section.any(
            (title) =>
                title.isEmpty ||
                title.length > 160 ||
                _nonComicHeading.hasMatch(title),
          )) {
        continue;
      }

      final caption = element.children
          .where((child) => child.localName == 'caption')
          .firstOrNull;
      final captionLabel = caption == null ? '' : _text(caption);
      final captionTitle = _sectionKey(captionLabel);
      if (captionTitle.isNotEmpty &&
          !_publicationSections.contains(captionTitle)) {
        continue;
      }

      final candidateSection =
          _comicSections.contains(captionTitle) &&
              !semanticSection.contains(captionTitle)
          ? [...section, captionLabel]
          : section;
      final sectionLabel = candidateSection.join(' → ');
      final rows = element.querySelectorAll('tr');
      if (element.querySelector('table') != null) {
        reasons.add('$sectionLabel 含有嵌套表格。');
        continue;
      }
      final grid = _expand(rows);
      final headerRows = rows
          .takeWhile(
            (row) =>
                row.children.isNotEmpty &&
                row.children.every((cell) => cell.localName == 'th'),
          )
          .length;
      if (grid == null || headerRows == 0 || headerRows == rows.length) {
        reasons.add('$sectionLabel 的表格行列无法可靠对齐。');
        continue;
      }

      final headerElements = grid.take(headerRows).expand((row) => row).toSet();
      if (grid
          .skip(headerRows)
          .any((row) => row.any(headerElements.contains))) {
        reasons.add('$sectionLabel 的表头与数据行交叠。');
        continue;
      }
      final headers = [
        for (var column = 0; column < grid.first.length; column++)
          {
            for (var row = 0; row < headerRows; row++) grid[row][column],
          }.map((cell) => _text(cell, includeImages: true)).toList(),
      ];
      final volumeColumns = [
        for (var column = 0; column < headers.length; column++)
          if (_volumeLabels.contains(headers[column].last)) column,
      ];
      if (volumeColumns.length != 1) {
        reasons.add('$sectionLabel 缺少唯一的卷号列。');
        continue;
      }
      final volumeColumn = volumeColumns.single;
      final data = grid.skip(headerRows).toList();
      final volumeLabels = [for (final row in data) _text(row[volumeColumn])];
      // A standalone unnumbered book does not identify a numbered manga scope.
      if (volumeLabels.length == 1 && volumeLabels.single == '全') {
        reasons.add('$sectionLabel 含有未编号的出版表。');
        continue;
      }
      final volumes = volumeLabels.map(_volume).toList();
      final ambiguousVolumes =
          volumes.any((volume) => volume == null) ||
          volumes.toSet().length != volumes.length ||
          data.any((row) => _isSharedCell(row[volumeColumn]));

      var foundDateHeader = false;
      for (var column = 0; column < headers.length; column++) {
        final path = headers[column];
        if (_headerKey(path.last) != '發售日期') continue;
        foundDateHeader = true;
        final label = '$sectionLabel · ${path.join(' → ')}';
        if (path.any((part) => part.isEmpty || part.length > 160)) {
          reasons.add('$sectionLabel 的发行日期列缺少明确的表头。');
          continue;
        }
        final key = _rangeKey(candidateSection, path);
        if (!seenKeys.add(key)) duplicateKeys.add(key);
        if (ambiguousVolumes) {
          reasons.add('$label 的卷号无法可靠区分。');
          continue;
        }
        final records = <WikipediaVolumeRecord>[];
        for (var index = 0; index < data.length; index++) {
          final cell = data[index][column];
          final value = _text(cell);
          final volume = volumes[index]!;
          final record = _parseRecord(value, volume, currentDay);
          // A shared rowspan can date several volumes, but a colspan cannot
          // assign a date to one publisher or edition.
          if (record == null ||
              (_isSharedCell(cell) &&
                  (record.date != null ||
                      record.status == WikipediaVolumeStatus.scheduled))) {
            reasons.add('$label 的第 $volume 卷日期无法可靠区分。');
            break;
          }
          records.add(record);
        }
        if (records.length != data.length) continue;
        if (records.every(
          (record) => record.status == WikipediaVolumeStatus.unknown,
        )) {
          reasons.add('$label 缺少完整的发行日期或明确的预定记录。');
          continue;
        }
        ranges.add(
          WikipediaPublicationRange(
            section: candidateSection,
            headers: path,
            records: records,
            anchor: headings.values.last.anchor,
          ),
        );
      }
      if (!foundDateHeader) {
        reasons.add('$sectionLabel 缺少明确的发行日期列。');
      } else if (!semanticSection.any(_comicSections.contains) &&
          !_comicSections.contains(captionTitle)) {
        final key = jsonEncode(semanticSection);
        if (!unqualifiedSections.add(key)) ambiguousSections.add(key);
      }
    }

    ranges.removeWhere((range) {
      final sectionLabel = range.section.join(' → ');
      if (duplicateKeys.contains(range.key)) {
        reasons.add('$sectionLabel · ${range.label} 的表头无法唯一定位。');
        return true;
      }
      if (ambiguousSections.contains(
        jsonEncode(range.section.map(_sectionKey).toList()),
      )) {
        reasons.add('$sectionLabel 有多张出版表，无法区分漫画单行本与其他书籍。');
        return true;
      }
      return false;
    });
    if (ranges.isEmpty && reasons.isEmpty) reasons.add('条目没有可识别的漫画出版表。');
    return WikipediaPublicationParse(ranges: ranges, reasons: reasons.toList());
  }
}

const _publicationSections = {'出版書籍', '出版資訊', '出版', ..._comicSections};
const _comicSections = {'漫畫', '單行本', '漫畫單行本'};
final _nonComicHeading = RegExp(r'小說|小说|畫集|画集|動畫|动画|相關書籍|相关书籍|公式[書书]|外[傳传]|番外');
final _japaneseMarket = RegExp(
  r'(?:^|[\s（(／/、・:：])(?:日本(?:版|國|国|地[區区])?|日版|Japan)(?=$|[\s）)／/、・:：])',
  caseSensitive: false,
);
final _otherMarket = RegExp(
  r'[臺台][灣湾版]|香港|港版|中[國国]|大[陸陆]|海外|中[文译譯]版|英[文語语]|[韓韩][文語语国國]|美[國国]|北美',
);
final _nonOrdinary = RegExp(
  r'限定|特[裝装製制別别典]|附[錄录]|付録|[電电]子|Kindle|e-?book|digital|文[庫库]|完全版|[愛爱]藏|典藏|豪[華华]|新[裝装]|重印|再版|重版|合[訂订本卷巻]',
  caseSensitive: false,
);
final _ordinaryEdition = RegExp(r'日本版|日版|普通版|通常版|[紙纸](?:本|[質质])?版|出版');
const _volumeLabels = {'卷數', '卷数', '卷號', '卷号', '冊數', '册数', '卷次'};

String _sectionKey(String text) => switch (_normalize(text)) {
  '出版书籍' => '出版書籍',
  '出版资讯' || '出版信息' || '出版資料' || '出版资料' => '出版資訊',
  '漫画' => '漫畫',
  '单行本' => '單行本',
  '漫画单行本' || '漫畫单行本' => '漫畫單行本',
  final value => value,
};

String _headerKey(String text) => switch (_normalize(text)) {
  '發售日' ||
  '发售日期' ||
  '发售日' ||
  '发行日期' ||
  '發行日期' ||
  '發行日' ||
  '发行日' ||
  '出版日期' => '發售日期',
  '普通版' => '通常版',
  final value => value,
};

String _rangeKey(List<String> section, List<String> headers) => jsonEncode([
  section.map(_sectionKey).toList(),
  headers.map(_headerKey).toList(),
]);

String _normalize(String value) =>
    value.trim().replaceAll(RegExp(r'[\s\u00a0]+'), ' ');

String _text(Element element, {bool includeImages = false}) {
  final copy = element.clone(true);
  for (final hidden in copy.querySelectorAll(
    'sup.reference,.mw-editsection,.sortkey,[hidden],script,style,template',
  )) {
    hidden.remove();
  }
  for (final br in copy.querySelectorAll('br')) {
    br.replaceWith(Text(' '));
  }
  for (final image in copy.querySelectorAll('img')) {
    final candidates = [
      image.attributes['alt'],
      image.attributes['title'],
      image.parent?.localName == 'a' ? image.parent?.attributes['title'] : null,
    ];
    final label = includeImages
        ? candidates
              .whereType<String>()
              .map(_normalize)
              .where((value) => value.isNotEmpty && !_imageFile.hasMatch(value))
              .firstOrNull
        : null;
    image.replaceWith(Text(label == null ? '' : ' $label '));
  }
  return _normalize(copy.text);
}

final _imageFile = RegExp(
  r'\.(?:svg|png|jpe?g|gif|webp)(?:$|[?#])',
  caseSensitive: false,
);

bool _insideTable(Element element) {
  for (var parent = element.parent; parent != null; parent = parent.parent) {
    if (parent.localName == 'table') return true;
  }
  return false;
}

List<List<Element>>? _expand(List<Element> rows) {
  if (rows.isEmpty) return null;
  const maxColumns = 64;
  final grid = List.generate(rows.length, (_) => <int, Element>{});
  for (var row = 0; row < rows.length; row++) {
    var column = 0;
    for (final cell in rows[row].children) {
      if (cell.localName != 'th' && cell.localName != 'td') return null;
      while (grid[row].containsKey(column)) {
        column++;
      }
      final height = int.tryParse(cell.attributes['rowspan'] ?? '1');
      final width = int.tryParse(cell.attributes['colspan'] ?? '1');
      if (height == null ||
          height < 1 ||
          height > rows.length - row ||
          width == null ||
          width < 1 ||
          width > maxColumns - column ||
          rows[row + height - 1].parent != rows[row].parent) {
        return null;
      }
      for (var y = row; y < row + height; y++) {
        for (var x = column; x < column + width; x++) {
          if (grid[y].containsKey(x)) return null;
          grid[y][x] = cell;
        }
      }
      column += width;
    }
  }
  final columns = grid.first.length;
  if (columns == 0 ||
      grid.any(
        (row) =>
            row.length != columns ||
            row.keys.any((column) => column >= columns),
      )) {
    return null;
  }
  return [
    for (final row in grid)
      [for (var column = 0; column < columns; column++) row[column]!],
  ];
}

bool _isSharedCell(Element cell) =>
    int.tryParse(cell.attributes['colspan'] ?? '1') != 1;

final _volumeNumber = RegExp(r'^(?:第\s*)?([0-9]+)(?:\s*[卷冊册])?$');
int? _volume(String text) {
  final match = _volumeNumber.firstMatch(text);
  final number = int.tryParse(match?.group(1) ?? '');
  return number != null && number > 0 ? number : null;
}

const _planned = r'(?:(?:発売|[發发][售行]|出版|刊行)\s*)?[預预予]定';
final _plannedPrefix = RegExp(
  '^(?:[（(]\\s*$_planned\\s*[）)]|$_planned(?:[於于])?)\\s*',
);
final _plannedSuffix = RegExp('\\s*(?:[（(]\\s*$_planned\\s*[）)]|$_planned)\$');
final _noExactDate = RegExp(
  r'^(?:[-—–－―]+|未定|尚未公布|尚未公佈|未公布|未公佈|未記錄|未记录|暫無|暂无|\d{4}(?:\s*年(?:\s*\d{1,2}\s*月)?)?|\d{4}-\d{2}|(?:ISBN|EAN)(?:-1[03])?\s*[:：]?\s*[\dXx-]+)?$',
  caseSensitive: false,
);
final _bareIsbn = RegExp(r'^97[89](?:[- ]?[0-9]){10}$');
final _fullChineseDate = RegExp(
  r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日$',
);
final _fullIsoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

WikipediaVolumeRecord? _parseRecord(String value, int volume, DateTime today) {
  final planned =
      _plannedPrefix.hasMatch(value) || _plannedSuffix.hasMatch(value);
  final dateText = value
      .replaceFirst(_plannedPrefix, '')
      .replaceFirst(_plannedSuffix, '');
  if (_noExactDate.hasMatch(dateText) || _bareIsbn.hasMatch(dateText)) {
    return WikipediaVolumeRecord(
      volume: volume,
      status: planned
          ? WikipediaVolumeStatus.scheduled
          : WikipediaVolumeStatus.unknown,
    );
  }
  final match =
      _fullChineseDate.firstMatch(dateText) ??
      _fullIsoDate.firstMatch(dateText);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (year == 0 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    return null;
  }
  final status = planned || date.isAfter(today)
      ? WikipediaVolumeStatus.scheduled
      : WikipediaVolumeStatus.released;
  return WikipediaVolumeRecord(
    volume: volume,
    status: status,
    date: date.toIso8601String().split('T').first,
  );
}
