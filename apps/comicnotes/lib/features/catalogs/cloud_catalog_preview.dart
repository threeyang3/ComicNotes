part of 'online_catalog_controller.dart';

const _maxArtworkBytes = 2 * 1024 * 1024;

extension on _CoverTask {
  Future<Uint8List?> optionalThumbnail(CatalogEntry item) async {
    try {
      return await thumbnail(item);
    } on CatalogException catch (failure) {
      if (failure.kind != CatalogErrorKind.notFound &&
          failure.kind != CatalogErrorKind.invalidResponse &&
          failure.kind != CatalogErrorKind.unsupported) {
        rethrow;
      }
      cancel.token.throwIfCancelled();
      return null;
    }
  }

  Future<Uint8List?> thumbnail(CatalogEntry item) async {
    final uri = item.thumbnailUri ?? item.imageUri;
    if (uri == null) return null;
    final response = await session.http.get(
      uri,
      maxBytes: _maxArtworkBytes,
      cancellation: cancel.token,
    );
    cancel.token.throwIfCancelled();
    inspectCatalogImage(
      response.body,
      mediaType: response.header('content-type'),
      maxPixels: 16000000,
    );
    return response.body;
  }
}

extension _CloudArtwork on OnlineCatalogController {
  // A tap can race the index request behind an already visible thumbnail.
  // Retain that transfer even if the original card scrolls off screen.
  Future<CatalogFeed>? _openPreview(Uri folder) {
    final cached = _previews[folder];
    if (cached != null) return Future.value(cached);
    for (final task in _coverTasks.values) {
      final pending = task.preview;
      if (task.entry.navigationUri == folder &&
          pending != null &&
          !task.cancel.token.isCancelled) {
        task.waiters++;
        return pending.whenComplete(() {
          task.waiters--;
        });
      }
    }
    return null;
  }

  // Only visible series on the official shelf may inspect a first volume.
  // No recursive traversal, registration, download queue or reading activity.
  Future<Uint8List?> _cloudArtwork(_CoverTask task) async {
    final token = task.cancel.token;
    final entry = task.entry;
    final session = task.session;
    final origin = session.connection.uri.origin;
    final folder = entry.navigationUri;
    CatalogEntry? book = entry;
    if (folder != null && entry.acquisitions.isEmpty && entry.pse == null) {
      // Don't hold back a cached poster while waiting for a large series
      // index. Both operations occupy a single cancellable queue slot.
      final poster = await task.optionalThumbnail(entry);
      token.throwIfCancelled();
      if (poster != null && !task.result.isCompleted) {
        _cacheCover(task.key, poster);
        task.result.complete(poster);
      }
      book = null;
      if (folder.origin == origin && folder.path == '/v1/opds/browse') {
        try {
          final feed =
              _previews[folder] ??
              await (task.preview = session.client.browse(
                uri: folder,
                cancellation: token,
              ));
          token.throwIfCancelled();
          if (_disposed || session != _session) return null;
          if (!_previews.containsKey(folder)) {
            _cachePreview(folder, feed);
            _changed();
          }
          book = feed.entries
              .where((e) => e.acquisitions.isNotEmpty)
              .firstOrNull;
        } on CatalogException catch (failure) {
          token.throwIfCancelled();
          if (failure.kind == CatalogErrorKind.unauthorized ||
              failure.kind == CatalogErrorKind.forbidden ||
              failure.kind == CatalogErrorKind.rateLimited) {
            return null;
          }
        }
      }
      if (poster != null) return poster;
    }
    if (book == null) return null;
    final image = await task.optionalThumbnail(book);
    if (image != null) return image;
    final choice = service
        .choices(book)
        .where(
          (item) =>
              item.format == DocumentFormat.epub ||
              item.format == DocumentFormat.cbz,
        )
        .firstOrNull;
    final uri = choice?.link?.uri;
    if (uri == null || uri.origin != origin || uri.path != '/v1/opds/file') {
      return null;
    }

    // Compatibility with older feeds. Use the same authenticated, strict 206
    // transport as the reader but never persist ranges or an access URL.
    final source = await CatalogFileDataSource.open(
      session.http,
      uri,
      identity: book.id,
      ownsHttpClient: false,
      cancellation: token,
      ownerCancellation: token,
    );
    final limited = _ArtworkRanges(source);
    final bytes = choice!.format == DocumentFormat.epub
        ? await EpubComicDocument.readCoverFromSource(
            limited,
            maxBytes: _maxArtworkBytes,
          )
        : await CbzDocument.readCoverFromSource(
            limited,
            maxBytes: _maxArtworkBytes,
          );
    token.throwIfCancelled();
    if (bytes != null) inspectCatalogImage(bytes, maxPixels: 16000000);
    return bytes;
  }
}

final class _ArtworkRanges implements RandomAccessDataSource {
  _ArtworkRanges(this._source);
  final CatalogFileDataSource _source;
  int _remaining = 3 * 1024 * 1024;
  int _requests = 32;

  @override
  bool get supportsRandomAccess => true;
  @override
  String get identifier => _source.identifier;
  @override
  Future<int> length() => _source.length();

  @override
  Future<Uint8List> read(int offset, int maxLength) {
    if (--_requests < 0 || maxLength < 0 || maxLength > _remaining) {
      throw const FormatException('Artwork exceeds preview budget');
    }
    _remaining -= maxLength;
    return _source.read(offset, maxLength);
  }

  @override
  Future<void> close() => _source.close();
}
