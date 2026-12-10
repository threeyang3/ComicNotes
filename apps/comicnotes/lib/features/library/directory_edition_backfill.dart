import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../folders/folder_settings.dart';
import '../reader/reader_preferences_store.dart';
import '../sources/remote_import_titles.dart';
import 'edition_tags.dart';

class DirectoryEditionBackfillResult {
  const DirectoryEditionBackfillResult({
    required this.updated,
    required this.unchanged,
    required this.unable,
    required this.failed,
    required this.cancelled,
  });

  final int updated, unchanged, unable, failed;
  final bool cancelled;
}

/// Supplements saved editions from the selected entries' original directories.
/// Remote lookups request only the metadata of already registered files.
Future<DirectoryEditionBackfillResult> backfillDirectoryEditions({
  required LibraryCatalog catalog,
  required Iterable<DocumentId> documents,
  required ReaderPreferencesStore preferences,
  DocumentReplicaStore? replicas,
  SourceRegistry? registry,
  CancellationToken? cancellation,
}) async {
  final ready =
      <DocumentId, ({_OriginalLocations locations, _Lookup lookup})>{};
  var updated = 0, unchanged = 0, unable = 0, failed = 0;

  for (final id in documents.toSet()) {
    if (cancellation?.isCancelled == true) break;
    try {
      final entry = catalog.browseDocument(id);
      if (entry == null) {
        unable++;
      } else if (entry.editionIsManual) {
        unchanged++;
      } else {
        final locations = _locations(entry, preferences, replicas);
        final lookup = await _lookup(locations, registry, cancellation);
        ready[id] = (locations: locations, lookup: lookup);
      }
    } catch (_) {
      if (cancellation?.isCancelled == true) break;
      failed++;
    }
  }

  List<_EditionUpdate> review() {
    final edits = <_EditionUpdate>[];
    for (final MapEntry(key: id, value: checked) in ready.entries) {
      try {
        final entry = catalog.browseDocument(id);
        if (entry == null) {
          unable++;
        } else if (entry.editionIsManual) {
          unchanged++;
        } else if (!checked.locations.matches(
          _locations(entry, preferences, replicas),
        )) {
          unable++;
        } else if (checked.lookup.paths.isEmpty) {
          if (checked.lookup.failed) {
            failed++;
          } else {
            unable++;
          }
        } else {
          final proposal = _propose(catalog, entry, checked.lookup.paths);
          if (proposal.conflict) {
            unable++;
          } else if (proposal.update case final _EditionUpdate update) {
            edits.add(update);
          } else {
            unchanged++;
          }
        }
      } catch (_) {
        failed++;
      }
    }
    return edits;
  }

  final cancelled = cancellation?.isCancelled == true;
  if (!cancelled && ready.isNotEmpty) {
    if (catalog is SqliteLibraryCatalog) {
      var writeCount = ready.length;
      try {
        catalog.commitOrganizationChanges(() {
          final edits = review();
          writeCount = edits.length;
          for (final edit in edits) {
            catalog.saveDocumentEdition(edit.id, edit.edition, manual: false);
          }
        }, notify: false);
        updated = writeCount;
      } catch (_) {
        failed += writeCount;
      }
    } else {
      for (final edit in review()) {
        try {
          catalog.saveDocumentEdition(edit.id, edit.edition, manual: false);
          updated++;
        } catch (_) {
          failed++;
        }
      }
    }
  }
  return DirectoryEditionBackfillResult(
    updated: updated,
    unchanged: unchanged,
    unable: unable,
    failed: failed,
    cancelled: cancelled,
  );
}

typedef _SourceLocation = ({
  SourceId source,
  SourceLocator locator,
  DocumentReplicaKind kind,
});

class _OriginalLocations {
  const _OriginalLocations(
    this.origins,
    this.replicas,
    this.folder,
    this.format,
    this.fingerprint,
  );

  final Set<String> origins;
  final Set<_SourceLocation> replicas;
  final FolderLocation? folder;
  final DocumentFormat format;
  final String? fingerprint;

