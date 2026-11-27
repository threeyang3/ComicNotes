import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

typedef _CharacterForms = ({
  String? traditional,
  String? simplified,
  bool preserveInTaiwan,
});

final _han = RegExp(r'\p{Script=Han}', unicode: true);
final _kana = RegExp(
  r'[\p{Script=Hiragana}\p{Script=Katakana}]',
  unicode: true,
);
final _characterForms = _loadCharacterForms();

/// Supplies alternate spellings for Chinese title lookup. The caller searches
/// the original title separately, including Japanese titles written in kanji.
Future<List<String>> seriesArtworkTitleVariants(String title) async {
  if (!_han.hasMatch(title) || _kana.hasMatch(title)) return const [];

  final characterForms = await _characterForms;
  final traditional = StringBuffer();
  final taiwanSpelling = StringBuffer();
  final simplified = StringBuffer();
  for (final rune in title.runes) {
    final character = String.fromCharCode(rune);
    final forms = characterForms[rune];
    final standardTraditional = forms?.traditional ?? character;
    traditional.write(standardTraditional);
    // Publishers sometimes retain a glyph already attested in Taiwan's CNS
    // 11643 character set when the corresponding OpenCC form differs.
    taiwanSpelling.write(
      forms?.preserveInTaiwan == true ? character : standardTraditional,
    );
    simplified.write(forms?.simplified ?? character);
  }

  final variants = {
    taiwanSpelling.toString(),
    simplified.toString(),
    traditional.toString(),
  }..remove(title);
  return variants.toList(growable: false);
}

Future<Map<int, _CharacterForms>> _loadCharacterForms() async {
  final dictionary = await rootBundle.loadString(
    'assets/series_artwork/chinese_character_variants.tsv',
    cache: false,
  );
  final characterForms = <int, _CharacterForms>{};
  for (final line in const LineSplitter().convert(dictionary)) {
    if (line.isEmpty || line.startsWith('#')) continue;
    final columns = line.split('\t');
    characterForms[columns[0].runes.single] = (
      traditional: columns[1] == '-' ? null : columns[1],
      simplified: columns[2] == '-' ? null : columns[2],
      preserveInTaiwan: columns[3] == '*',
    );
  }
  return characterForms;
}
