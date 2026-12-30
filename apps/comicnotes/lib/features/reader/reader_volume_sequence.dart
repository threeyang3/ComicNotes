import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../library/edition_tags.dart'
    show editionDisplayLabel, editionIdentityLabel, editionLabelsForEntry;
import '../library/series_edition_filter.dart';
import '../library/import_title.dart' show ImportTitle;
import '../library/publication_names.dart' show publicationFullName;
import '../library/publication_section.dart';
import '../library/series_reading_editions.dart' show seriesReadingEditionKey;
import '../library/volume_display_name.dart'
    show confirmedVolumeNumber, volumeNumber;

/// Volume ordering and version selection are separate from opening a replica.
class ReaderVolumeSequence {
  factory ReaderVolumeSequence(
    Iterable<LibraryEntry> entries,
    LibraryEntry current,
  ) {
    // Each import can allocate its own PublicationId. Equal confirmed volume
    // numbers in the same series still offer versions of that reading slot.
    final byVolume = <(int?, PublicationId?), List<LibraryEntry>>{};
    for (final entry in [...entries, current]) {
      if (entry.series.id != current.series.id ||
          !_sharesReadingSequence(current, entry)) {
        continue;
      }
      byVolume.putIfAbsent(_volumeKey(entry), () => []).add(entry);
    }
    final currentKey = _volumeKey(current);
    final currentGroup = _VolumeGroup(
      byVolume.remove(currentKey)!,
      currentKey.$1,
    );
    final groups = [
      for (final group in byVolume.entries)
        _VolumeGroup(
          group.value,
          group.key.$1,
          excludingDocument: current.document.id,
        ),
    ].where((group) => group.candidates.isNotEmpty).toList();
    final volumes = [currentGroup, ...groups]..sort(_compareGroups);
    final targets = List<ReaderVolumeTarget>.unmodifiable(
      volumes.map((group) => group.target()),
    );
    final positions = <int, List<_VolumeGroup>>{};
    for (final group in [currentGroup, ...groups]) {
      if (group.position case final position?) {
        positions.putIfAbsent(position, () => []).add(group);
      }
    }
    final unordered =
        [
          for (final group in groups)
            if (currentGroup.position == null ||
                group.position == null ||
                positions[group.position]!.length > 1)
              group.target(),
        ]..sort((a, b) {
          final titleOrder = a.title.compareTo(b.title);
          return titleOrder != 0
              ? titleOrder
              : a.publication.id.value.compareTo(b.publication.id.value);
        });
    final currentPosition = currentGroup.position;
    if (currentPosition == null) {
      return ReaderVolumeSequence._(
        null,
        null,
        List.unmodifiable(unordered),
        targets,
        unordered.isNotEmpty,
      );
    }
    final ordered = positions.keys.toList()..sort();
    final previous = ordered
        .where((order) => order < currentPosition)
        .lastOrNull;
    final next = ordered.where((order) => order > currentPosition).firstOrNull;
    final registeredNumbers = [
      ?currentGroup.number,
      for (final (number, _) in byVolume.keys) ?number,
    ]..sort();

    ReaderVolumeTarget? adjacent(int? position, {required bool forwards}) {
      if (position == null || positions[position]!.length != 1) return null;
      final group = positions[position]!.single;
      final from = currentGroup.number;
      final to = group.number;
      final gap = from == null || to == null
          ? null
          : forwards
          ? _unregisteredVolumes(from, to, registeredNumbers)
          : _unregisteredVolumes(to, from, registeredNumbers);
      return group.target(gap: gap);
    }

    return ReaderVolumeSequence._(
      adjacent(previous, forwards: false),
      adjacent(next, forwards: true),
      List.unmodifiable(unordered),
      targets,
      positions[currentPosition]!.length > 1 ||
          (next != null && positions[next]!.length > 1),
    );
  }

  const ReaderVolumeSequence._(
    this.previous,
    this.next,
    this.unordered,
    this.volumes,
    this.hasAmbiguousNextOrder,
  );

  final ReaderVolumeTarget? previous;
  final ReaderVolumeTarget? next;

  /// These titles have no unique position relative to the current volume.
  final List<ReaderVolumeTarget> unordered;

  /// Titles in the current reading sequence, with all files of each title.
  final List<ReaderVolumeTarget> volumes;

