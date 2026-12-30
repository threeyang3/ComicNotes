// l10n-ignore-file
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:path/path.dart' as p;

import 'edition_tags.dart'
    show
        editionDirectoriesForFilePath,
        editionDirectorySeriesName,
        editionHintSuffix,
        editionWithDirectoryHints;

/// Conservative filename hints. Explicit volume markers, conventional numeric
/// suffixes, and known edition labels can be removed from the work title.
class ImportTitle {
  const ImportTitle(this.series, this.publication, this.number, [this.edition]);
  final String? edition;
  final String series;
  final String publication;
  final int? number;

  static String fileStem(String filename) => filename
      .trim()
      .replaceFirst(
        RegExp(r'\.(cbz|cbr|pdf|epub|mobi)$', caseSensitive: false),
        '',
      )
      .trim();

  static bool hasSeriesName(String filename) {
    final stem = _stripEditions(fileStem(_withoutFileLayoutTag(filename)));
    return stem.isNotEmpty &&
        !_bareNumber.hasMatch(stem) &&
        _explicitVolume.firstMatch(stem)?.start != 0;
  }

  /// Only an explicit volume marker immediately following the known work title.
  static int? explicitSeriesVolume(String title, String series) {
    final stem = fileStem(title);
    final match = _explicitVolume.firstMatch(stem);
    if (match == null ||
        match.start == 0 ||
        _titleKey(_cleanSeriesTitle(stem.substring(0, match.start))) !=
            _titleKey(series)) {
      return null;
    }
    return _number(match.group(1) ?? match.group(2)!);
  }

  // Persisted import labels also participate in matching and re-import.
  // Keep their spelling stable even when the interface language changes.
  static String displayVolumeLabel(int number) =>
      trf('第 {number} 卷', {'number': number});

  static String volumeLabel(int number) => '第 $number 卷';

  static ImportTitle forLocalPath(
    String file, {
    bool Function(String)? isKnownSeries,
  }) {
    final directories = editionDirectoriesForFilePath(file);
    final context = file.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(file)
        ? p.windows
        : p.posix;
    return forScan(
      context.basename(file),
      directories.firstOrNull ?? '',
      ancestors: directories.skip(1),
      isKnownSeries: isKnownSeries,
    );
  }

  /// Removes only a confirmed series prefix, never occurrences in a subtitle.
  /// The original filename is retained separately in Document/originLocations.
  static String publicationTitle(
    String? value, {
    required String series,
    int? number,
    String? fallback,
  }) {
    var title = fileStem(value ?? '').trim();
    final stripped = _withoutSeriesPrefix(title, series);
    if (stripped != null) title = stripped;
    if (title.isEmpty || _titleKey(title) == _titleKey(series)) {
      return number == null ? (fallback ?? series) : volumeLabel(number);
    }
    final parsed = parse(title);
    if (parsed.number != null &&
        (number == null || parsed.number == number) &&
        (_explicitVolume.firstMatch(title)?.start == 0 ||
            _titleKey(parsed.series) == _titleKey(series))) {
      return parsed.publication;
    }
    final bare =
        _bareNumber.firstMatch(title) ?? _wrappedNumber.firstMatch(title);
    if (bare != null && _number(bare.group(1)!) == number) {
      return volumeLabel(number!);
    }
    return title;
  }

  static String displayName(String series, String title, int? number) =>
      number == null
      ? title
      : series.isEmpty
      ? displayVolumeLabel(number)
      : '$series · ${displayVolumeLabel(number)}';

