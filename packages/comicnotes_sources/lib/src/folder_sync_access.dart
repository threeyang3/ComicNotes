part of 'webdav_storage_source.dart';

/// Relative operations within one user-authorized sync directory.
///
/// A missing directory or file yields null from [list] or [read]. A mutation
/// yields false for an existing directory, a failed create-only or non-
/// overwriting operation, or a missing deletion. Other failures must throw.
abstract interface class SyncFolderAccess {
  Future<List<SyncFolderEntry>?> list(List<String> path);

  /// Reads at most [maxBytes], failing if the file exceeds that bound.
  Future<Uint8List?> read(List<String> path, {required int maxBytes});

  Future<bool> createDirectory(List<String> path);

  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  });

  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  });

  Future<bool> delete(List<String> path);
}

final class SyncFolderEntry {
  const SyncFolderEntry(this.name, {required this.directory, this.size});

  final String name;
  final bool directory;
  final int? size;
}

const _folderMissing = SourceException(
  kind: SourceErrorKind.notFound,
  message: 'The file or directory is missing from the selected sync folder',
  retryable: false,
);

const _folderRangeUnsupported = SourceException(
  kind: SourceErrorKind.rangeUnsupported,
  message: 'Selected sync folders do not provide random-access book files',
  retryable: false,
);

extension _FolderBackedWebDav on WebDavStorageSource {
  Future<List<SourceEntry>> _folderEntries(
    List<String> path,
    CancellationToken? cancellation,
  ) async {
    final entries = await _folderOperation(
      (folder) => folder.list(path),
      cancellation,
    );
    if (entries == null) throw _folderMissing;
    return [
      for (final entry in entries)
        if (_isPathSegment(entry.name))
          SourceEntry(
            locator: _locator([...path, entry.name], _folderKind(entry)),
            name: entry.name,
            kind: _folderKind(entry),
            size: _folderSize(entry),
          ),
    ];
  }

  Future<_Metadata> _folderMetadata(
    List<String> path,
    CancellationToken? cancellation,
  ) async {
    final parent = path.isEmpty ? path : path.sublist(0, path.length - 1);
    final entries = await _folderEntries(parent, cancellation);
    if (path.isEmpty) {
      return const _Metadata(SourceEntryKind.directory, null, null, null);
    }
    final entry = entries.where((entry) => entry.name == path.last).firstOrNull;
    if (entry == null) throw _folderMissing;
    return _Metadata(entry.kind, entry.size, null, null);
  }

  Future<_DavResponse> _folderRequest(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int>? body,
    required int expectedStatus,
    required Set<int> alternateStatuses,
    required int maxBytes,
    required CancellationToken? cancellation,
  }) async {
    if (uri.hasQuery) throw _protocol;
    final path = _path(uri);
    if (path.isEmpty) throw _protocol;
    Uint8List? bytes;
    final int status;
    switch (method) {
      case 'GET':
        bytes = await _folderOperation(
          (folder) => folder.read(path, maxBytes: maxBytes),
          cancellation,
        );
        if (bytes == null) throw _folderMissing;
        if (bytes.length > maxBytes) {
          throw WebDavSyncStorage.responseLimitExceeded;
        }
        status = HttpStatus.ok;
      case 'MKCOL':
        final created = await _folderOperation(
          (folder) => folder.createDirectory(path),
          cancellation,
        );
        status = created ? HttpStatus.created : HttpStatus.methodNotAllowed;
      case 'PUT':
        if (body == null) throw _protocol;
        final data = body is Uint8List ? body : Uint8List.fromList(body);
        final written = await _folderOperation(
          (folder) => folder.write(
            path,
            data,
            createOnly: headers[HttpHeaders.ifNoneMatchHeader] == '*',
          ),
          cancellation,
        );
        status = written ? HttpStatus.created : HttpStatus.preconditionFailed;
      case 'MOVE':
        final destination = Uri.tryParse(headers['Destination'] ?? '');
        if (destination == null ||
            destination.hasQuery ||
            !_insideRoot(destination)) {
          throw _protocol;
        }
        final target = _path(destination);
        if (target.isEmpty || _samePath(target, path)) throw _protocol;
        final moved = await _folderOperation(
          (folder) =>
              folder.move(path, target, overwrite: headers['Overwrite'] == 'T'),
          cancellation,
        );
        status = moved ? HttpStatus.created : HttpStatus.preconditionFailed;
      case 'DELETE':
        final deleted = await _folderOperation(
          (folder) => folder.delete(path),
          cancellation,
        );
        status = deleted ? HttpStatus.noContent : HttpStatus.notFound;
      default:
        throw _protocol;
    }
    if (status != expectedStatus && !alternateStatuses.contains(status)) {
      throw _statusError(status);
    }
    return _DavResponse(bytes ?? Uint8List(0), null, status, null);
  }

  Future<T> _folderOperation<T>(
    Future<T> Function(SyncFolderAccess folder) operation,
    CancellationToken? cancellation,
  ) async {
    final stop = CancellationController();
    final removeSession = session.cancellation.onCancel(stop.cancel);
    final removeCaller = cancellation?.onCancel(stop.cancel);
    try {
      stop.token.throwIfCancelled();
      return await stop.token.wait(operation(_folder!));
    } on SourceException {
      rethrow;
    } on Exception {
      stop.token.throwIfCancelled();
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: 'Could not access the selected sync folder',
        retryable: true,
      );
    } finally {
      removeSession();
      removeCaller?.call();
    }
  }
}

SourceEntryKind _folderKind(SyncFolderEntry entry) =>
    entry.directory ? SourceEntryKind.directory : SourceEntryKind.file;

int? _folderSize(SyncFolderEntry entry) {
  final size = entry.size;
  return !entry.directory && size != null && size >= 0 ? size : null;
}