  /// The current or next reading slot has no unique order.
  final bool hasAmbiguousNextOrder;

  LibraryEntry? automaticLocalNext(LibraryEntry current) {
    final target = next;
    if (target == null ||
        hasAmbiguousNextOrder ||
        target.gap != null ||
        !_hasLocalReplica(current)) {
      return null;
    }
    final edition = seriesReadingEditionKey(current);
    if (edition == '[]' &&
        (target.candidates.length != 1 ||
            !volumes.any(
              (volume) =>
                  volume.candidates.singleOrNull?.document.id ==
                  current.document.id,
            ))) {
      return null;
    }
    final sameEdition = target.candidates
        .where((candidate) => seriesReadingEditionKey(candidate) == edition)
        .singleOrNull;
    if (sameEdition == null || !_hasLocalReplica(sameEdition)) return null;

    // A number held only by a different edition cannot fill this edition's gap.
    final editionSequence = ReaderVolumeSequence(
      volumes
          .expand((volume) => volume.candidates)
          .where((entry) => seriesReadingEditionKey(entry) == edition),
      current,
    );
    final editionNext = editionSequence.next;
    return !editionSequence.hasAmbiguousNextOrder &&
            editionNext?.gap == null &&
            editionNext?.candidates.singleOrNull?.document.id ==
                sameEdition.document.id
        ? sameEdition
        : null;
  }
}

bool _hasLocalReplica(LibraryEntry entry) => switch (entry.replica) {
  DocumentReplica(
    kind: DocumentReplicaKind.local || DocumentReplicaKind.managedLocal,
    availability: DocumentAvailability.available,
  ) =>
    true,
  _ => false,
};

bool _sharesReadingSequence(LibraryEntry current, LibraryEntry entry) {
  final section = PublicationSection.forType(current.publication.type);
  final other = PublicationSection.forType(entry.publication.type);
  if (section == other) return true;
  // Keep an SP in the main reading order when it was explicitly positioned.
  return (section == PublicationSection.main &&
          other == PublicationSection.special &&
          entry.publication.sortOrder != 0) ||
      (section == PublicationSection.special &&
          current.publication.sortOrder != 0 &&
          other == PublicationSection.main);
}

class ReaderVolumeTarget {
  const ReaderVolumeTarget._(
    this.publication,
    this.candidates,
    this.gap,
    this.isNumbered,
  );

  final Publication publication;
  final List<LibraryEntry> candidates;
  final ({int first, int last})? gap;

  String get title => _volumeTitle(publication);
  final bool isNumbered;

  LibraryEntry? preferred(
    LibraryEntry current, {
    DocumentId? remembered,
    SeriesEditionFilter? selectedEdition,
  }) {
    if (selectedEdition != null &&
        selectedEdition.selectsEdition &&
        selectedEdition.matchesLabels(editionLabelsForEntry(current))) {
      final matching = candidates
          .where(
            (entry) =>
                selectedEdition.matchesLabels(editionLabelsForEntry(entry)),
          )
          .toList(growable: false);
      return matching
              .where((entry) => entry.document.id == remembered)
              .firstOrNull ??
          matching.singleOrNull;
    }
    final chosen = candidates
        .where((candidate) => candidate.document.id == remembered)
        .firstOrNull;
    if (chosen != null) return chosen;
    final edition = readerVolumeEdition(current);
    final matching = edition == null
        ? <LibraryEntry>[]
        : candidates
              .where((candidate) => readerVolumeEdition(candidate) == edition)
              .toList();
    if (matching.length == 1) return matching.single;
    if (candidates.length != 1) return null;
    final only = candidates.single;
    return edition == null || readerVolumeEdition(only) == null ? only : null;
  }
}

String? readerVolumeEdition(LibraryEntry entry) => editionIdentityLabel(entry);

// Older imports used the same filename for the volume and its document.
// Reuse its display hint without treating it as a confirmed reading order.
int? readerVolumeSuggestedNumber(LibraryEntry entry) =>
    entry.publication.type == PublicationType.volume &&
        !entry.publication.hasDisplayTitle &&
        entry.publication.number == null &&
        entry.document.title == entry.publication.title
    ? volumeNumber(entry)
    : null;

