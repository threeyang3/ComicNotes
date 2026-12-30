import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart'
    show validEditorialIsbn;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'serialization_status.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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

class WikipediaVolumeCountEvidence {
  const WikipediaVolumeCountEvidence(this.count, this.field, this.value);

  final int count;
  final String field, value;

  Map<String, dynamic> toJson() => {
    'count': count,
    'field': field,
    'value': value,
  };

  static WikipediaVolumeCountEvidence? fromJson(Object? data) => switch (data) {
    {
      'count': final int count,
      'field': final String field,
      'value': final String value,
    }
        when count > 0 && field.isNotEmpty && value.isNotEmpty =>
      WikipediaVolumeCountEvidence(count, field, value),
    _ => null,
  };
}

class WikipediaPublicationRange {
  WikipediaPublicationRange({
    required List<String> section,
    required List<String> headers,
    required List<WikipediaVolumeRecord> records,
    String? anchor,
    String? japanesePublisher,
  }) : this._(
         section: section,
         headers: headers,
         records: records,
         anchor: anchor,
         japanesePublisher: japanesePublisher,
         summary: _releasedSummary(records),
       );

  WikipediaPublicationRange.fromInfobox(WikipediaVolumeCountEvidence evidence)
    : this._(
        section: [tr('漫画信息框')],
        headers: [tr('日本原版普通单行本'), tr('卷数')],
        records: const [],
        anchor: null,
        japanesePublisher: null,
        summary: (null, 0),
        reportedCount: evidence,
      );

  WikipediaPublicationRange._({
    required List<String> section,
    required List<String> headers,
    required List<WikipediaVolumeRecord> records,
    required this.anchor,
    required this.japanesePublisher,
    required (int?, int) summary,
    this.reportedCount,
  }) : section = List.unmodifiable(section),
       headers = List.unmodifiable(headers),
       records = List.unmodifiable(records),
       highestReleasedVolume = summary.$1,
       releasedCount = summary.$2;

  final List<String> section;
  final List<String> headers;
  final List<WikipediaVolumeRecord> records;
  final String? anchor;
  final String? japanesePublisher;
  final int? highestReleasedVolume;
  final int releasedCount;
  final WikipediaVolumeCountEvidence? reportedCount;

  String get key => reportedCount == null
      ? _rangeKey(section, headers, japanesePublisher)
      : 'manga-infobox-count';
  String get label => headers.join(' → ');

  bool get isJapaneseOriginal {
    if (reportedCount != null) return true;
    if (headers.length < 2 ||
        _headerKey(headers.last) != '發售日期' || // l10n-ignore
        !section.map(_sectionKey).any(_publicationSections.contains) ||
        section.any(
          (part) =>
              _nonComicHeading.hasMatch(part) || _nonOrdinary.hasMatch(part),
        )) {
      return false;
    }
    final scope = headers.take(headers.length - 1);
    final supportedLanguageEdition =
        japanesePublisher?.isNotEmpty == true && scope.contains('日文版');
    return (scope.any(_japaneseMarket.hasMatch) || supportedLanguageEdition) &&
        !scope.any(
          (part) =>
              _otherMarket.hasMatch(part) ||
              _nonOrdinary.hasMatch(part) ||
              (part
                      .replaceAll(_ordinaryEdition, '')
                      .contains('版') && // l10n-ignore
                  !(supportedLanguageEdition && part == '日文版')),
        );
  }

  /// A standard release count requires numbered rows starting at 1 and a
  /// consecutive run of releases before any unknown or scheduled records.
  int? get japaneseVolumeCount {
    if (reportedCount case final evidence?) return evidence.count;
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
    if (japanesePublisher != null) 'japanesePublisher': japanesePublisher,
    if (reportedCount case final evidence?) 'reportedCount': evidence.toJson(),
    'highestReleasedVolume': highestReleasedVolume,
    'releasedCount': releasedCount,
    'records': [for (final record in records) record.toJson()],
  };

