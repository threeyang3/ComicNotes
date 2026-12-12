import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../reader/reader_volume_sequence.dart';
import 'series_reading_editions.dart';

enum SeriesResumeState { inProgress, nextVolume, finished }

class SeriesResume {
  const SeriesResume._(this.state, this.entry, this.previous, {this.gap});

  final SeriesResumeState state;
  final LibraryEntry entry;
  final LibraryEntry previous;
  final ({int first, int last})? gap;

  DateTime? get updatedAt => previous.progress?.updatedAt;
  bool get canContinue => state != SeriesResumeState.finished;
  bool get startsAtBeginning => state != SeriesResumeState.inProgress;
  String get actionLabel => switch (state) {
    SeriesResumeState.inProgress => tr('继续阅读'),
    SeriesResumeState.nextVolume => tr('阅读下一卷'),
    SeriesResumeState.finished => tr('重新阅读'),
  };

  String? get nextVolumeLabel {
    if (state != SeriesResumeState.nextVolume) return null;
    final missing = gap;
    final title = readerVolumeTitle(entry, includeEdition: false);
    return [
      tr('下一卷'),
      title,
      if (missing != null)
        missing.first == missing.last
            ? trf('缺第 {first} 卷', {'first': missing.first})
            : trf('缺第 {first}–{last} 卷', {
                'first': missing.first,
                'last': missing.last,
              }),
    ].join(' · ');
  }
}

/// Resolves a resume target inside the caller's effective reading scope.
/// When that scope contains several editions, follow the latest file's edition.
SeriesResume? resolveSeriesResume(SeriesSummary scope, {LibraryEntry? saved}) {
  final latest =
      saved ??
      scope.lastRead ??
      scope.publications.where((entry) => entry.isRead).firstOrNull;
  if (latest == null) return null;
  if (saved?.progress == null && saved != null && !saved.isRead) return null;
  if (saved?.hasResumePosition == true && !saved!.isRead) {
    return SeriesResume._(SeriesResumeState.inProgress, saved, saved);
  }
  final edition = seriesReadingEditionKey(latest);
  final sameEdition = scope.documents
      .where((entry) => seriesReadingEditionKey(entry) == edition)
      .toList(growable: false);
  if (sameEdition.isEmpty) return null;
  LibraryEntry? inProgress;
  for (final entry in sameEdition) {
    if (entry.isRead || !entry.hasResumePosition) continue;
    if (inProgress == null ||
        entry.progress!.updatedAt.isAfter(inProgress.progress!.updatedAt)) {
      inProgress = entry;
    }
  }
  if (inProgress != null) {
    return SeriesResume._(SeriesResumeState.inProgress, inProgress, latest);
  }

  var cursor = latest;
  final visited = {latest.document.id};
  ({int first, int last})? gap;
  while (true) {
    final next = ReaderVolumeSequence(sameEdition, cursor).next;
    if (next == null) break;
    gap ??= next.gap;
    final unread = next.candidates.where((entry) => !entry.isRead).toList();
    if (unread.length == 1) {
      return SeriesResume._(
        SeriesResumeState.nextVolume,
        unread.single,
        latest,
        gap: gap,
      );
    }
    if (unread.isNotEmpty) break;
    cursor = next.candidates.first;
    if (!visited.add(cursor.document.id)) break;
  }

  return SeriesResume._(SeriesResumeState.finished, latest, latest);
}