  bool matches(_OriginalLocations other) =>
      format == other.format &&
      fingerprint == other.fingerprint &&
      setEquals(origins, other.origins) &&
      setEquals(replicas, other.replicas) &&
      folder?.key == other.folder?.key &&
      folder?.displayPath == other.folder?.displayPath;
}

_OriginalLocations _locations(
  LibraryEntry entry,
  ReaderPreferencesStore preferences,
  DocumentReplicaStore? replicas,
) {
  final copies = [
    ...?replicas?.replicasForDocument(entry.document.id),
    ?entry.replica,
  ];
  final replicaPaths = {
    for (final replica in copies)
      if (replica.kind != DocumentReplicaKind.local)
        _absoluteOriginalPath(replica.location),
  };
  return _OriginalLocations(
    {
      for (final origin in entry.originLocations)
        if (_absoluteOriginalPath(origin) case final String path
            when !replicaPaths.contains(path))
          path,
    },
    {
      for (final replica in copies)
        if (replica.kind != DocumentReplicaKind.managedLocal)
          (
            source: replica.sourceId,
            locator: replica.locator,
            kind: replica.kind,
          ),
    },
    preferences.folderForDocument(entry.document.id.value),
    entry.document.format,
    entry.document.fingerprint,
  );
}

typedef _DirectoryEvidence = ({List<String> directories, String? fileName});
typedef _Lookup = ({List<_DirectoryEvidence> paths, bool failed});

Future<_Lookup> _lookup(
  _OriginalLocations locations,
  SourceRegistry? registry,
  CancellationToken? cancellation,
) async {
  final paths = <_DirectoryEvidence>[
    for (final origin in locations.origins) _pathEvidence(origin),
  ];
  final folder = _folderEvidence(locations.folder);
  if (folder != null) paths.add(folder);
  var failed = false;
  for (final replica in locations.replicas) {
    cancellation?.throwIfCancelled();
    if (replica.kind == DocumentReplicaKind.local) {
      if (_absoluteOriginalPath(replica.locator.value) case final String path) {
        paths.add(_pathEvidence(path));
      }
    } else if (registry?.contains(replica.source) == true) {
      final source = registry!.require(replica.source);
      if (!source.capabilities.stat) continue;
      try {
        final binding = SourceBinding(registry, source)..check(cancellation);
        final reading = source.stat(
          replica.locator,
          cancellation: cancellation,
        );
        final stat = await (cancellation?.wait(reading) ?? reading);
        binding.check(cancellation);
        final expectedKind = locations.format == DocumentFormat.folder
            ? SourceEntryKind.directory
            : SourceEntryKind.file;
        if (stat.locator == replica.locator && stat.kind == expectedKind) {
          final path = _remotePathEvidence(stat);
          if (path != null) paths.add(path);
        }
      } catch (_) {
        cancellation?.throwIfCancelled();
        failed = true;
      }
    }
  }
  return (paths: paths, failed: failed);
}

String? _absoluteOriginalPath(String? value) {
  if (value == null || value.contains(RegExp(r'[\x00-\x1f]'))) return null;
  if (value.startsWith('file:///')) {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.hasQuery || uri.hasFragment) return null;
    try {
      return _absoluteOriginalPath(
        uri.toFilePath(windows: RegExp(r'^/[A-Za-z]:/').hasMatch(uri.path)),
      );
    } on UnsupportedError {
      return null;
    }
  }
  if ((value.startsWith('/') && !value.startsWith('//')) ||
      RegExp(r'^[A-Za-z]:[/\\]').hasMatch(value) ||
      value.startsWith(r'\\')) {
    final context = value.startsWith('/') ? p.posix : p.windows;
    return context.normalize(value);
  }
  return null;
}