  factory WikipediaPublicationRange.fromJson(Map<String, dynamic> json) {
    if (WikipediaVolumeCountEvidence.fromJson(json['reportedCount'])
        case final evidence?) {
      return WikipediaPublicationRange.fromInfobox(evidence);
    }
    final records = [
      for (final record in json['records'] as List<dynamic>)
        WikipediaVolumeRecord.fromJson(record as Map<String, dynamic>),
    ];
    final count = json['releasedCount'] as int?;
    return WikipediaPublicationRange._(
      section: (json['section'] as List<dynamic>).cast<String>(),
      headers: (json['headers'] as List<dynamic>).cast<String>(),
      anchor: json['anchor'] as String?,
      japanesePublisher: json['japanesePublisher'] as String?,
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
    this.serialization,
    this.japaneseFirstVolumeIsbn,
  }) : ranges = List.unmodifiable(ranges),
       reasons = List.unmodifiable(reasons);

  final List<WikipediaPublicationRange> ranges;
  final List<String> reasons;
  final SerializationEvidence? serialization;
  final String? japaneseFirstVolumeIsbn;
}

class WikipediaPublicationParser {
  static WikipediaPublicationParse parse(
    String html, {
    required DateTime today,
    bool japaneseWikipedia = false,
  }) {
    final headings = <int, ({String label, String? anchor})>{};
    final ranges = <WikipediaPublicationRange>[];
    final coverIsbns = <WikipediaPublicationRange, String>{};
    var conflictingOrdinals = false;
    final seenKeys = <String>{};
    final duplicateKeys = <String>{};
    final unqualifiedSections = <String>{};
    final ambiguousSections = <String>{};
    final reasons = <String>{};
    final japan = today.toUtc().add(const Duration(hours: 9));
    final currentDay = DateTime.utc(japan.year, japan.month, japan.day);

    final document = html_parser.parseFragment(html);
    for (final element in document.querySelectorAll(
      japaneseWikipedia
          ? 'h1,h2,h3,h4,h5,h6,table,ol,ul'
          : 'h1,h2,h3,h4,h5,h6,table',
    )) {
      if (_insideTable(element)) continue;
      if (element.localName != 'table' &&
          element.localName != 'ol' &&
          element.localName != 'ul') {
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
                _nonComicHeading.hasMatch(title) ||
                (japaneseWikipedia && _nonOrdinary.hasMatch(title)),
          )) {
        continue;
      }

      if (japaneseWikipedia && _otherEditionIntro(element)) continue;
      if (element.localName == 'ol' || element.localName == 'ul') {
        if (_insideList(element)) continue;
        final parsed = _parseJapaneseList(
          element,
          section: section,
          anchor: headings.values.last.anchor,
          today: currentDay,
          onConflict: () => conflictingOrdinals = true,
        );
        if (parsed != null) {
          final (listRange, isbn) = parsed;
          if (isbn != null) coverIsbns[listRange] = isbn;
          final key = _rangeKey(listRange.section, listRange.headers);
          if (!seenKeys.add(key)) duplicateKeys.add(key);
          ranges.add(listRange);
        }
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
        reasons.add(
          trf('{sectionLabel} 含有嵌套表格。', {'sectionLabel': sectionLabel}),
        );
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
        reasons.add(
          trf('{sectionLabel} 的表格行列无法可靠对齐。', {'sectionLabel': sectionLabel}),
        );
        continue;
      }

      final headerElements = grid.take(headerRows).expand((row) => row).toSet();
      if (grid
          .skip(headerRows)
          .any((row) => row.any(headerElements.contains))) {
        reasons.add(
          trf('{sectionLabel} 的表头与数据行交叠。', {'sectionLabel': sectionLabel}),
        );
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
        reasons.add(
          trf('{sectionLabel} 缺少唯一的卷号列。', {'sectionLabel': sectionLabel}),
        );
        continue;
      }
      final volumeColumn = volumeColumns.single;
      final data = grid.skip(headerRows).toList();
      if (japaneseWikipedia &&
          data.any(
            (row) => row.any((cell) => _nonOrdinary.hasMatch(_text(cell))),
          )) {
        continue;
      }
      final volumeLabels = [for (final row in data) _text(row[volumeColumn])];
      // A standalone unnumbered book does not identify a numbered manga scope.
      if (volumeLabels.length == 1 && volumeLabels.single == '全') {
        // l10n-ignore
        reasons.add(
          trf('{sectionLabel} 含有未编号的出版表。', {'sectionLabel': sectionLabel}),
        );
        continue;
      }
      final volumes = volumeLabels.map(_volume).toList();
      final ambiguousVolumes =
          volumes.any((volume) => volume == null) ||
          volumes.toSet().length != volumes.length ||
          data.any((row) => _isSharedCell(row[volumeColumn]));

      var foundDateHeader = false;
      for (var column = 0; column < headers.length; column++) {
        final rawPath = headers[column];
        if (_headerKey(rawPath.last) != '發售日期') continue; // l10n-ignore
        final path =
            japaneseWikipedia &&
                rawPath.length == 1 &&
                !candidateSection.any(_otherMarket.hasMatch)
            ? ['日本版', ...rawPath] // l10n-ignore
            : rawPath;
        foundDateHeader = true;
        final label = '$sectionLabel · ${path.join(' → ')}';
        if (path.any((part) => part.isEmpty || part.length > 160)) {
          reasons.add(
            trf('{sectionLabel} 的发行日期列缺少明确的表头。', {
              'sectionLabel': sectionLabel,
            }),
          );
          continue;
        }
        final key = _rangeKey(candidateSection, path);
        if (!seenKeys.add(key)) duplicateKeys.add(key);
        if (ambiguousVolumes) {
          reasons.add(trf('{label} 的卷号无法可靠区分。', {'label': label}));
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
            reasons.add(
              trf('{label} 的第 {volume} 卷日期无法可靠区分。', {
                'label': label,
                'volume': volume,
              }),
            );
            break;
          }
          records.add(record);
        }
        if (records.length != data.length) continue;
        if (records.every(
          (record) => record.status == WikipediaVolumeStatus.unknown,
        )) {
          reasons.add(trf('{label} 缺少完整的发行日期或明确的预定记录。', {'label': label}));
          continue;
        }
        final japanesePublisher =
            path.contains('日文版') &&
                _hasJapaneseIsbns(grid, headerRows, headers, column, records)
            ? _adjacentJapanesePublisher(element, candidateSection)
            : null;
        final range = WikipediaPublicationRange(
          section: candidateSection,
          headers: path,
          records: records,
          anchor: headings.values.last.anchor,
          japanesePublisher: japanesePublisher,
        );
        ranges.add(range);
        if (japaneseWikipedia && range.isJapaneseOriginal) {
          final first = records.indexWhere((record) => record.volume == 1);
          if (first >= 0) {
            final row = data[first]
                .toSet()
                .map((cell) => _text(cell))
                .join(' ');
            final isbn = _ordinaryJapaneseIsbn(row);
            if (isbn != null) coverIsbns[range] = isbn;
          }
        }
      }
      if (!foundDateHeader) {
        reasons.add(
          trf('{sectionLabel} 缺少明确的发行日期列。', {'sectionLabel': sectionLabel}),
        );
      } else if (!semanticSection.any(_comicSections.contains) &&
          !_comicSections.contains(captionTitle)) {
        final key = jsonEncode(semanticSection);
        if (!unqualifiedSections.add(key)) ambiguousSections.add(key);
      }
    }

    ranges.removeWhere((range) {
      final sectionLabel = range.section.join(' → ');
      if (duplicateKeys.contains(_rangeKey(range.section, range.headers))) {
        reasons.add(
          trf('{sectionLabel} · {rangeLabel} 的表头无法唯一定位。', {
            'sectionLabel': sectionLabel,
            'rangeLabel': range.label,
          }),
        );
        return true;
      }
      if (ambiguousSections.contains(
        jsonEncode(range.section.map(_sectionKey).toList()),
      )) {
        reasons.add(
          trf('{sectionLabel} 有多张出版表，无法区分漫画单行本与其他书籍。', {
            'sectionLabel': sectionLabel,
          }),
        );
        return true;
      }
      return false;
    });
    final ordinary = ranges.where((range) => range.isJapaneseOriginal).toList();
    final hasCount = ordinary.any((range) => range.japaneseVolumeCount != null);
    final infobox = japaneseWikipedia || !hasCount
        ? _infoboxCount(
            document,
            currentDay,
            japaneseWikipedia: japaneseWikipedia,
          )
        : null;
    if (conflictingOrdinals) {
      ranges.removeWhere((range) => range.isJapaneseOriginal);
      reasons.add(tr('日版卷次不明确，请核对。'));
    } else if (japaneseWikipedia && ordinary.isNotEmpty) {
      // A partial list beginning at e.g. volume 7 is not proof of one release.
      // Keep its actual volume numbers for review. Never silently substitute
      // an infobox count when an ordinary listing conflicts with it.
      final counts = {
        for (final range in ordinary) ?range.japaneseVolumeCount,
        ?infobox?.count,
      };
      if (counts.length > 1 ||
          infobox != null &&
              ordinary.any(
                (range) => range.records.any(
                  (row) =>
                      row.status == WikipediaVolumeStatus.released &&
                      row.volume > infobox.count,
                ),
              )) {
        ranges.removeWhere((range) => range.isJapaneseOriginal);
        reasons.add(tr('日版卷数与书目信息不一致，请核对。'));
      } else if (!hasCount) {
        reasons.add(tr('日版卷次不明确，请核对。'));
      }
    } else if (!hasCount && infobox != null) {
      ranges.add(WikipediaPublicationRange.fromInfobox(infobox));
    }
    final confirmed = ranges
        .where((r) => r.japaneseVolumeCount != null)
        .singleOrNull;
    if (ranges.isEmpty && reasons.isEmpty) {
      reasons.add(tr('条目没有可识别的漫画出版表或明确卷数。'));
    }
    return WikipediaPublicationParse(
      ranges: ranges,
      reasons: reasons.toList(),
      serialization: parseWikiSerialization(document, today: today),
      japaneseFirstVolumeIsbn: coverIsbns[confirmed],
    );
  }
}

