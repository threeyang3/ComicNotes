import 'package:unorm_dart/unorm_dart.dart' as unicode;

// Restrict compatibility folding to kana and width variants. For example,
// circled volume numbers and CJK compatibility ideographs keep their identity.
final _variants = RegExp(
  r'[\u3000\u3041-\u3096\u3099-\u309e\u30a1-\u30fe\uff01-\uff9f]+',
);
final _narrowOrCombining = RegExp(r'[\u3000\u3099\u309a\uff01-\uff9f]');

/// For comparisons only. Preserve the original title, excerpt, or vocabulary
/// entry for display, storage, and reading positions.
String japaneseSearchKey(String value) => value.replaceAllMapped(_variants, (
  m,
) {
  final run = m[0]!;
  final wide = _narrowOrCombining.hasMatch(run) ? unicode.nfkc(run) : run;
  return String.fromCharCodes(
    wide.codeUnits.map(
      (code) =>
          (code >= 0x30a1 && code <= 0x30f6) || code == 0x30fd || code == 0x30fe
          ? code - 0x60
          : code,
    ),
  );
}).toLowerCase();

// The only contractions in the restricted key are voiced kana pairs. SQLite
// instr() counts scalars while Dart uses UTF-16. Map only exceptional pairs
// before the cut, without normalizing every chapter again for each snippet.
const _kanaPair =
    r'[\u3041-\u3096\u309d\u30a1-\u30fd\uff66-\uff9d][\u3099\u309a\uff9e\uff9f]';
final _voicedPair = RegExp(_kanaPair);
final _sqlitePairs = RegExp(r'[\ud800-\udbff][\udc00-\udfff]|' + _kanaPair);

/// Convert a zero-based code point position in the indexed key into a UTF-16
/// offset in the original, whitespace-compacted text.
int japaneseSearchOffset(String text, int offset, {bool sqlite = true}) {
  if (offset <= 0) return 0;
  final pairs = sqlite ? _sqlitePairs : _voicedPair;
  final contractions = <String, bool>{};
  for (final pair in pairs.allMatches(text)) {
    if (pair.start >= offset) break;
    final value = pair[0]!;
    if (value.codeUnitAt(0) >= 0xd800 && value.codeUnitAt(0) <= 0xdbff ||
        (contractions[value] ??= japaneseSearchKey(value).length == 1)) {
      offset++;
    }
  }
  return offset.clamp(0, text.length);
}

/// Map the highlight to the user's spelling, including half-width dakuten.
({int start, int end})? japaneseSearchRange(String text, String foldedQuery) {
  if (foldedQuery.isEmpty) return null;
  final key = japaneseSearchKey(text);
  var start = key.indexOf(foldedQuery);
  if (start < 0) return null;
  var end = start + foldedQuery.length;
  if (key.length != text.length) {
    start = japaneseSearchOffset(text, start, sqlite: false);
    end = japaneseSearchOffset(text, end, sqlite: false);
    if (japaneseSearchKey(text.substring(start, end)) != foldedQuery)
      return null;
  }
  return (start: start, end: end);
}
