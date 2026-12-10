import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'publication_section.dart';
import 'volume_display_name.dart';

class SeriesVolumeGroup {
  const SeriesVolumeGroup(this.label, this.entries);

  final String label;
  final List<LibraryEntry> entries;
}

int? seriesVolumeSortNumber(LibraryEntry entry) {
  final publication = entry.publication;
  if (!PublicationSection.main.includes(entry)) {
    return publication.sortOrder == 0
        ? publication.number
        : publication.sortOrder;
  }
  return _chapterSpan(publication.title)?.first ??
      publication.number ??
      volumeNumber(entry);
}

/// Groups consecutive entries without changing the current sort order.
List<SeriesVolumeGroup> groupSeriesVolumes(
  List<LibraryEntry> sorted, {
  required bool byNumber,
  int groupSize = 10,
}) {
  if (groupSize < 1) {
    throw ArgumentError.value(groupSize, 'groupSize', 'must be positive');
  }
  final spans = byNumber ? sorted.map(_numberSpan).toList() : null;
  final groups = <SeriesVolumeGroup>[];
  var start = 0;
  while (start < sorted.length) {
    // Keep adjacent versions together within a bounded number of files.
    final limit = math.min(
      start + (byNumber ? 2 * groupSize : groupSize),
      sorted.length,
    );
    var end = start;
    var units = 0;
    while (end < limit) {
      final sameUnit =
          end > start &&
          spans != null &&
          (sorted[end - 1].publication.id == sorted[end].publication.id ||
              (spans[end] != null && spans[end - 1] == spans[end]));
      if (!sameUnit) {
        if (units == groupSize) break;
        units++;
      }
      end++;
    }
    groups.add(
      SeriesVolumeGroup(
        _groupLabel(spans, start, end),
        sorted.sublist(start, end),
      ),
    );
    start = end;
  }
  return groups;
}

typedef _NumberSpan = ({bool chapter, int first, int last});

final _chapterTitle = RegExp(
  r'^第\s*([0-9０-９]+)(?:\s*[-–—－～~至]\s*([0-9０-９]+))?\s*[话話章回]$', // l10n-ignore
);

_NumberSpan? _chapterSpan(String title) {
  final match = _chapterTitle.firstMatch(title.trim());
  if (match == null) return null;
  final first = _chapterNumber(match[1]!);
  final last = match[2] == null ? first : _chapterNumber(match[2]!);
  if (first == null || last == null || last < first) return null;
  return (chapter: true, first: first, last: last);
}

int? _chapterNumber(String digits) => int.tryParse(
  String.fromCharCodes(
    digits.codeUnits.map((unit) => unit >= 0xff10 ? unit - 0xfee0 : unit),
  ),
);

_NumberSpan? _numberSpan(LibraryEntry entry) {
  final chapters = _chapterSpan(entry.publication.title);
  if (chapters != null) return chapters;
  final number = volumeNumber(entry);
  if (number == null) return null;
  return switch (entry.publication.type) {
    PublicationType.volume => (chapter: false, first: number, last: number),
    PublicationType.chapter => (chapter: true, first: number, last: number),
    _ => null,
  };
}

String _groupLabel(List<_NumberSpan?>? spans, int start, int end) {
  final indexLabel = end == start + 1
      ? trf('第 {end} 项', {'end': end})
      : trf('第 {start}–{end} 项', {'start': start + 1, 'end': end});
  final first = spans?[start];
  if (first == null) return indexLabel;
  final chapter = first.chapter;
  var low = first.first;
  var high = first.last;
  for (var index = start + 1; index < end; index++) {
    final span = spans![index];
    if (span == null || span.chapter != chapter) return indexLabel;
    low = math.min(low, span.first);
    high = math.max(high, span.last);
  }
  String display(int number) =>
      chapter ? number.toString().padLeft(3, '0') : number.toString();
  final range = low == high ? display(low) : '${display(low)}–${display(high)}';
  return chapter
      ? trf('第{range}话', {'range': range})
      : trf('第 {range} 卷', {'range': range});
}