const _publicationSections = {
  '出版書籍',
  '出版資訊',
  '出版',
  '書誌情報', // l10n-ignore
  '既刊一覧', // l10n-ignore
  ..._comicSections,
}; // l10n-ignore
const _comicSections = {'漫畫', '單行本', '漫畫單行本', '単行本'}; // l10n-ignore
final _nonComicHeading = RegExp(
  r'小說|小説|小说|畫集|画集|動畫|アニメ|动画|相關書籍|関連書籍|相关书籍|公式[書书ガイド]|ファンブック|ガイドブック|外[傳传]|前[傳传]|番外|衍生作品|スピンオフ', // l10n-ignore
);
final _japaneseMarket = RegExp(
  r'(?:^|[\s（(／/、・:：])(?:日本(?:版|國|国|地[區区])?|日版|Japan)(?=$|[\s）)／/、・:：])', // l10n-ignore
  caseSensitive: false,
);
final _otherMarket = RegExp(
  r'[臺台][灣湾版]|香港|港版|中[國国]|大[陸陆]|海外|中[文译譯]版|英[文語语]|[韓韩][文語语国國]|美[國国]|北美', // l10n-ignore
);
final _nonOrdinary = RegExp(
  r'限定|特[裝装製制別别典]|附[錄录]|付録|[電电]子|Kindle|e-?book|digital|文[庫库]|完全版|[愛爱]藏|愛蔵|典藏|豪[華华]|新[裝装]|重印|再版|重版|再[編编]|[復复]刻|合[訂订本卷巻]|ワイド版|コンビニ|廉価版', // l10n-ignore
  caseSensitive: false,
);
const _countFields = {
  '卷數',
  '卷数',
  '巻数', // l10n-ignore
  '冊數',
  '册数',
  '單行本冊數',
  '单行本册数',
}; // l10n-ignore
final _otherCountMarket = RegExp(
  r'[馬马][來来][西西亚亞]|新加坡|泰[國国]|越南|印尼|菲律[賓宾]|法[國国语語文]|德[國国语語文]|俄[國国语語文]|意大利|加拿大|澳洲', // l10n-ignore
);
final _japanCountPrefix = RegExp(
  r'^(?:日本(?:版|[國国]|地[區区])?|日版)(?:\s*[:：]\s*|\s+)', // l10n-ignore
);
final _japanCountSuffix = RegExp(
  r'\s*[（(](?:日本(?:版|[國国])?|日版)[）)]\s*$', // l10n-ignore
); // l10n-ignore
final _countNumber = RegExp(
  r'^(?:(?:普通版|通常版|[單单]行本)\s*[:：]?\s*)?(?:全|共|已(?:出版|[發发]行)|既刊)?\s*(\d{1,4})\s*[卷巻冊册]\s*(?:[（(]([^()（）]{1,80})[）)])?[。. ]*$', // l10n-ignore
);
final _countDate = RegExp(
  r'^(?:(?:截至|截止(?:到)?|[於于])\s*)?(\d{4})年(?:\s*(\d{1,2})月(?:\s*(\d{1,2})日)?)?\s*(?:[現现]在|目前|出版|[發发]行)?$', // l10n-ignore
);
final _japaneseMangaIntro = RegExp(r'日本[^。！？]{0,120}(?:漫畫|漫画)'); // l10n-ignore