  static ImportTitle forScan(
    String filename,
    String parent, {
    Iterable<String> ancestors = const [],
    bool Function(String)? isKnownSeries,
  }) {
    final directories = [parent, ...ancestors];
    final folder = directories
        .map(editionDirectorySeriesName)
        .map((name) => name.replaceFirst(_directoryVolumeCount, '').trim())
        .where((name) => name.isNotEmpty && !_formatDirectory.hasMatch(name))
        .map(parse)
        .firstOrNull;
    final seriesHint = folder?.series ?? '';
    String? mergeEdition(String? edition) => editionWithDirectoryHints(
      edition,
      directories: directories,
      fileName: filename,
    );
    final result = parse(
      filename,
      isKnownSeries: (series) =>
          isKnownSeries?.call(series) == true ||
          series.toLowerCase() == seriesHint.toLowerCase(),
    );
    final inferredEdition = mergeEdition(result.edition);
    final inferred = result.withEdition(inferredEdition);
    // An existing complete title takes precedence over a shorter folder name
    // (for example, ゴルゴ-13 inside ゴルゴ).
    if (result.number == null && isKnownSeries?.call(result.series) == true) {
      return inferred;
    }
    final stem = fileStem(_withoutFileLayoutTag(filename));
    final fileEditions = <String>[];
    final unlabelledStem = _stripEditions(stem, fileEditions);
    final remainder = _withoutSeriesPrefix(unlabelledStem, seriesHint);
    if (remainder != null && remainder.isNotEmpty) {
      final numbered = _contextNumber.firstMatch(remainder);
      if (numbered != null) {
        final value = _number(numbered.group(1)!);
        if (value != null && value < 1000) {
          final rest = numbered.group(2)?.trim();
          final labels = [...fileEditions];
          final subtitle = _stripEditions(rest ?? '', labels).trim();
          final edition = mergeEdition(labels.join(' · '));
          return ImportTitle(
            seriesHint,
            _publicationTitle(
              value,
              edition,
              subtitle.isEmpty ? null : subtitle,
            ),
            value,
            edition,
          );
        }
      }
    }
    final explicit = _explicitVolume.firstMatch(unlabelledStem);
    final bare = _bareNumber.firstMatch(unlabelledStem);
    final bareNumber = explicit?.start == 0
        ? _number(explicit!.group(1) ?? explicit.group(2)!)
        : bare == null
        ? null
        : _number(bare.group(1)!);
    if (bareNumber != null &&
        (explicit?.start == 0 || bareNumber < 1000) &&
        seriesHint.isNotEmpty) {
      return ImportTitle(
        seriesHint,
        _publicationTitle(bareNumber, inferredEdition, explicit?.group(3)),
        bareNumber,
        inferredEdition,
      );
    }
    if (result.number == null && remainder != null && remainder.isNotEmpty) {
      return ImportTitle(
        seriesHint,
        publicationTitle(stem, series: seriesHint),
        null,
        inferredEdition,
      );
    }
    return inferred;
  }

  ImportTitle withEdition(String? value) {
    if (edition == value) return this;
    final prefix = '$edition · ';
    final title = edition != null && publication.startsWith(prefix)
        ? publication.substring(prefix.length)
        : publication;
    return ImportTitle(
      series,
      number != null && value != null ? '$value · $title' : title,
      number,
      value,
    );
  }

  static String _withoutFileLayoutTag(String name) => name.replaceFirst(
    RegExp(r'\s*\[(?:单页|單頁|双页|雙頁)\](?=\.[a-zA-Z0-9]+$|$)'),
    '',
  );

