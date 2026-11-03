import 'package:comicnotes_core/comicnotes_core.dart'
    show normalizeDocumentEdition;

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
      .replaceFirst(RegExp(r'\.(cbz|pdf|epub|mobi)$', caseSensitive: false), '')
      .trim();

  static String volumeLabel(int number) => '第 $number 卷';

  static String displayName(String series, String title, int? number) =>
      number == null
      ? title
      : series.isEmpty
      ? volumeLabel(number)
      : '$series · ${volumeLabel(number)}';

  static ImportTitle forScan(String filename, String parent) {
    final folder = parse(
      parent.replaceAll(RegExp(r'\[(?:全|-)?\d+[卷巻册冊]\]$'), '').trim(),
    );
    final stem = fileStem(filename);
    final explicit = _explicitVolume.firstMatch(stem);
    final bare = _bareNumber.firstMatch(stem);
    final bareNumber = explicit?.start == 0
        ? _number(explicit!.group(1) ?? explicit.group(2)!)
        : bare == null
        ? null
        : _number(bare.group(1)!);
    if (bareNumber != null &&
        (explicit?.start == 0 || bareNumber < 1000) &&
        folder.series.isNotEmpty) {
      final edition = folder.edition;
      return ImportTitle(
        folder.series,
        '${edition == null ? '' : '$edition · '}${volumeLabel(bareNumber)}',
        bareNumber,
        edition,
      );
    }
    final result = parse(filename);
    final edition = folder.edition;
    return edition != null && result.number != null && result.edition == null
        ? ImportTitle(
            result.series,
            '$edition · ${result.publication}',
            result.number,
            edition,
          )
        : result;
  }

  static ImportTitle parse(String filename) {
    final original = filename.trim();
    var title = fileStem(original);
    final stem = title;
    final editionPattern = RegExp(
      r'[（(\[【]?\s*(台版|臺版|日版|港版|简体版|繁体版|简中|繁中|彩版|全彩版|黑白版)\s*[）)\]】]?\s*$',
    );
    final labels = <String>[];
    void stripEdition() {
      while (true) {
        final match = editionPattern.firstMatch(title);
        if (match == null) break;
        labels.add(match.group(1)!);
        title = title
            .substring(0, match.start)
            .replaceAll(RegExp(r'[\s·_-]+$'), '')
            .trim();
      }
    }

    stripEdition();
    final volume = _explicitVolume.firstMatch(title);
    int? number;
    if (volume != null) {
      number = _number(volume.group(1) ?? volume.group(2)!);
      if (number != null) title = title.substring(0, volume.start).trim();
    } else {
      final suffix =
          _numericSuffix.firstMatch(title) ??
          (labels.isEmpty ? null : _editionNumber.firstMatch(title));
      if (suffix != null) {
        final prefix = title.substring(0, suffix.start).trim();
        if (prefix.isNotEmpty && !_nonVolumePrefix.hasMatch(prefix)) {
          number = _number(suffix.group(1)!);
          title = prefix;
        }
      }
    }
    title = title.replaceFirst(_trailingSeparator, '');
    stripEdition();
    final edition = normalizeDocumentEdition(labels.join(' · '));
    title = title.replaceFirst(_trailingSeparator, '').trim();
    if (title.startsWith('《') && title.endsWith('》')) {
      title = title.substring(1, title.length - 1).trim();
    }
    final series = title.isEmpty ? (stem.isEmpty ? original : stem) : title;
    final publication = number == null
        ? series
        : '${edition == null ? '' : '$edition · '}${volumeLabel(number)}';
    return ImportTitle(series, publication, number, edition);
  }

  static final _explicitVolume = RegExp(
    r'(?:(?:第\s*|^|[\s._·-])([0-9０-９一二三四五六七八九十百零〇两]+)\s*[卷巻册冊]|'
    r'(?:^|[\s._·-])(?:vol(?:ume)?\.?|v)\s*([0-9０-９]+))\s*$',
    caseSensitive: false,
  );
  static final _bareNumber = RegExp(r'^(?:第\s*)?([0-9０-９一二三四五六七八九十百零〇两]+)$');
  // An unpadded hyphenated number can be part of a title, such as ゴルゴ-13.
  static final _numericSuffix = RegExp(r'(?:_|-(?=[0０]))([0-9０-９]{1,3})$');
  static final _editionNumber = RegExp(r'\s*[（(]([0-9０-９]{1,3})[）)]$');
  static final _nonVolumePrefix = RegExp(
    r'(?:^|[\s._-])(?:19|20)[0-9]{2}(?:[-._][0-9]{1,2})?$|'
    r'(?:^|[\s._-])(?:ch(?:apter)?|ep(?:isode)?|issue|part|rev(?:ision)?|vol(?:ume)?)\.?\s*[0-9０-９]*$|'
    r'[0-9０-９一二三四五六七八九十]+\s*[话話章回期集卷巻册冊]$',
    caseSensitive: false,
  );
  static final _trailingSeparator = RegExp(r'[\s·_\-—]+$');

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