WikipediaVolumeCountEvidence? _infoboxCount(
  DocumentFragment document,
  DateTime today, {
  bool japaneseWikipedia = false,
}) {
  final fields = wikiMangaInfoboxFields(document, primaryWikipediaOnly: true);
  if (fields == null) return null;
  final rows = [
    for (final (field, cell) in fields)
      if (_countFields.contains(field))
        for (final line in _valueLines(cell))
          if (!_otherMarket.hasMatch(line) &&
              !_otherCountMarket.hasMatch(line) &&
              !_nonOrdinary.hasMatch(line) &&
              !_nonComicHeading.hasMatch(line))
            (field, line),
  ];
  final japanese = rows
      .where((row) => _japaneseMarket.hasMatch(row.$2))
      .toList();
  final candidates = japanese.isNotEmpty ? japanese : rows;
  if (japanese.isEmpty &&
      (rows.length != 1 ||
          (!japaneseWikipedia &&
              !_hasJapaneseMangaContext(document, fields)))) {
    return null;
  }
  WikipediaVolumeCountEvidence? evidence;
  for (final (field, line) in candidates) {
    final text = _numberText(
      line,
    ).replaceFirst(_japanCountPrefix, '').replaceFirst(_japanCountSuffix, '');
    final match = _countNumber.firstMatch(text);
    final count = int.tryParse(match?[1] ?? '');
    final date = match?[2];
    if (line.length > 160 ||
        count == null ||
        count < 1 ||
        date != null && !_reportedDatePassed(date, today) ||
        evidence != null && count != evidence.count) {
      return null;
    }
    evidence ??= WikipediaVolumeCountEvidence(count, field, line);
  }
  return evidence;
}

