// l10n-ignore-file
import 'package:comicnotes_core/comicnotes_core.dart';

import 'edition_tags.dart' show editionHintSuffix;
import 'import_title.dart';

final _artbook = RegExp(
  r'(?:[画畫]集|手稿集?|原[画畫]集|イラスト集|[画畫]稿集|\bart[ -]?(?:book|works)|\bsketchbook|\billustration collection)'
  r'(?=$|[\s·・:：_—–\-\[\]【】()（）《》0-9０-９])',
  caseSensitive: false,
);
final _materials = RegExp(
  r'(?:[设設]定集|[设設]定[资資]料(?:集)?|制作[资資]料(?:集)?|[资資]料集|メイキング|\bdesign works|\bproduction notes|\bsetting materials)'
  r'(?=$|[\s·・:：_—–\-\[\]【】()（）《》0-9０-９])',
  caseSensitive: false,
);
final _fanbook = RegExp(
  r'(?:公式ファンブック|官方粉[丝絲][书書]|\bfan[ -]?book)'
  r'(?=$|[\s·・:：_—–\-\[\]【】()（）《》0-9０-９])',
  caseSensitive: false,
);
final _separator = RegExp(r'[\s·・:：_—–\-\[【(（》]');
final _editionSeparator = RegExp(r'[\s·・_-]+$');

PublicationType? explicitImportPublicationType(String? label) {
  final value = label?.trim();
  if (value == null || value.isEmpty) return null;
  if (_artbook.stringMatch(value) == value) return PublicationType.artbook;
  if (_materials.stringMatch(value) == value) return PublicationType.other;
  if (_fanbook.stringMatch(value) == value) return PublicationType.fanbook;
  return switch (value.toLowerCase()) {
    'making of' ||
    'making-of' ||
    'technical guide' ||
    'official guidebook' => PublicationType.other,
    'special' => PublicationType.special,
    _ => null,
  };
}

PublicationType? namedImportPublicationType(String? title) {
  if (title == null) return null;
  if (_materials.hasMatch(title)) return PublicationType.other;
  if (_artbook.hasMatch(title)) return PublicationType.artbook;
  if (_fanbook.hasMatch(title)) return PublicationType.fanbook;
  return null;
}

/// Uses the complete title, including any number in a separately named book.
String namedImportPublicationTitle(String filename) {
  final stem = ImportTitle.fileStem(filename);
  var title = stem;
  while (true) {
    final suffix = editionHintSuffix(title);
    if (suffix == null ||
        suffix.labels.any(const {'附录', '外传', '番外'}.contains)) {
      break;
    }
    title = title
        .substring(0, suffix.start)
        .replaceFirst(_editionSeparator, '');
  }
  return title.isEmpty ? stem : title;
}

String? namedImportSeriesPrefix(
  String title,
  bool Function(String) isKnownSeries,
) {
  // Check only complete names separated from the rest of the title, or names
  // immediately followed by a category word (for example an unspaced 画集).
  final boundaries = {
    title.length,
    for (final expression in [_separator, _artbook, _materials, _fanbook])
      ...expression.allMatches(title).map((match) => match.start),
  }.toList()..sort((a, b) => b.compareTo(a));
  return boundaries
      .where((end) => end > 0)
      .map((end) => title.substring(0, end).trim())
      .where(isKnownSeries)
      .firstOrNull;
}

String namedImportPublicationKey(String title) =>
    title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
