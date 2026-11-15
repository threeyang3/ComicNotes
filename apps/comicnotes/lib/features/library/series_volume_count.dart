import 'dart:math' as math;

import 'package:comicnotes_library/comicnotes_library.dart';

import '../settings/app_preferences.dart' show SeriesVolumeCountMode;
import 'edition_tags.dart';
import 'volume_display_name.dart' show confirmedVolumeNumber;

const _editionQualifiers = [
  ['台版', '日版', '港版', '韩版', '英版', '美版', '民间'],
  ['简体版', '繁体版'],
  ['东立', '尖端', '长鸿', '青文', '玉皇朝', '文化传信', '大然'],
  ['连载版', '单行本', '完全版', '文库版', '新装版', '爱藏版', '豪华版', '合订本'],
  ['彩版', '黑白'],
  ['电子版', '扫描版'],
  ['单页', '双页'],
  ['1080P', '2K', '4K', '8K'],
];

typedef _VolumeSlot = ({Object id, Set<String> labels});

int seriesVolumeCount(SeriesSummary summary, SeriesVolumeCountMode mode) {
  if (mode == SeriesVolumeCountMode.allEditions || summary.documents.isEmpty) {
    return summary.publicationCount;
  }
  Iterable<List<_VolumeSlot>> editions = [
    [
      for (final entry in summary.documents)
        (
          id: switch (confirmedVolumeNumber(entry.publication)) {
            final int number when number >= 0 => number,
            _ => entry.publication.id,
          },
          labels: {
            for (final label in editionLabelsForEntry(entry))
              canonicalEditionQualifier(label),
          },
        ),
    ],
  ];
  for (final qualifiers in _editionQualifiers) {
    editions = editions.expand((edition) => _splitEdition(edition, qualifiers));
  }
  return editions.fold(
    0,
    (largest, edition) =>
        math.max(largest, {for (final volume in edition) volume.id}.length),
  );
}

Iterable<List<_VolumeSlot>> _splitEdition(
  List<_VolumeSlot> edition,
  List<String> qualifiers,
) {
  final variants = <String?, List<_VolumeSlot>>{};
  for (final volume in edition) {
    final qualifier = qualifiers.where(volume.labels.contains).firstOrNull;
    variants.putIfAbsent(qualifier, () => []).add(volume);
  }
  // An occasionally omitted qualifier does not establish a second edition.
  return variants.keys.nonNulls.length > 1 ? variants.values : [edition];
}
