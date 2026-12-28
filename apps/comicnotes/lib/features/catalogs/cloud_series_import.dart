part of 'online_catalog_service.dart';

final _fileSuffix = RegExp(r'\.(epub|cbz|zip|pdf)$', caseSensitive: false);
// l10n-ignore: Only an explicit single volume is a volume number. Keep ranges and chapter names intact.
final _singleVolume = RegExp(r'^第\s*(\d{1,7})\s*[卷册冊](?:\s|$)');

final _numberedSuffix = RegExp(
  // l10n-ignore: Folder and book titles can use different Chinese scripts.
  r'(?:^|\s)(第\s*\d+(?:\s*[-–—~～至]\s*\d+)?\s*[卷话話册冊集].*)$',
);

String cloudBookTitle(CatalogEntry book) =>
    book.title.replaceFirst(_fileSuffix, '').trim();

String cloudVolumeName(String series, CatalogEntry book) {
  final full = cloudBookTitle(book);
  if (!full.startsWith(series)) {
    return _numberedSuffix.firstMatch(full)?.group(1) ?? full;
  }
  final rest = full
      .substring(series.length)
      .replaceFirst(RegExp(r'^[\s·:：_-]+'), '');
  return rest.isEmpty ? full : rest;
}

String _collectionKey(CatalogConnection connection, String id) =>
    OnlineCatalogService._digest(jsonEncode([connection.uri.toString(), id]));

SeriesId cloudSeriesId(CatalogConnection connection, CatalogEntry series) =>
    SeriesId('opds-series-${_collectionKey(connection, series.id)}');

typedef _CloudCoverIndex = ({DateTime at, Map<String, Uri?> images});

extension CloudCollection on OnlineCatalogService {
  int _collectCloudSeries(
    CatalogConnection connection,
    CatalogEntry series,
    List<CatalogEntry> books,
    bool Function(SeriesId)? isSeriesVisible,
  ) {
    if (!OnlineCatalogService.isBuiltinCloudConnection(connection.id) ||
        !series.identityIsStable ||
        series.id.isEmpty ||
        books.isEmpty) {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('暂时无法加入该系列，请检查当前书库和卷册信息。'),
      );
    }
    // Identity follows the source's Atom IDs, even after a title edit. Never
    // identify a document version by an Atom ID. That requires an actual read.
    final sid = cloudSeriesId(connection, series);
    final authors = series.authors.isNotEmpty
        ? series.authors
        : books.first.authors;
    final volumes = <CatalogSeriesVolume>[];
    final feeds = <Uri, List<CatalogEntry>>{};
    for (final (index, book) in books.indexed) {
      final file = choices(
        book,
      ).where((choice) => choice.link != null).firstOrNull;
      if (file == null) {
        throw CatalogException(
          kind: CatalogErrorKind.unsupported,
          message: tr('部分卷册缺少可用的阅读入口，请刷新后再试。'),
        );
      }
      final name = cloudVolumeName(series.title, book);
      final number = _singleVolume.firstMatch(name)?.group(1);
      volumes.add((
        entry: book,
        format: file.format,
        publication: Publication(
          id: PublicationId(
            'opds-publication-${_collectionKey(connection, book.id)}',
          ),
          seriesId: sid,
          title: name,
          number: number == null ? null : int.parse(number),
          sortOrder: index,
        ),
      ));
      (feeds[book.sourceUri] ??= []).add(book);
    }
    final added = store.collectCloudSeries(
      connection,
      Series(
        id: sid,
        title: series.title,
        author: authors.isEmpty ? null : authors.join('、'),
        description: series.summary,
      ),
      volumes,
      isSeriesVisible: isSeriesVisible,
    );
    for (final feed in feeds.entries) {
      _indexCloudCovers(feed.key, feed.value);
    }
    return added;
  }

  // The normal cover cache owns the thumbnails. Only a bounded session-local
  // index of thumbnail URLs is kept here. No acquisition URLs go into SQLite.
  _CloudCoverIndex _indexCloudCovers(Uri feed, List<CatalogEntry> books) {
    final images = <String, Uri?>{};
    for (final book in books) {
      if (!book.identityIsStable) continue;
      images[book.id] = null;
      final uri = book.thumbnailUri ?? book.imageUri;
      if (uri != null &&
          uri.scheme == feed.scheme &&
          uri.hasAuthority &&
          uri.origin == feed.origin &&
          uri.userInfo.isEmpty &&
          !uri.hasFragment &&
          uri.path == '/v1/opds/cover') {
        images[book.id] = uri;
      }
    }
    _cloudCovers.remove(feed);
    if (_cloudCovers.length >= 8) _cloudCovers.remove(_cloudCovers.keys.first);
    return _cloudCovers[feed] = (at: _now(), images: images);
  }

  /// Called serially by the library thumbnail queue. Never falls through to
  /// preparation, a download, or opening the remote document itself.
  Future<Uint8List?> loadCloudCover(DocumentId id) async {
    if (_disposed || _cloudCatalog == null) return null;
    final resource = store.resourceForDocument(id);
    if (resource == null ||
        !OnlineCatalogService.isBuiltinCloudConnection(resource.connectionId)) {
      return null;
    }
    final connection = store.connectionById(resource.connectionId);
    final feed = store.syncFeedUri(resource.connectionId, resource.entryId);
    if (connection == null || feed == null) return null;
    final session = _activate(connection);
    final http = _client(connection);
    try {
      var index = _cloudCovers[feed];
      if (index == null ||
          !index.images.containsKey(resource.entryId) ||
          _now().difference(index.at) >= const Duration(minutes: 10)) {
        final page = await OpdsCatalogClient(
          http,
        ).browse(uri: feed, cancellation: session.cancellation);
        session.check();
        index = _indexCloudCovers(feed, page.entries);
      }
      final uri = index.images[resource.entryId];
      if (uri == null) return null;
      final response = await http.get(
        uri,
        maxBytes: 2 * 1024 * 1024,
        cancellation: session.cancellation,
      );
      session.check();
      inspectCatalogImage(
        response.body,
        mediaType: response.header('content-type'),
        maxPixels: 16000000,
      );
      return response.body;
    } finally {
      http.dispose();
    }
  }
}
