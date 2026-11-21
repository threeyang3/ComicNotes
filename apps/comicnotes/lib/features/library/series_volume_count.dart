import 'dart:math' as math;

import 'package:comicnotes_library/comicnotes_library.dart';

import '../settings/app_preferences.dart' show SeriesVolumeCountMode;
import 'edition_tags.dart';
import 'publication_section.dart';
import 'volume_display_name.dart' show confirmedVolumeNumber;

const _editionQualifiers = [
  ['简体版', '繁体版'],
  ['连载版', '单行本', '完全版', '文库版', '新装版', '爱藏版', '豪华版', '合订本'],
  ['彩版', '黑白'],
  ['电子版', '扫描版'],
  ['单页', '双页'],
  ['1080P', '2K', '4K', '8K'],
];

typedef _VolumeSlot = ({
  Object id,
  List<String> labels,
  String? publisher,
  String? translatorGroup,
});

_VolumeSlot _volumeSlot(LibraryEntry entry) {
  final edition = editionIdentityForEntry(entry);
  return (
    id: switch (confirmedVolumeNumber(entry.publication)) {
      final int number when number >= 0 => number,
      _ => entry.publication.id,
    },
    labels: edition.labels,
    publisher: edition.publisher,
    translatorGroup: edition.translatorGroup,
  );
}

int seriesVolumeCount(SeriesSummary summary, SeriesVolumeCountMode mode) {
  if (mode == SeriesVolumeCountMode.allEditions || summary.documents.isEmpty) {
    return summary.publications.where(PublicationSection.main.includes).length;
  }
  final volumes = summary.documents
      .where(PublicationSection.main.includes)
      .map(_volumeSlot)
      .toList(growable: false);
  Iterable<List<_VolumeSlot>> editions = _splitEdition(
    volumes,
    (volume) =>
        volume.publisher ??
        editionMarkets.where(volume.labels.contains).firstOrNull,
  );
  editions = editions.expand(
    (edition) => _splitEdition(
      edition,
      (volume) =>
          volume.labels.contains('民间') ? volume.translatorGroup ?? '' : null,
    ),
  );
  editions = editions.expand(
    (edition) => _splitEdition(
      edition,
      (volume) => volume.publisher == null
          ? null
          : volume.labels
                .where((label) => label != volume.publisher)
                .join(' · '),
    ),
  );
  for (final qualifiers in _editionQualifiers) {
    editions = editions.expand(
      (edition) => _splitEdition(
        edition,
        (volume) => qualifiers.where(volume.labels.contains).firstOrNull,
      ),
    );
  }
  return editions.fold(
    0,
    (largest, edition) =>
        math.max(largest, {for (final volume in edition) volume.id}.length),
  );
}

String seriesCollectionCountLabel(
  SeriesSummary summary,
  SeriesVolumeCountMode mode,
) {
  final count = seriesVolumeCount(summary, mode);
  return count == 0 && summary.publications.isNotEmpty
      ? '${summary.publicationCount} 册'
      : '$count 卷';
}

Iterable<List<_VolumeSlot>> _splitEdition(
  List<_VolumeSlot> edition,
  String? Function(_VolumeSlot) qualifier,
) {
  final variants = <String?, List<_VolumeSlot>>{};
  for (final volume in edition) {
    variants.putIfAbsent(qualifier(volume), () => []).add(volume);
  }
  // An occasionally omitted qualifier does not establish a second edition.
  return variants.keys.nonNulls.length > 1 ? variants.values : [edition];
}
