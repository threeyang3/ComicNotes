/// Conservative filename hints. Only explicit volume markers and known edition
/// labels are removed; numbers inside a title (e.g. 20世纪少年) stay intact.
class ImportTitle {
  const ImportTitle(this.series, this.publication, this.number);
  final String series;
  final String publication;
  final int? number;

  static ImportTitle parse(String filename) {
    final original = filename.trim();
    var title = original.replaceFirst(
      RegExp(r'\.(cbz|pdf|epub|mobi)$', caseSensitive: false),
      '',
    );
    final editionPattern = RegExp(
      r'[（(\[【]?\s*(台版|臺版|日版|港版|简体版|繁体版|简中|繁中)\s*[）)\]】]?\s*$',
    );
    String? edition;
    final trailingEdition = editionPattern.firstMatch(title);
    if (trailingEdition != null) {
      edition = trailingEdition.group(1);
      title = title.substring(0, trailingEdition.start).trim();
    }
    final volume = RegExp(
      r'(?:第\s*([0-9０-９一二三四五六七八九十百零〇两]+)\s*[卷巻册冊]|(?:^|[\s._-])(?:vol(?:ume)?\.?|v)\s*(\d+))\s*$',
      caseSensitive: false,
    ).firstMatch(title);
    int? number;
    String? volumeText;
    if (volume != null) {
      volumeText = volume.group(0)!.trim();
      number = _number(volume.group(1) ?? volume.group(2)!);
      title = title.substring(0, volume.start).trim();
    }
    final editionMatch = editionPattern.firstMatch(title);
    if (editionMatch != null) {
      edition = editionMatch.group(1);
      title = title.substring(0, editionMatch.start).trim();
    }
    title = title.replaceAll(RegExp(r'[\s_\-—]+$'), '').trim();
    if (title.startsWith('《') && title.endsWith('》')) {
      title = title.substring(1, title.length - 1).trim();
    }
    if (title.isEmpty) return ImportTitle(original, original, null);
    final publication = volumeText == null
        ? original
        : '${edition == null ? '' : '$edition · '}第 ${number ?? volumeText} 卷';
    return ImportTitle(title, publication, number);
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
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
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
