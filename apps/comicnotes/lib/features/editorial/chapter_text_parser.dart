// l10n-ignore-file
class ChapterTextEntry {
  const ChapterTextEntry(this.title, this.printedPage);

  final String title;
  final int? printedPage;

  /// Both printed and file page numbers are one-based display values.
  int? filePage(int offset) {
    final value = printedPage;
    return value == null ? null : value + offset;
  }
}

final _tableHeading = RegExp(
  r'^(?:目录|目錄|目次|table of contents|contents|toc)\s*[:：]?$',
  caseSensitive: false,
);
final _separatedPage = RegExp(
  r'^(.+?)(?:[.．]{2,}|…+|[·・]{2,}|\t|\u3000|\s{2,}|\s+[-–—]\s+)'
  r'\s*([0-9０-９]{1,8})\s*$',
);
final _spacedPage = RegExp(r'^(.+?)\s+([0-9０-９]{1,8})\s*$');
final _chapterHeading = RegExp(
  r'^(?:第\s*[0-9０-９〇零一二三四五六七八九十百千两兩]+\s*[话話章回幕节節]|'
  r'(?:ch(?:apter|ap)?|ep(?:isode)?)\.?\s*[0-9０-９]+|'
  r'[0-9０-９]{1,4}[.．、)）](?=\s|$)|'
  r'(?:序章|终章|終章|番外篇?|prologue|epilogue|extra)(?=\s|$))',
  caseSensitive: false,
);

List<ChapterTextEntry> parseChapterText(String text) {
  final result = <ChapterTextEntry>[];
  for (final raw in text.split(RegExp(r'\r\n|\r|\n'))) {
    final line = raw.replaceFirst('\uFEFF', '').trim();
    if (line.isEmpty || _tableHeading.hasMatch(line)) continue;
    final heading = _chapterHeading.matchAsPrefix(line);
    var page = heading?.end == line.length
        ? null
        : _separatedPage.firstMatch(line);
    if (page == null) {
      // A single space only separates a page from an explicit chapter
      // heading. In particular, a bare “Ch. 1” has no printed page yet.
      final match = _spacedPage.firstMatch(line);
      if (match != null && _chapterHeading.hasMatch(match[1]!.trim())) {
        page = match;
      }
    }
    final title = (page?[1] ?? line)
        .replaceAll(RegExp(r'[\t\u3000]+'), ' ')
        .trim();
    final digits = page?[2];
    result.add(
      ChapterTextEntry(
        title,
        digits == null
            ? null
            : int.tryParse(
                String.fromCharCodes(
                  digits.codeUnits.map(
                    (unit) => unit >= 0xFF10 && unit <= 0xFF19
                        ? unit - 0xFF10 + 0x30
                        : unit,
                  ),
                ),
              ),
      ),
    );
  }
  return result;
}