bool _hasJapaneseMangaContext(
  DocumentFragment document,
  List<(String, Element)> fields,
) {
  for (final (field, cell) in fields) {
    if (const {'出版社', '出版商'}.contains(field) && // l10n-ignore
        _valueLines(cell).any(_japaneseMarket.hasMatch)) {
      return true;
    }
  }
  final introduction = document
      .querySelectorAll('p,h2')
      .where((element) => !_insideTable(element))
      .takeWhile((element) => element.localName != 'h2')
      .map(_text)
      .where((paragraph) => paragraph.isNotEmpty)
      .firstOrNull;
  return introduction != null && _japaneseMangaIntro.hasMatch(introduction);
}

List<String> _valueLines(Element element) {
  const breakMarker = '\u241e';
  final copy = element.clone(true);
  for (final hidden in copy.querySelectorAll(
    '[style*="display:none"],[style*="display: none"]',
  )) {
    hidden.remove();
  }
  for (final item in copy.querySelectorAll('li,dd')) {
    item.append(Text(breakMarker));
  }
  for (final br in copy.querySelectorAll('br')) {
    br.replaceWith(Text(breakMarker));
  }
  return _text(copy, includeImages: true)
      .split(breakMarker)
      .map(_normalize)
      .where((line) => line.isNotEmpty)
      .toList();
}