  static ImportTitle parse(
    String filename, {
    bool Function(String)? isKnownSeries,
  }) {
    final original = filename.trim();
    var title = fileStem(_withoutFileLayoutTag(original));
    final stem = title;
    final labels = <String>[];

    title = _stripEditions(title, labels);
    // A part marker immediately before an explicit volume is not a volume
    // number. A space after that volume can introduce a subtitle.
    final partVolume = _partAndVolume.firstMatch(title);
    final volume = partVolume ?? _explicitVolume.firstMatch(title);
    final subtitle =
        partVolume?.namedGroup('subtitle') ??
        (partVolume == null ? volume?.group(3) : null);
    int? number;
    if (volume != null) {
      number = _number(
        partVolume?.namedGroup('number') ?? volume.group(1) ?? volume.group(2)!,
      );
      if (number != null) title = title.substring(0, volume.start).trim();
    } else {
      var suffix =
          _numericSuffix.firstMatch(title) ??
          _paddedSpaceSuffix.firstMatch(title) ??
          (labels.isEmpty ? null : _editionNumber.firstMatch(title));
      if (suffix == null && isKnownSeries != null) {
        final numbered = _knownSeriesNumberSuffix.firstMatch(title);
        if (numbered != null && !isKnownSeries(_cleanSeriesTitle(title))) {
          final prefix = _cleanSeriesTitle(
            _stripEditions(title.substring(0, numbered.start)),
          );
          if (isKnownSeries(prefix)) suffix = numbered;
        }
      }
      if (suffix != null) {
        final prefix = title.substring(0, suffix.start).trim();
        if (prefix.isNotEmpty && !_nonVolumePrefix.hasMatch(prefix)) {
          number = _number(suffix.group(1) ?? suffix.group(2)!);
          title = prefix;
        }
      }
    }
    title = _stripEditions(title.replaceFirst(_trailingSeparator, ''), labels);
    final edition = editionWithDirectoryHints(
      labels.join(' · '),
      directories: const [],
    );
    title = _cleanSeriesTitle(title);
    final series = title.isEmpty ? (stem.isEmpty ? original : stem) : title;
    final publication = number == null
        ? series
        : _publicationTitle(number, edition, subtitle);
    return ImportTitle(series, publication, number, edition);
  }

  static final _explicitVolume = RegExp(
    r'(?:(?:第\s*|^|[\s._·-])([0-9０-９一二三四五六七八九十百零〇两]+)\s*[卷巻册冊]|'
    r'(?:^|[\s._·-])(?:vol(?:ume)?\.?|v)\s*([0-9０-９]+))'
    r'(?:(?:\s*[·：:—–]\s*|\s+-\s+|(?<=[卷巻册冊])\s+)(\S.*?))?\s*$',
    caseSensitive: false,
  );
  static final _partAndVolume = RegExp(
    r'\s+第\s*[0-9０-９一二三四五六七八九十百零〇两兩]+\s*部\s*'
    r'第\s*(?<number>[0-9０-９一二三四五六七八九十百零〇两兩]+)\s*[卷巻册冊]'
    r'(?:\s*(?:[·：:—–-]\s*|\s+)(?<subtitle>\S.*?))?\s*$',
  );
  static String _publicationTitle(
    int number,
    String? edition,
    String? subtitle,
  ) => [?edition, volumeLabel(number), ?subtitle].join(' · ');
  static final _bareNumber = RegExp(r'^(?:第\s*)?([0-9０-９一二三四五六七八九十百零〇两]+)$');
  static final _wrappedNumber = RegExp(r'^[（(\[]\s*([0-9０-９]{1,3})\s*[）)\]]$');
  static final _contextNumber = RegExp(
    r'^[\[(（【]?([0-9０-９]{1,3})(?![0-9０-９])[\])）】]?(?:(?:\s*[·：:_—–-]\s*|\s+)(.*))?$',
  );
  static final _paddedSpaceSuffix = RegExp(r'\s+([0０][0-9０-９]{1,2})$');
  // A short number can be part of a title, such as ゴルゴ-13.
  static final _numericSuffix = RegExp(r'(?:_|-(?=[0０]))([0-9０-９]{1,3})$');
  static final _knownSeriesNumberSuffix = RegExp(
    r'(?:[-\s]+([0-9０-９]{1,3})|\s*[（(\[]([0-9０-９]{1,3})[）)\]])$',
  );
  static final _editionNumber = RegExp(r'\s*[（(]([0-9０-９]{1,3})[）)]$');
  static final _editionPattern = RegExp(
    r'[（(\[【]?\s*(台版|臺版|日版|港版|陆版|陸版|大陆版|大陸版|简体版|繁体版|简中|繁中|彩版|全彩版|黑白版)\s*[）)\]】]?\s*$',
  );
  // A delimited language tag is an edition hint, but "日文" inside a
  // normal book title (for example "漫画日文") is still part of that title.
  static final _japaneseLanguageTag = RegExp(
    r'(?:\[\s*日文\s*\]|【\s*日文\s*】|（\s*日文\s*）|\(\s*日文\s*\))\s*$',
  );
  static final _fanEditionTag = RegExp(
    r'[（(\[【]\s*(民[间間](?:版)?)\s*[）)\]】]\s*$',
  );
  static final _editionSeparator = RegExp(r'[\s·_-]+$');
  static final _directoryVolumeCount = RegExp(r'\[(?:全|-)?\d+[卷巻册冊]\]$');
  static final _formatDirectory = RegExp(
    r'^(CBZ|CBR|EPUB|MOBI|PDF)$',
    caseSensitive: false,
  );
  static final _nonVolumePrefix = RegExp(
    r'(?:^|[\s._-])(?:19|20)[0-9]{2}(?:[-._][0-9]{1,2})?$|'
    r'(?:^|[\s._-])(?:ch(?:apter)?|ep(?:isode)?|issue|part|rev(?:ision)?|vol(?:ume)?)\.?\s*[0-9０-９]*$|'
    r'[0-9０-９一二三四五六七八九十]+\s*[话話章回期集卷巻册冊]$',
    caseSensitive: false,
  );
  static final _trailingSeparator = RegExp(r'[\s·_\-—]+$');

