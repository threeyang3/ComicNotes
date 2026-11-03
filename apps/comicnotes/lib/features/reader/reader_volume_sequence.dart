import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../library/document_edition_editor.dart' show fileEdition;
import '../library/import_title.dart' show ImportTitle;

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
      if (entry.series.id != current.series.id) continue;
      byVolume.putIfAbsent(_volumeKey(entry), () => []).add(entry);
    }
    final currentKey = _volumeKey(current);
    final currentGroup = _VolumeGroup(byVolume.remove(currentKey)!);
    final groups = [
      for (final entries in byVolume.values)
        _VolumeGroup(entries, excludingDocument: current.document.id),
    ].where((group) => group.candidates.isNotEmpty).toList();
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
      return ReaderVolumeSequence._(null, null, List.unmodifiable(unordered));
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
    );
  }

  const ReaderVolumeSequence._(this.previous, this.next, this.unordered);

  final ReaderVolumeTarget? previous;
  final ReaderVolumeTarget? next;

  /// These titles have no unique position relative to the current volume.
  final List<ReaderVolumeTarget> unordered;
}

class ReaderVolumeTarget {
  const ReaderVolumeTarget._(this.publication, this.candidates, this.gap);

  final Publication publication;
  final List<LibraryEntry> candidates;
  final ({int first, int last})? gap;

  String get title => _volumeTitle(publication);

  LibraryEntry? preferred(LibraryEntry current, {DocumentId? remembered}) {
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

String? readerVolumeEdition(LibraryEntry entry) =>
    normalizeDocumentEdition(fileEdition(entry));

String readerVolumeTitle(LibraryEntry entry) {
  final title = _volumeTitle(entry.publication);
  final edition = readerVolumeEdition(entry);
  return edition == null ? title : '$title · $edition';
}

String _volumeTitle(Publication publication) {
  final number = _confirmedNumber(publication);
  return number == null ? publication.title : ImportTitle.volumeLabel(number);
}

int? _confirmedNumber(Publication publication) =>
    publication.type == PublicationType.volume ? publication.number : null;

(int?, PublicationId?) _volumeKey(LibraryEntry entry) {
  final number = _confirmedNumber(entry.publication);
  return (number, number == null ? entry.publication.id : null);
}

class _VolumeGroup {
  _VolumeGroup(List<LibraryEntry> entries, {DocumentId? excludingDocument})
    : publication =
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
      position = _readingPosition(entries);

  final Publication publication;
  final List<LibraryEntry> candidates;
  final int? position;
  int? get number => _confirmedNumber(publication);

  ReaderVolumeTarget target({({int first, int last})? gap}) =>
      ReaderVolumeTarget._(publication, candidates, gap);
}

int? _readingPosition(List<LibraryEntry> entries) {
  final number = _confirmedNumber(entries.first.publication);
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