bool _reportedDatePassed(String value, DateTime today) {
  final date = _countDate.firstMatch(value.trim());
  if (date == null) return false;
  final year = int.parse(date[1]!);
  final month = int.tryParse(date[2] ?? '') ?? 1;
  final day = int.tryParse(date[3] ?? '') ?? 1;
  final result = DateTime.utc(year, month, day);
  return result.year == year &&
      result.month == month &&
      result.day == day &&
      !result.isAfter(today);
}

final _ordinaryEdition = RegExp(
  r'日本版|日版|普通版|通常版|[紙纸](?:本|[質质])?版|出版', // l10n-ignore
); // l10n-ignore
const _volumeLabels = {
  '卷數',
  '卷数',
  '巻数', // l10n-ignore
  '卷號', // l10n-ignore
  '卷号',
  '冊數',
  '册数',
  '卷次', // l10n-ignore
  '卷',
  '巻', // l10n-ignore
}; // l10n-ignore
const _originalComicHeadings = {
  // l10n-ignore
  '原作介紹', // l10n-ignore
  '原作介绍', // l10n-ignore
  '原作簡介', // l10n-ignore
  '原作简介', // l10n-ignore
  '原作漫畫', // l10n-ignore
  '原作漫画', // l10n-ignore
  ..._comicSections,
};
final _publisherStatement = RegExp(
  r'(?:^|[。；;])\s*日文版\s*由\s*([^\s，,。；;][^，,。；;]{0,39}?)\s*出版(?=$|[，,。；;])', // l10n-ignore
);
final _isbn = RegExp(
  r'(?:^|[^0-9])97[89][- ]?([0-9])(?:[- ]?[0-9]){9}(?![0-9])',
);

String? _adjacentJapanesePublisher(Element table, List<String> section) {
  if (section.length < 2 ||
      !_originalComicHeadings.contains(_sectionKey(section.first)) ||
      !section.skip(1).map(_sectionKey).every(_publicationSections.contains)) {
    return null;
  }
  // Some publication tables wrap the table itself in a <small> element.
  final parent = table.parent;
  final scope = parent?.localName == 'small' && parent!.children.length == 1
      ? parent
      : table;
  var previous = scope.previousElementSibling;
  if (previous?.localName == 'p' && _text(previous!).isEmpty) {
    previous = previous.previousElementSibling;
  }
  if (previous == null || !{'p', 'ul', 'ol'}.contains(previous.localName)) {
    return null;
  }
  final statements = previous.localName == 'p' ? [previous] : previous.children;
  final publishers = {
    for (final statement in statements)
      for (final match in _publisherStatement.allMatches(_text(statement)))
        match.group(1)!.trim(),
  };
  return publishers.length == 1 ? publishers.single : null;
}

bool _hasJapaneseIsbns(
  List<List<Element>> grid,
  int headerRows,
  List<List<String>> headers,
  int dateColumn,
  List<WikipediaVolumeRecord> records,
) {
  final isbnColumn = dateColumn + 1;
  // The ISBN must belong to the same edition as the date, and its Japanese
  // registration group corroborates the adjacent publisher statement.
  if (isbnColumn == headers.length ||
      headers[isbnColumn].last.toUpperCase() != 'ISBN' ||
      !grid
          .take(headerRows - 1)
          .every((row) => identical(row[dateColumn], row[isbnColumn]))) {
    return false;
  }
  var hasReleased = false;
  for (final (index, record) in records.indexed) {
    if (record.status != WikipediaVolumeStatus.released) continue;
    final isbn = grid[headerRows + index][isbnColumn];
    final groups = _isbn.allMatches(_numberText(_text(isbn)));
    if (_isSharedCell(isbn) ||
        groups.isEmpty ||
        groups.any((match) => match.group(1) != '4')) {
      return false;
    }
    hasReleased = true;
  }
  return hasReleased;
}

String _sectionKey(String text) => switch (_normalize(text)) {
  '出版书籍' => '出版書籍', // l10n-ignore
  '出版资讯' || '出版信息' || '出版資料' || '出版资料' => '出版資訊', // l10n-ignore
  '漫画' => '漫畫', // l10n-ignore
  '单行本' => '單行本', // l10n-ignore
  '単行本' => '単行本', // l10n-ignore
  '書誌情報' => '書誌情報', // l10n-ignore
  '既刊一覧' => '既刊一覧', // l10n-ignore
  '漫画单行本' || '漫畫单行本' => '漫畫單行本', // l10n-ignore
  final value => value,
};

