import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../../platform/local_file_access.dart';

class BookFilePath {
  const BookFilePath(this.label, this.path, {this.isLocal = false});

  final String label;
  final String path;
  final bool isLocal;
}

List<DocumentReplica> _replicas(
  LibraryEntry entry,
  Iterable<DocumentReplica>? replicas,
) => {
  for (final replica in [...?replicas, ?entry.replica]) replica.id: replica,
}.values.toList();

/// Paths already in the catalog can be displayed even if the source is offline.
/// Source locators that are opaque IDs are deliberately not presented as paths.
List<BookFilePath> knownBookFilePaths(
  LibraryEntry entry, {
  Iterable<DocumentReplica>? replicas,
  SourceRegistry? sources,
}) {
  final result = <BookFilePath>[];
  for (final replica in _replicas(entry, replicas)) {
    final path = _locatorPath(replica.location);
    if (path == null) continue;
    final remote = replica.kind == DocumentReplicaKind.remote;
    final source = remote && sources?.contains(replica.sourceId) == true
        ? sources!.require(replica.sourceId).displayName
        : null;
    result.add(
      BookFilePath(
        remote
            ? source == null
                  ? tr('网盘路径')
                  : trf('网盘路径 · {source}', {'source': source})
            : replica.kind == DocumentReplicaKind.managedLocal
            ? tr('本机副本路径')
            : tr('本地路径'),
        path,
        isLocal: !remote,
      ),
    );
  }
  for (final location in entry.originLocations) {
    if (LocalFileAccess.isAndroidSelection(location)) continue;
    final path = _locatorPath(location);
    if (path != null && !result.any((value) => value.path == path)) {
      result.add(BookFilePath(tr('原始位置'), path, isLocal: true));
    }
  }
  return result;
}

/// Resolve opaque cloud file IDs only when the user opens file details. This
/// reads source metadata, never archive content or temporary download URLs.
Future<List<BookFilePath>> loadBookFilePaths(
  LibraryEntry entry, {
  SourceRegistry? sources,
  Iterable<DocumentReplica>? replicas,
}) async {
  final copies = _replicas(entry, replicas);
  final result = knownBookFilePaths(entry, replicas: copies, sources: sources);
  if (sources == null) return result;
  for (final replica in copies) {
    if (replica.kind != DocumentReplicaKind.remote ||
        _locatorPath(replica.location) != null ||
        !sources.contains(replica.sourceId)) {
      continue;
    }
    final source = sources.require(replica.sourceId);
    if (!source.capabilities.stat) continue;
    final binding = SourceBinding(sources, source);
    try {
      binding.check();
      final stat = await source.stat(replica.locator);
      binding.check();
      if (stat.locator != replica.locator) continue;
      final path = _absolutePath(stat.path);
      if (path != null) {
        final label = trf('网盘路径 · {source}', {'source': source.displayName});
        if (!result.any(
          (value) => value.label == label && value.path == path,
        )) {
          result.add(BookFilePath(label, path));
        }
      }
    } on Exception {
      // A disconnected source must not hide known local or historical paths.
    }
  }
  return result;
}

String? _absolutePath(String? value) {
  if (value == null || value.contains(RegExp(r'[\x00-\x1f]'))) return null;
  if (value.startsWith('/') && !value.startsWith('//') ||
      RegExp(r'^[A-Za-z]:[/\\]').hasMatch(value) ||
      value.startsWith(r'\\')) {
    return value;
  }
  return null;
}

String? _locatorPath(String value) {
  final absolute = _absolutePath(value);
  if (absolute != null) return absolute;
  if (!value.startsWith('webdav:/') && !value.startsWith('file:///')) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty ||
      uri.host.isNotEmpty) {
    return null;
  }
  try {
    return _absolutePath(Uri.decodeComponent(uri.path));
  } on FormatException {
    return null;
  }
}