String readerVolumeTitle(LibraryEntry entry, {bool includeEdition = true}) {
  final suggestedNumber = readerVolumeSuggestedNumber(entry);
  final title = suggestedNumber == null
      ? _volumeTitle(entry.publication)
      : ImportTitle.displayVolumeLabel(suggestedNumber);
  final edition = includeEdition ? editionDisplayLabel(entry) : null;
  return edition == null ? title : '$title · $edition';
}

String readerVolumeDetails(
  LibraryEntry entry, {
  bool includeTitle = true,
  bool includeFormat = true,
}) => [
  if (includeTitle) publicationFullName(entry),
  if (includeFormat) entry.document.format.name.toUpperCase(),
  switch (entry.replica) {
    null => tr('读取位置待确认'),
    final replica when replica.availability != DocumentAvailability.available =>
      tr('当前副本暂不可用'),
    final replica when replica.kind == DocumentReplicaKind.remote => tr('远程副本'),
    _ => tr('本地副本'),
  },
].join(' · ');

String _volumeTitle(Publication publication) {
  final number = confirmedVolumeNumber(publication);
  return number == null || publication.hasDisplayTitle
      ? publication.title
      : ImportTitle.displayVolumeLabel(number);
}

(int?, PublicationId?) _volumeKey(LibraryEntry entry) {
  final publication = entry.publication;
  int? number = confirmedVolumeNumber(publication);
  if (number == null &&
      publication.type == PublicationType.volume &&
      !publication.hasDisplayTitle) {
    // Older imports may only carry the volume in their work-qualified title.
    // Bare numeric suffixes and conflicting file titles remain unordered.
    final titleNumber = ImportTitle.explicitSeriesVolume(
      publication.title,
      entry.series.title,
    );
    final file = entry.document.title;
    if (titleNumber != null &&
        (file == null ||
            file == publication.title ||
            ImportTitle.explicitSeriesVolume(file, entry.series.title) ==
                titleNumber)) {
      number = titleNumber;
    }
  }
  return (number, number == null ? publication.id : null);
}

class _VolumeGroup {
  _VolumeGroup(
    List<LibraryEntry> entries,
    this.number, {
    DocumentId? excludingDocument,
  }) : publication =
           (entries.map((entry) => entry.publication).toList()
                 ..sort((a, b) => a.id.value.compareTo(b.id.value)))
               .first,
       candidates = List.unmodifiable(
         <DocumentId, LibraryEntry>{
             for (final entry in entries)
               if (entry.document.id != excludingDocument)
                 entry.document.id: entry,
           }.values.toList()
           ..sort((a, b) => a.document.id.value.compareTo(b.document.id.value)),
       ),
       position = _readingPosition(entries, number);

  final Publication publication;
  final List<LibraryEntry> candidates;
  final int? position;
  final int? number;

  ReaderVolumeTarget target({({int first, int last})? gap}) =>
      ReaderVolumeTarget._(publication, candidates, gap, number != null);
}

int _compareGroups(_VolumeGroup a, _VolumeGroup b) {
  final aPosition = a.position;
  final bPosition = b.position;
  final order = switch ((aPosition, bPosition)) {
    (final a?, final b?) => a.compareTo(b),
    (null, null) => 0,
    (null, _) => 1,
    (_, null) => -1,
  };
  if (order != 0) return order;
  final titleOrder = a.publication.title.compareTo(b.publication.title);
  return titleOrder != 0
      ? titleOrder
      : a.publication.id.value.compareTo(b.publication.id.value);
}

int? _readingPosition(List<LibraryEntry> entries, int? number) {
  final explicit = {
    for (final entry in entries)
      if (entry.publication.sortOrder != 0 &&
          entry.publication.sortOrder != number)
        entry.publication.sortOrder,
  };
  if (explicit.length > 1) return null;
  return explicit.firstOrNull ?? number;
}

({int first, int last})? _unregisteredVolumes(
  int from,
  int to,
  List<int> registered,
) {
  if (to <= from + 1) return null;
  var first = from + 1;
  for (final number in registered) {
    if (number < first) continue;
    if (number >= to) break;
    if (number > first) return (first: first, last: number - 1);
    first++;
  }
  return first < to ? (first: first, last: to - 1) : null;
}