_DirectoryEvidence _pathEvidence(String path) => (
  directories: editionDirectoriesForFilePath(path),
  fileName: (path.contains(r'\') ? p.windows : p.posix).basename(path),
);

_DirectoryEvidence? _remotePathEvidence(SourceStat stat) {
  final path = stat.path;
  if (path == null ||
      !path.startsWith('/') ||
      path.startsWith('//') ||
      path.contains(RegExp(r'[\x00-\x1f]'))) {
    return null;
  }
  final components = providerDirectoryNames(path, entryName: stat.name);
  return components.isEmpty
      ? null
      : (directories: components.sublist(1), fileName: components.first);
}

_DirectoryEvidence? _folderEvidence(FolderLocation? folder) {
  if (folder == null) return null;
  final displayPath = folder.displayPath;
  if (folder.provider == 'local' ||
      (displayPath.startsWith('/') && !displayPath.contains(' / '))) {
    if (_absoluteOriginalPath(displayPath) case final String path) {
      return (
        directories: editionDirectoriesForFilePath('$path/filename'),
        fileName: null,
      );
    }
  }
  // The source-browser breadcrumb starts with its account display name.
  final trail = displayPath.split(' / ');
  if (trail.length != folder.ancestors.length + 1 || trail.length < 2) {
    return null;
  }
  return (
    directories: trail.reversed.take(trail.length - 1).toList(),
    fileName: null,
  );
}

typedef _EditionUpdate = ({DocumentId id, String edition});

typedef _Proposal = ({_EditionUpdate? update, bool conflict});
const _Proposal _unchanged = (update: null, conflict: false);
const _Proposal _conflict = (update: null, conflict: true);

_Proposal _propose(
  LibraryCatalog catalog,
  LibraryEntry entry,
  List<_DirectoryEvidence> sources,
) {
  final id = entry.document.id;
  final fingerprint = entry.document.fingerprint;
  final previous = entry.edition;
  String? sourceEdition;
  if (catalog is SqliteLibraryCatalog &&
      fingerprint != null &&
      fingerprint.isNotEmpty &&
      entry.document.pageCount > 0) {
    if (catalog.editorialState(id).hasConflicts ||
        catalog.editorialDraft(id) != null) {
      return _unchanged;
    }
    final editorial = catalog.editorialContent(id);
    if (editorial?.metadata.containsKey(EditorialField.edition) == true) {
      sourceEdition = editorial!.metadata[EditorialField.edition];
      if (sourceEdition == null) return _unchanged;
    }
  }
  final publisher = entry.editionPublisher;
  // Preserve legacy edition labels when official metadata makes their origin
  // ambiguous. The directory alone cannot decide how to reinterpret them.
  if (publisher?.trim().isNotEmpty == true &&
      sourceEdition == null &&
      // l10n-ignore
      splitEditionValue(previous).contains('民间')) {
    // l10n-ignore
    // l10n-ignore
    return _conflict;
  }

  final proposals = <String>{};
  final directoryLabels = <String>{};
  final base = sourceEdition ?? previous;
  final prior = [if (sourceEdition != null && previous != null) previous];
  for (final source in sources) {
    final fileName = entry.document.originalFilename ?? source.fileName;
    String? infer(String? edition, Iterable<String> directories) =>
        editionWithDirectoryHints(
          edition,
          directories: directories,
          fileName: fileName,
          publisher: publisher,
        );
    final inferred = infer(sourceEdition, source.directories);
    if (inferred != null && inferred != infer(sourceEdition, const [])) {
      directoryLabels.add(inferred);
    }
    final proposal = infer(base, [...prior, ...source.directories]);
    if (proposal != null && proposal != infer(base, prior)) {
      proposals.add(proposal);
    }
  }
  // A shorter saved trail may support the same edition with fewer tags.
  // Choose a more complete result only when it contains all the other hints.
  final edition = _agreedEdition(proposals);
  if ((directoryLabels.isNotEmpty && _agreedEdition(directoryLabels) == null) ||
      (proposals.isNotEmpty && edition == null)) {
    return _conflict;
  }
  if (edition == null || edition == previous) return _unchanged;
  return (update: (id: id, edition: edition), conflict: false);
}

String? _agreedEdition(Set<String> labels) {
  if (labels.length < 2) return labels.firstOrNull;
  final byEdition = {
    for (final edition in labels) edition: splitEditionValue(edition).toSet(),
  };
  final allLabels = byEdition.values.expand((tags) => tags).toSet();
  return byEdition.entries
      .where((entry) => entry.value.containsAll(allLabels))
      .firstOrNull
      ?.key;
}
