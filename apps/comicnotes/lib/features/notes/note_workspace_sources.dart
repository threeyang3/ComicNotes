import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'note_sources.dart';

/// Library entries and captured source identities used by the notes workspace.
final class NoteWorkspaceSources {
  NoteWorkspaceSources(
    LibraryCatalog catalog,
    AnnotationStore store, {
    required Iterable<AnnotationKind> kinds,
  }) : _registered = {
         for (final entry in catalog.browseEntries) entry.document.id: entry,
       } {
    _series = _registered.map((id, entry) => MapEntry(id, entry.series.id));
    _publications = _registered.map(
      (id, entry) => MapEntry(id, entry.publication.id),
    );
    for (final note in store.sourceRepresentatives(kinds: kinds)) {
      // A retained online document can be readable without belonging to the
      // formal collection. Resolve only documents actually referenced by notes.
      if (note.documentId.value.startsWith('opds-') &&
          !_registered.containsKey(note.documentId)) {
        final retained = catalog.browseDocument(note.documentId);
        if (retained != null) {
          _registered[note.documentId] = retained;
          _series[note.documentId] = retained.series.id;
          _publications[note.documentId] = retained.publication.id;
        }
      }
      final alias = _verifiedAlias(note, catalog);
      final id = note.documentId;
      if (!_registered.containsKey(id)) {
        _captured.putIfAbsent(id, () => unavailableNoteSource(note));
      }
      // A fallback DocumentId remains distinct from a SeriesId or
      // PublicationId with the same string value.
      _series.putIfAbsent(
        id,
        () => alias?.series.id ?? note.source?.seriesId ?? id,
      );
      _publications.putIfAbsent(
        id,
        () => alias?.publication.id ?? note.publicationId ?? id,
      );
    }
    final ordered = [..._registered.values, ..._captured.values]
      ..sort(_compareEntries);
    entries = List.unmodifiable(ordered);
  }

  final Map<DocumentId, LibraryEntry> _registered;
  final _captured = <DocumentId, LibraryEntry>{};
  late final Map<DocumentId, ValueId> _series, _publications;
  late final List<LibraryEntry> entries;

  LibraryEntry? entryFor(DocumentId? id) => _registered[id] ?? _captured[id];
  LibraryEntry? registeredEntryFor(DocumentId id) => _registered[id];
  ValueId? seriesIdentityFor(DocumentId? id) => _series[id];
  ValueId? publicationIdentityFor(DocumentId? id) => _publications[id];

  LibraryEntry? readableEntryFor(Annotation note, LibraryCatalog catalog) =>
      _registered[note.documentId] ?? _verifiedAlias(note, catalog);

  LibraryEntry? _verifiedAlias(Annotation note, LibraryCatalog catalog) {
    final fingerprint = note.source?.fingerprint;
    final page = note.pageIndex;
    if (fingerprint == null || fingerprint.isEmpty || page == null) return null;
    final candidate =
        _registered[catalog.resolveDocumentAlias(note.documentId)];
    return candidate != null &&
            candidate.document.fingerprint == fingerprint &&
            page >= 0 &&
            page < candidate.document.pageCount
        ? candidate
        : null;
  }

  static int _compareEntries(LibraryEntry a, LibraryEntry b) {
    var order = a.series.title.compareTo(b.series.title);
    if (order == 0) {
      order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
    }
    if (order == 0) {
      order = (a.publication.number ?? 1 << 30).compareTo(
        b.publication.number ?? 1 << 30,
      );
    }
    if (order == 0) {
      order = a.publication.id.value.compareTo(b.publication.id.value);
    }
    return order == 0
        ? a.document.id.value.compareTo(b.document.id.value)
        : order;
  }
}

Iterable<DocumentId> noteSourceIdsMatching(
  Iterable<LibraryEntry> entries,
  String text,
) {
  final query = text.trim().toLowerCase();
  if (query.isEmpty) return const [];
  return entries
      .where(
        (entry) => '${entry.series.title} ${entry.publication.title}'
            .toLowerCase()
            .contains(query),
      )
      .map((entry) => entry.document.id);
}