String _headerKey(String text) => switch (_normalize(text)) {
  '發售日' || // l10n-ignore
  '发售日期' || // l10n-ignore
  '发售日' || // l10n-ignore
  '発売日' || // l10n-ignore
  '初版発行日' || // l10n-ignore
  '発行日' || // l10n-ignore
  '发行日期' || // l10n-ignore
  '發行日期' || // l10n-ignore
  '發行日' || // l10n-ignore
  '发行日' || // l10n-ignore
  '出版日期' => '發售日期', // l10n-ignore
  '普通版' => '通常版', // l10n-ignore
  final value => value,
};

String _rangeKey(
  List<String> section,
  List<String> headers, [
  String? japanesePublisher,
]) => jsonEncode([
  section.map(_sectionKey).toList(),
  headers.map(_headerKey).toList(),
  ?japanesePublisher,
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

final _volumeNumber = RegExp(
  r'^(?:第\s*)?([0-9]+)(?:\s*[卷巻冊册])?$', // l10n-ignore
); // l10n-ignore
final _fullWidthNumber = RegExp(r'[０-９－]');
String _numberText(String value) => value.replaceAllMapped(
  _fullWidthNumber,
  (match) => String.fromCharCode(match.group(0)!.codeUnitAt(0) - 0xfee0),
);

int? _volume(String text) {
  final match = _volumeNumber.firstMatch(_numberText(text));
  final number = int.tryParse(match?.group(1) ?? '');
  return number != null && number > 0 ? number : null;
}

const _planned = r'(?:(?:発売|[發发][售行]|出版|刊行)\s*)?[預预予]定'; // l10n-ignore
final _plannedPrefix = RegExp(
  '^(?:[（(]\\s*$_planned\\s*[）)]|$_planned(?:[於于])?)\\s*', // l10n-ignore
);
final _plannedSuffix = RegExp('\\s*(?:[（(]\\s*$_planned\\s*[）)]|$_planned)\$');
final _noExactDate = RegExp(
  r'^(?:[-—–－―]+|未定|尚未公布|尚未公佈|未公布|未公佈|未記錄|未记录|暫無|暂无|\d{4}(?:\s*年(?:\s*\d{1,2}\s*月)?)?|\d{4}-\d{2}|(?:ISBN|EAN)(?:-1[03])?\s*[:：]?\s*[\dXx-]+)?$', // l10n-ignore
  caseSensitive: false,
);
final _bareIsbn = RegExp(r'^97[89](?:[- ]?[0-9]){10}$');
final _fullChineseDate = RegExp(
  r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日$', // l10n-ignore
);
final _fullIsoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

WikipediaVolumeRecord? _parseRecord(String value, int volume, DateTime today) {
  final normalized = _numberText(value);
  final planned =
      _plannedPrefix.hasMatch(normalized) ||
      _plannedSuffix.hasMatch(normalized);
  final dateText = normalized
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

bool _insideList(Element element) {
  for (var parent = element.parent; parent != null; parent = parent.parent) {
    if (parent.localName == 'ol' || parent.localName == 'ul') return true;
  }
  return false;
}

final _jaListExplicitVolume = RegExp(
  r'(?:^|[\s、,・])(?:第\s*)?([0-9]+)\s*巻(?=$|[\s、,・（(『「])', // l10n-ignore
);
final _jaListDate = RegExp(
  r'(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日(?:\s*(?:発売|発行)?\s*(予定))?', // l10n-ignore
);
final _jaIsbn10or13 = RegExp(
  r'(?<![0-9])(?:ISBN\s*)?(?:97[89][- ]?4(?:[- ]?[0-9]){9}|4(?:[- ]?[0-9]){8}[- ]?[0-9Xx])(?![0-9])',
);

String? _ordinaryJapaneseIsbn(String row) {
  if (_nonOrdinary.hasMatch(row) || _nonComicHeading.hasMatch(row)) return null;
  return _jaIsbn10or13
      .allMatches(_numberText(row))
      .map((match) => match[0]!.replaceAll(RegExp(r'[^0-9Xx]'), ''))
      .where((isbn) => isbn.length == 13 && validEditorialIsbn(isbn))
      .toSet()
      .singleOrNull;
}

bool _otherEditionIntro(Element element) {
  // Editions may be identified by a preceding paragraph rather than a heading.
  var previous = element.previousElementSibling;
  if (previous?.localName == 'p' && _text(previous!).isEmpty) {
    previous = previous.previousElementSibling;
  }
  if (previous != null && {'p', 'dl', 'div'}.contains(previous.localName)) {
    final intro = _text(previous);
    return _nonOrdinary.hasMatch(intro) || _nonComicHeading.hasMatch(intro);
  }
  return false;
}

(WikipediaPublicationRange, String?)? _parseJapaneseList(
  Element list, {
  required List<String> section,
  required String? anchor,
  required DateTime today,
  required void Function() onConflict,
}) {
  final items = list.children
      .where((child) => child.localName == 'li')
      .toList();
  if (items.isEmpty) return null;

  final ordered = list.localName == 'ol';
  final step = list.attributes.containsKey('reversed') ? -1 : 1;
  int? ordinal(String? raw) =>
      raw == null ? null : int.tryParse(_numberText(raw));
  final start = list.attributes['start'];
  var next = start == null ? (step == 1 ? 1 : items.length) : ordinal(start);
  if (next == null) return null;
  String? firstIsbn;
  final records = <WikipediaVolumeRecord>[];
  final seenVolumes = <int>{};
  var hasJapaneseIsbn = false;

  for (final item in items) {
    final primary = item.clone(true);
    for (final nested in primary.querySelectorAll('ol,ul,dl')) {
      nested.remove();
    }
    final raw = _numberText(_text(primary));
    if (raw.isEmpty ||
        _nonOrdinary.hasMatch(raw) ||
        _nonComicHeading.hasMatch(raw)) {
      return null;
    }
    final marker = item.attributes['value'];
    final marked = ordinal(marker);
    if (marker != null && marked == null) return null;
    final explicit = _jaListExplicitVolume.firstMatch(raw);
    final volume = explicit != null
        ? int.tryParse(explicit[1]!)
        : (ordered ? marked ?? next : null);
    final htmlNumber =
        marked ?? (records.isEmpty && start != null ? next : null);
    if (volume == null || volume < 1) return null;
    if (!seenVolumes.add(volume) ||
        htmlNumber != null && htmlNumber != volume) {
      if (_jaListDate.hasMatch(raw) && _jaIsbn10or13.hasMatch(raw)) {
        onConflict();
      }
      return null;
    }
    next = volume + step;
    if (volume == 1) firstIsbn = _ordinaryJapaneseIsbn(raw);

    final dateMatch = _jaListDate.firstMatch(raw);
    if (dateMatch == null) {
      // l10n-ignore
      if (_plannedPrefix.hasMatch(raw) || raw.contains('発売予定')) {
        // l10n-ignore
        // l10n-ignore
        records.add(
          WikipediaVolumeRecord(
            volume: volume,
            status: WikipediaVolumeStatus.scheduled,
          ),
        );
        continue;
      }
      return null;
    }
    final year = int.parse(dateMatch[1]!);
    final month = int.parse(dateMatch[2]!);
    final day = int.parse(dateMatch[3]!);
    final date = DateTime.utc(year, month, day);
    if (year == 0 ||
        date.year != year ||
        date.month != month ||
        date.day != day) {
      return null;
    }
    final planned = dateMatch[4] != null;
    final status = planned || date.isAfter(today)
        ? WikipediaVolumeStatus.scheduled
        : WikipediaVolumeStatus.released;
    if (_jaIsbn10or13.hasMatch(raw)) hasJapaneseIsbn = true;
    records.add(
      WikipediaVolumeRecord(
        volume: volume,
        status: status,
        date: date.toIso8601String().split('T').first,
      ),
    );
  }

  if (!hasJapaneseIsbn || records.isEmpty) return null;
  return (
    WikipediaPublicationRange(
      section: section,
      headers: const ['日本版', '発売日'], // l10n-ignore
      records: records,
      anchor: anchor,
    ),
    firstIsbn,
  );
}