  static String _stripEditions(String title, [List<String>? labels]) {
    while (true) {
      final language = _japaneseLanguageTag.firstMatch(title);
      final match =
          language ??
          _fanEditionTag.firstMatch(title) ??
          _editionPattern.firstMatch(title);
      if (match != null) {
        labels?.add(language == null ? match.group(1)! : '日版');
        title = title
            .substring(0, match.start)
            .replaceFirst(_editionSeparator, '');
        continue;
      }
      final hint = editionHintSuffix(title);
      if (hint == null) return title;
      labels?.addAll(hint.labels);
      title = title
          .substring(0, hint.start)
          .replaceFirst(_editionSeparator, '');
    }
  }

  static String _cleanSeriesTitle(String title) {
    final cleaned = title.replaceFirst(_trailingSeparator, '').trim();
    return cleaned.startsWith('《') && cleaned.endsWith('》')
        ? cleaned.substring(1, cleaned.length - 1).trim()
        : cleaned;
  }

  static String _titleKey(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[\s《》\[\]【】]+'), '');

  static String? _withoutSeriesPrefix(String title, String series) {
    final known = _cleanSeriesTitle(series);
    if (known.isEmpty) return null;
    final pattern = known.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');
    final match = RegExp(
      '^\\s*[《\\[【]?$pattern[》\\]】]?',
      caseSensitive: false,
    ).firstMatch(title);
    if (match == null) return null;
    final tail = title.substring(match.end);
    if (tail.isNotEmpty &&
        !RegExp(
          r'^[\s·._:：—–\-\[(（【]|^(?:第\s*)?[0-9０-９]|^(?:vol(?:ume)?\.?|v)\s*\d',
          caseSensitive: false,
        ).hasMatch(tail)) {
      return null;
    }
    return tail.replaceFirst(RegExp(r'^[\s·._:：—–-]+'), '').trim();
  }

  static int? _number(String raw) {
    final normalized = String.fromCharCodes(
      raw.runes.map((c) => c >= 0xff10 && c <= 0xff19 ? c - 0xfee0 : c),
    );
    final numeric = int.tryParse(normalized);
    if (numeric != null) return numeric;
    const digits = {
      '零': 0,
      '〇': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '兩': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (!raw.contains('十') && !raw.contains('百')) {
      final values = raw.split('').map((char) => digits[char]).toList();
      return values.any((digit) => digit == null)
          ? null
          : int.tryParse(values.join());
    }
    var total = 0, digit = 0;
    for (final char in raw.split('')) {
      if (digits.containsKey(char)) {
        digit = digits[char]!;
      } else if (char == '十' || char == '百') {
        total += (digit == 0 ? 1 : digit) * (char == '十' ? 10 : 100);
        digit = 0;
      } else {
        return null;
      }
    }
    return total + digit;
  }
}
