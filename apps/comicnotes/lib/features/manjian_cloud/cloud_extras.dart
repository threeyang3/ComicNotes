part of 'cloud_library.dart';

bool _safeLink(Object? value) {
  if (value == null) return true;
  final url = Uri.tryParse(value as String);
  if (url == null || url.userInfo.isNotEmpty) return false;
  final sensitive = RegExp(
    r'token|signature|credential|password|secret|api.?key|^sig$|^auth$|^code$|^key$',
    caseSensitive: false,
  );
  return !url.queryParameters.keys.any(sensitive.hasMatch) &&
      !sensitive.hasMatch(url.fragment);
}

class _Extras {
  final chapters = <LibraryChapterDirectory>[];
  final references = <LibraryRemoteReference>[];
  final moves = <LibraryRemoteRelocation>[];
  final byDocument = <DocumentId, List<LibraryRemoteReference>>{};
  final List configs;
  _Extras(_Json? data, Set<String> incoming, Set<String> removed)
    : configs = data == null ? const [] : data['accounts'] as List {
    if (data == null) return;
    validateSourceSyncConfigs(configs);
    bool allowed(String id) {
      if (!incoming.contains(id)) {
        throw const FormatException('Unknown document');
      }
      return !removed.contains(id);
    }

    for (final row in data['chapters'] as List) {
      final entry = row is Map
          ? LibraryChapterDirectory.fromEditorialJson(row)
          : LibraryChapterDirectory.fromJson(row);
      if (allowed(entry.documentId.value)) chapters.add(entry);
    }
    for (final row in data['references'] as List) {
      final ref = LibraryRemoteReference.fromJson(row);
      if (!allowed(ref.documentId)) continue;
      references.add(ref);
      (byDocument[DocumentId(ref.documentId)] ??= []).add(ref);
    }
    for (final row in data['moves'] as List) {
      if (row[0] != 'baidu' && row[0] != 'quark') {
        throw const FormatException('Unknown provider');
      }
      final move = LibraryRemoteRelocation.fromJson(row[1], provider: row[0]);
      if (allowed(move.documentId.value)) moves.add(move);
    }
  }
}

extension _LibraryExtras on CloudLibrary {
  _Json _extras(_Scope scope) {
    final connected = <(String, String), List<SourceId>>{};
    if (accounts case final store?) {
      for (final a in store.all()) {
        if (registry?.contains(a.id) == true &&
            LibraryRemoteReference.hasPortableAccount(
              a.provider,
              a.accountId,
            )) {
          (connected[(a.provider, a.accountId)] ??= []).add(a.id);
        }
      }
    }
    final bound = catalog.reconcileAndExportRemoteReferences({
      for (final e in connected.entries)
        if (e.value.length == 1) e.key: e.value.single,
    });
    return {
      'accounts': accounts == null ? [] : exportSourceSyncConfigs(accounts!),
      'references': [
        for (final r in bound.references)
          if (scope.documents.contains(r.documentId)) r.toJson(),
      ],
      'moves': [
        for (final provider in ['baidu', 'quark'])
          for (final move in catalog.exportRemoteRelocations(
            provider: provider,
          ))
            if (scope.documents.contains(move.documentId.value))
              [provider, move.toJson()],
      ],
      'chapters': [
        for (final d in catalog.exportChapterDirectories())
          if (scope.documents.contains(d.documentId.value))
            d.toEditorialJson() ?? d.toJson(),
      ],
    };
  }

  Future<void> _syncCovers(
    CloudApi api,
    String token,
    int revision,
    Set<String> keep,
    bool firstUpload,
    VoidCallback guard,
  ) async {
    try {
      await _reconcileCovers(api, token, revision, keep, firstUpload, guard);
    } on CloudApiException catch (e) {
      if (e.code != 'unavailable') rethrow;
      // The snapshot was already acknowledged, even on transport failure.
      throw const CloudApiException('coverCapacity');
    } on FileSystemException {
      throw const CloudApiException('coverCapacity');
    }
  }

  Future<void> _reconcileCovers(
    CloudApi api,
    String token,
    int revision,
    Set<String> keep,
    bool firstUpload,
    VoidCallback guard,
  ) async {
    coverBytes = 0;
    // Even an empty inventory retires assets if an earlier cleanup was interrupted.
    if (keep.isEmpty && firstUpload) return;
    const warning = CloudApiException('coverCapacity');
    if (keep.length > 512) throw warning;
    final inventory = await api.reconcileCovers(token, revision, keep);
    coverBytes = inventory.used;
    final remote = inventory.stored;
    final missing = await covers.findMissing(keep);
    guard();
    var partial = false;
    var requests = 0;
    for (final digest in keep) {
      guard();
      if (remote.contains(digest)) {
        if (!missing.contains(digest)) continue;
        if (++requests > 40) throw warning;
        final bytes = await api.exchangeCover(token, revision, digest);
        guard();
        if (bytes == null || !covers.write(digest, bytes)) partial = true;
      } else {
        final bytes = await covers.readAsync(digest);
        if (bytes == null || bytes.length > 1048576) {
          partial = true;
          continue;
        }
        if (++requests > 40) throw warning;
        guard();
        await api.exchangeCover(token, revision, digest, upload: bytes);
        coverBytes += bytes.length;
      }
    }
    if (partial) throw warning;
  }
}
