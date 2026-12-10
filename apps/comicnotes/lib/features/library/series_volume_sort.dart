import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'series_volume_groups.dart';
import 'volume_display_name.dart';

enum SeriesVolumeSort {
  numberAscending('卷号升序'),
  numberDescending('卷号降序'),
  recentRead('最近阅读'),
  recentAdded('最近添加'),
  filename('文件名');

  const SeriesVolumeSort(this._label);
  final String _label;
  String get label => tr(_label);

  bool get byNumber => this == numberAscending || this == numberDescending;
}

int compareSeriesVolumes(
  SeriesVolumeSort sort,
  LibraryEntry a,
  LibraryEntry b,
) {
  final aTitle = a.document.title ?? a.publication.title;
  final bTitle = b.document.title ?? b.publication.title;
  final aNumber = sort.byNumber
      ? seriesVolumeSortNumber(a)
      : a.publication.number ?? volumeNumber(a);
  final bNumber = sort.byNumber
      ? seriesVolumeSortNumber(b)
      : b.publication.number ?? volumeNumber(b);
  final numberOrder = aNumber == null
      ? (bNumber == null ? 0 : 1)
      : bNumber == null
      ? -1
      : aNumber.compareTo(bNumber);
  final titleOrder = aTitle.toLowerCase().compareTo(bTitle.toLowerCase());
  final aRead = a.progress?.updatedAt;
  final bRead = b.progress?.updatedAt;
  final order = switch (sort) {
    SeriesVolumeSort.numberAscending => numberOrder,
    SeriesVolumeSort.numberDescending =>
      aNumber == null || bNumber == null ? numberOrder : -numberOrder,
    SeriesVolumeSort.recentRead =>
      aRead == null
          ? (bRead == null ? 0 : 1)
          : bRead == null
          ? -1
          : bRead.compareTo(aRead),
    SeriesVolumeSort.recentAdded => b.document.createdAt.compareTo(
      a.document.createdAt,
    ),
    SeriesVolumeSort.filename => titleOrder,
  };
  if (order != 0) return order;
  if (numberOrder != 0) return numberOrder;
  if (titleOrder != 0) return titleOrder;
  return a.document.id.value.compareTo(b.document.id.value);
}
