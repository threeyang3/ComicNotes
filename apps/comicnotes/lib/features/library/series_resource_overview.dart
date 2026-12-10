// l10n-ignore-file
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'edition_tags.dart' show editionIdentityLabel;
import 'publication_section.dart';
import 'volume_display_name.dart';

/// A read-only snapshot of the registered files for one series.
class SeriesResourceOverview {
  factory SeriesResourceOverview(
    Iterable<LibraryEntry> entries, {
    required Set<DocumentId> availableLocalDocuments,
  }) {
    final documents = <DocumentId, LibraryEntry>{};
    for (final entry in entries) {
      final id = entry.document.id;
      final existing = documents[id];
      if (existing == null || _isMoreRecent(entry, existing)) {
        documents[id] = entry;
      }
    }

    final byEdition = <String?, List<LibraryEntry>>{};
    LibraryEntry? lastRead;
    for (final entry in documents.values) {
      final edition = editionIdentityLabel(entry);
      byEdition.putIfAbsent(edition, () => []).add(entry);
      if (_isMoreRecent(entry, lastRead)) lastRead = entry;
    }
    final knownEditions = byEdition.keys.nonNulls.toList()..sort();
    final editions = [
      for (final edition in [
        ...knownEditions,
        if (byEdition.containsKey(null)) null,
      ])
        SeriesResourceEdition.fromEntries(
          edition,
          byEdition[edition]!,
          availableLocalDocuments,
        ),
    ];
    return SeriesResourceOverview._(
      List.unmodifiable(editions),
      documents.length,
      editions.fold(0, (count, edition) => count + edition.localFileCount),
      lastRead,
    );
  }

  const SeriesResourceOverview._(
    this.editions,
    this.fileCount,
    this.localFileCount,
    this.lastRead,
  );

  final List<SeriesResourceEdition> editions;
  final int fileCount;
  final int localFileCount;
  final LibraryEntry? lastRead;

  List<SeriesResourceEdition> get primaryReadingEditions {
    final main = editions
        .expand((edition) => edition.entries)
        .where(PublicationSection.main.includes)
        .toList();
    if (main.isEmpty || main.length == fileCount) return editions;
    return SeriesResourceOverview(
      main,
      availableLocalDocuments: {
        for (final edition in editions) ...edition.availableLocalDocuments,
      },
    ).editions;
  }
}

class SeriesResourceEdition {
  factory SeriesResourceEdition.fromEntries(
    String? edition,
    List<LibraryEntry> entries,
    Set<DocumentId> availableLocalDocuments,
  ) {
    final registered = <int>{};
    final local = <int>{};
    final completed = <int>{};
    final other = <LibraryEntry>[];
    final localDocuments = <DocumentId>{};
    var canCompareNumbering = edition != null;
    LibraryEntry? lastRead;
    for (final entry in entries) {
      final id = entry.document.id;
      final hasLocalCopy = availableLocalDocuments.contains(id);
      if (hasLocalCopy) localDocuments.add(id);
      if (_isMoreRecent(entry, lastRead)) lastRead = entry;
      final number = confirmedVolumeNumber(entry.publication);
      final hasMixedNumbering =
          _combinedOrPartLabel.hasMatch(entry.publication.title) ||
          _combinedOrPartLabel.hasMatch(entry.document.title ?? '');
      if (hasMixedNumbering &&
          entry.publication.type == PublicationType.volume) {
        canCompareNumbering = false;
      }
      if (number == null ||
          number < 0 ||
          hasMixedNumbering ||
          entry.publication.title.contains('番外') ||
          (entry.document.title?.contains('番外') ?? false)) {
        other.add(entry);
        continue;
      }
      registered.add(number);
      if (hasLocalCopy) local.add(number);
      if (entry.isRead) completed.add(number);
    }
    final registeredVolumes = registered.toList()..sort();
    return SeriesResourceEdition._(
      edition: edition,
      entries: List.unmodifiable(entries),
      registeredVolumes: List.unmodifiable(registeredVolumes),
      localVolumes: List.unmodifiable(local.toList()..sort()),
      completedVolumes: List.unmodifiable(completed.toList()..sort()),
      otherEntries: List.unmodifiable(other),
      availableLocalDocuments: Set.unmodifiable(localDocuments),
      gaps: canCompareNumbering ? _internalGaps(registeredVolumes) : const [],
      canCompareNumbering: canCompareNumbering,
      lastRead: lastRead,
    );
  }

  const SeriesResourceEdition._({
    required this.edition,
    required this.entries,
    required this.registeredVolumes,
    required this.localVolumes,
    required this.completedVolumes,
    required this.otherEntries,
    required this.availableLocalDocuments,
    required this.gaps,
    required this.canCompareNumbering,
    required this.lastRead,
  });

  final String? edition;
  final List<LibraryEntry> entries;
  final List<int> registeredVolumes;
  final List<int> localVolumes;
  final List<int> completedVolumes;
  final List<LibraryEntry> otherEntries;
  final Set<DocumentId> availableLocalDocuments;
  final List<({int first, int last})> gaps;
  final bool canCompareNumbering;
  final LibraryEntry? lastRead;

  int get fileCount => entries.length;
  int get localFileCount => availableLocalDocuments.length;
  int get completedFileCount => entries.where((entry) => entry.isRead).length;
}

bool _isMoreRecent(LibraryEntry candidate, LibraryEntry? previous) {
  final candidateTime = candidate.progress?.updatedAt;
  final previousTime = previous?.progress?.updatedAt;
  return candidateTime != null &&
      (previousTime == null || candidateTime.isAfter(previousTime));
}

// Older imports can have a volume number even when the title describes a
// combined book or a part. Those entries make gap comparisons uncertain.
final _combinedOrPartLabel = RegExp(
  r'合[订訂]本|(?:上下|上中下)[册冊卷巻]|'
  r'(?:^|[\s·（(【\[])\s*[上中下](?:[册冊卷巻篇])?\s*(?:$|[\s·）)】\]])|'
  r'[卷巻][上中下](?:[册冊篇])?$',
);

List<({int first, int last})> _internalGaps(List<int> volumes) =>
    List.unmodifiable([
      for (var i = 1; i < volumes.length; i++)
        if (volumes[i] - volumes[i - 1] > 1)
          (first: volumes[i - 1] + 1, last: volumes[i] - 1),
    ]);
