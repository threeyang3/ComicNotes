import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';

import 'cancellation.dart';
import 'in_flight_source_requests.dart';
import 'onedrive_http.dart';
import 'random_access_data_source.dart';
import 'source_account.dart';
import 'source_exception.dart';
import 'storage_source.dart';

typedef OneDriveAccessToken =
    Future<String> Function({
      required bool forceRefresh,
      CancellationToken? cancellation,
    });

/// The directory root is relative to a configured source. Items use the
/// immutable drive and item IDs, so renaming a file preserves its locator.
abstract final class OneDriveLocator {
  static final root = SourceLocator('onedrive:root');

  static SourceLocator item(String driveId, String itemId) => SourceLocator(
    'onedrive:item:${Uri.encodeComponent(driveId)}:${Uri.encodeComponent(itemId)}',
  );

  static String _id(SourceLocator locator, String driveId) {
    final fields = locator.value.split(':');
    if (fields.length == 4 &&
        fields[0] == 'onedrive' &&
        fields[1] == 'item' &&
        fields[2] == Uri.encodeComponent(driveId)) {
      try {
        final value = Uri.decodeComponent(fields[3]);
        if (_validId(value) && Uri.encodeComponent(value) == fields[3]) {
          return value;
        }
      } on ArgumentError {
        // Reject invalid percent encoding with a source error below.
      } on FormatException {
        // Reject invalid UTF-8 with a source error below.
      }
    }
    throw oneDriveProtocol('Invalid OneDrive item locator');
  }

  static bool _validId(String id) =>
      id.isNotEmpty && id != '.' && id != '..' && !id.contains('/');
}

final class OneDriveStorageSource
    implements StorageSource, SiblingStorageSource {
  OneDriveStorageSource({
    required this.id,
    required this.driveId,
    required OneDriveAccessToken accessToken,
    this.displayName = 'OneDrive',
    int? loopbackPort,
  }) : _accessToken = accessToken,
       _http = OneDriveHttp(loopbackPort: loopbackPort) {
    if (!OneDriveLocator._validId(driveId)) {
      _http.dispose();
      throw oneDriveProtocol('Invalid OneDrive drive ID');
    }
  }

  @override
  final SourceId id;
  final String driveId;
  @override
  final String displayName;
  final OneDriveAccessToken _accessToken;
  final OneDriveHttp _http;
  final _directoryLifetime = CancellationController();
  late final _directoryRequests =
      InFlightSourceRequests<SourceLocator, List<SourceEntry>>(
        (locator, cancellation) => _loadDirectory(locator, cancellation),
      );
  static const _itemFields =
      'id,name,size,lastModifiedDateTime,eTag,cTag,file,folder,remoteItem';
  static const _downloadField = '@microsoft.graph.downloadUrl';
  static const _redirects = {301, 302, 303, 307, 308};

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(browse: true, stat: true, randomAccess: true);

  void dispose() {
    _directoryLifetime.cancel();
    _directoryRequests.clear();
    _http.dispose();
  }

  List<String> _itemPath(SourceLocator locator) => [
    'v1.0',
    'drives',
    driveId,
    if (locator == OneDriveLocator.root)
      'root'
    else ...[
      'items',
      OneDriveLocator._id(locator, driveId),
    ],
  ];

  Uri _graphUri(List<String> segments, {String? select}) =>
      _http.graphOrigin.replace(
        pathSegments: segments,
        queryParameters: select == null ? null : {r'$select': select},
      );

  Future<OneDriveResponse> _graph(
    Uri uri, {
    Set<int> readStatuses = const {200},
    CancellationToken? cancellation,
  }) async {
    if (!_http.sameOrigin(uri, _http.graphOrigin)) {
      throw oneDriveProtocol('Untrusted Microsoft Graph destination');
    }
    final first = await _http.graphGet(
      uri,
      await _token(forceRefresh: false, cancellation: cancellation),
      readStatuses: readStatuses,
      cancellation: cancellation,
    );
    if (first.status != 401) return first;
    return _http.graphGet(
      uri,
      await _token(forceRefresh: true, cancellation: cancellation),
      readStatuses: readStatuses,
      cancellation: cancellation,
    );
  }

  Future<String> _token({
    required bool forceRefresh,
    CancellationToken? cancellation,
  }) async {
    try {
      cancellation?.throwIfCancelled();
      return await _accessToken(
        forceRefresh: forceRefresh,
        cancellation: cancellation,
      );
    } on AccountException catch (error) {
      throw switch (error.problem) {
        AccountProblem.offline => const SourceException(
          kind: SourceErrorKind.offline,
          message: 'OneDrive network connection failed',
          retryable: true,
        ),
        AccountProblem.timeout => oneDriveStatus(408),
        AccountProblem.unavailable => oneDriveStatus(503),
        AccountProblem.cancelled => const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'Operation cancelled',
          retryable: false,
        ),
        AccountProblem.denied => oneDriveStatus(403),
        _ => oneDriveStatus(401),
      };
    }
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final operation = CancellationController();
    final stopOwner = _directoryLifetime.token.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    try {
      final entries = await _directoryRequests.run(locator, operation.token);
      // Callers can keep or modify their own list without affecting another
      // waiter. The shared pagination itself is discarded on completion.
      return List.of(entries, growable: false);
    } finally {
      stopOwner();
      stopCaller?.call();
    }
  }

  Future<List<SourceEntry>> _loadDirectory(
    SourceLocator locator,
    CancellationToken cancellation,
  ) async {
    Uri? page = _graphUri([
      ..._itemPath(locator),
      'children',
    ], select: _itemFields);
    final visited = <Uri>{};
    final entries = <SourceLocator, SourceEntry>{};
    while (page != null) {
      if (!visited.add(page)) {
        throw oneDriveProtocol('Repeated OneDrive pagination link');
      }
      final response = await _graph(page, cancellation: cancellation);
      if (response.status != 200) throw oneDriveStatus(response.status);
      final json = response.jsonObject();
      final values = json['value'];
      if (values is! List<Object?>) {
        throw oneDriveProtocol('Invalid OneDrive directory response');
      }
      for (final value in values) {
        if (value is! Map<String, Object?>) {
          throw oneDriveProtocol('Invalid OneDrive directory item');
        }
        // Shared shortcuts target a different drive. Locators are scoped to
        // the connected drive, so these items are omitted.
        if (value['remoteItem'] != null ||
            (value['file'] == null && value['folder'] == null)) {
          continue;
        }
        final item = _OneDriveItem.fromJson(value);
        final itemLocator = OneDriveLocator.item(driveId, item.id);
        entries[itemLocator] = SourceEntry(
          locator: itemLocator,
          name: item.name,
          kind: item.kind,
          size: item.size,
          modifiedAt: item.modifiedAt,
          revision: item.revision,
        );
      }
      final next = json['@odata.nextLink'];
      page = next is String ? Uri.tryParse(next) : null;
      if (next != null &&
          (page == null ||
              !_http.sameOrigin(page, _http.graphOrigin) ||
              !page.path.startsWith('/v1.0/'))) {
        throw oneDriveProtocol('Untrusted OneDrive pagination link');
      }
    }
    return entries.values.toList(growable: false);
  }

  Future<_OneDriveItem> _item(
    SourceLocator locator, {
    bool includeDownload = false,
    bool includeParent = false,
    CancellationToken? cancellation,
  }) async {
    final response = await _graph(
      _graphUri(
        _itemPath(locator),
        select: [
          _itemFields,
          if (includeDownload) _downloadField,
          if (includeParent) 'parentReference',
        ].join(','),
      ),
      cancellation: cancellation,
    );
    if (response.status != 200) throw oneDriveStatus(response.status);
    final item = _OneDriveItem.fromJson(response.jsonObject());
    if (locator != OneDriveLocator.root &&
        item.id != OneDriveLocator._id(locator, driveId)) {
      throw oneDriveProtocol('OneDrive returned a different item');
    }
    return item;
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    final item = await _item(
      file,
      includeParent: true,
      cancellation: cancellation,
    );
    final parent = item.parentReference;
    final parentId = parent?['id'];
    final parentDrive = parent?['driveId'];
    if (item.kind != SourceEntryKind.file ||
        parentId is! String ||
        !OneDriveLocator._validId(parentId) ||
        (parentDrive != null && parentDrive != driveId)) {
      return null;
    }
    final entries = await list(
      OneDriveLocator.item(driveId, parentId),
      cancellation: cancellation,
    );
    final name = '${item.name}$suffix';
    return entries
        .where(
          (entry) => entry.kind == SourceEntryKind.file && entry.name == name,
        )
        .map((entry) => entry.locator)
        .firstOrNull;
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final item = await _item(
      locator,
      includeParent: true,
      cancellation: cancellation,
    );
    return SourceStat(
      locator: locator,
      kind: item.kind,
      name: item.name,
      path: item.path,
      size: item.size,
      modifiedAt: item.modifiedAt,
      revision: item.revision,
    );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final item = await _item(
      locator,
      includeDownload: true,
      cancellation: cancellation,
    );
    if (item.kind != SourceEntryKind.file || item.size == null) {
      throw oneDriveProtocol('OneDrive item is not a readable file');
    }
    return _OneDriveFile(this, locator, item);
  }

  Future<Uri> _downloadLink(
    SourceLocator locator,
    _OneDriveItem item,
    CancellationToken cancellation,
  ) async {
    final annotated = item.downloadUrl;
    if (annotated != null) return _downloadUri(annotated);
    final response = await _graph(
      _graphUri([..._itemPath(locator), 'content']),
      readStatuses: const {},
      cancellation: cancellation,
    );
    if (!_redirects.contains(response.status)) {
      throw oneDriveStatus(response.status);
    }
    return _downloadUri(response.headers[HttpHeaders.locationHeader]);
  }

  Uri _downloadUri(String? value, {Uri? relativeTo}) {
    final raw = value == null ? null : Uri.tryParse(value);
    final uri = raw == null ? null : relativeTo?.resolveUri(raw) ?? raw;
    if (uri == null || uri.userInfo.isNotEmpty || uri.hasFragment) {
      throw oneDriveProtocol('Invalid OneDrive download address');
    }
    if (_http.graphOrigin.scheme == 'http' &&
        _http.sameOrigin(uri, _http.graphOrigin)) {
      return uri;
    }
    const domains = {
      'files.1drv.com',
      'onedrive.com',
      'onedrive.live.com',
      'storage.live.com',
      'livefilestore.com',
      'sharepoint.com',
    };
    if (uri.scheme == 'https' &&
        uri.port == 443 &&
        domains.any(
          (host) => uri.host == host || uri.host.endsWith('.$host'),
        )) {
      return uri;
    }
    throw oneDriveProtocol('Untrusted OneDrive download address');
  }

  Future<OneDriveResponse> _range(
    Uri url, {
    required int offset,
    required int count,
    required CancellationToken cancellation,
    void Function(Uri)? onResolvedUri,
  }) async {
    var current = url;
    for (var redirect = 0; redirect <= 4; redirect++) {
      // Preauthorized addresses require only a Range header. The Graph token
      // stays on the Graph origin, even if the download server redirects.
      final response = await _http.request(
        current,
        headers: {
          HttpHeaders.rangeHeader: 'bytes=$offset-${offset + count - 1}',
        },
        readStatuses: const {206},
        maxBytes: count,
        cancellation: cancellation,
      );
      if (!_redirects.contains(response.status)) {
        if (current != url && response.status == HttpStatus.partialContent) {
          onResolvedUri?.call(current);
        }
        return response;
      }
      current = _downloadUri(
        response.headers[HttpHeaders.locationHeader],
        relativeTo: current,
      );
    }
    throw oneDriveProtocol('Too many OneDrive download redirects');
  }
}

final class _OneDriveItem {
  const _OneDriveItem({
    required this.id,
    required this.name,
    required this.kind,
    required this.size,
    required this.modifiedAt,
    required this.revision,
    required this.downloadUrl,
    required this.parentReference,
  });

  factory _OneDriveItem.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final size = json['size'];
    final modified = json['lastModifiedDateTime'];
    final tag = json['cTag'] ?? json['eTag'];
    final download = json[OneDriveStorageSource._downloadField];
    final parent = json['parentReference'];
    if (id is! String ||
        !OneDriveLocator._validId(id) ||
        name is! String ||
        name.isEmpty ||
        (size != null && (size is! int || size < 0)) ||
        json['remoteItem'] != null ||
        (json['folder'] == null && json['file'] == null)) {
      throw oneDriveProtocol('Invalid OneDrive item metadata');
    }
    return _OneDriveItem(
      id: id,
      name: name,
      kind: json['folder'] == null
          ? SourceEntryKind.file
          : SourceEntryKind.directory,
      size: size as int?,
      modifiedAt: modified is String ? DateTime.tryParse(modified) : null,
      revision: tag is String ? tag : null,
      downloadUrl: download is String ? download : null,
      parentReference: parent is Map<String, Object?> ? parent : null,
    );
  }

  final String id, name;
  final SourceEntryKind kind;
  final int? size;
  final DateTime? modifiedAt;
  final String? revision, downloadUrl;
  final Map<String, Object?>? parentReference;

  String? get path {
    final parent = parentReference?['path'];
    if (parent is! String) return null;
    final match = RegExp(
      r'^/(?:drive|drives/[^/]+)/root:(/.*)?$',
    ).firstMatch(parent);
    if (match == null) return null;
    try {
      final directory = Uri.decodeComponent(match[1] ?? '');
      final prefix = directory.endsWith('/')
          ? directory.substring(0, directory.length - 1)
          : directory;
      return '$prefix/$name';
    } on FormatException {
      return null;
    }
  }
}

final class _OneDriveFile
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  _OneDriveFile(this.source, this.locator, this._item);

  final OneDriveStorageSource source;
  final SourceLocator locator;
  _OneDriveItem _item;
  final _lifetime = CancellationController();
  Future<_OneDriveItem>? _refreshing;
  Future<Uri>? _download;
  Uri? _resolvedDownload;
  static final _contentRange = RegExp(r'^bytes ([0-9]+)-([0-9]+)/([0-9]+)$');

  @override
  String get identifier => 'onedrive:${source.id.value}:${locator.value}';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _lifetime.token.throwIfCancelled();
    return _item.size!;
  }

  @override
  Future<String?> contentRevision() async {
    _lifetime.token.throwIfCancelled();
    return _item.revision;
  }

  @override
  Future<String?> initialContentRevision() async {
    _lifetime.token.throwIfCancelled();
    final revision = _item.revision;
    return revision == null ||
            revision.trim().isEmpty ||
            revision.startsWith('W/')
        ? null
        : revision;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    _lifetime.token.throwIfCancelled();
    cancellation?.throwIfCancelled();
    final size = _item.size!;
    if (offset < 0 || maxLength < 0 || offset > size) {
      throw RangeError('Invalid OneDrive read range');
    }
    if (maxLength == 0 || offset == size) return Uint8List(0);
    final count = min(min(size - offset, maxLength), 8 * 1024 * 1024);
    final read = CancellationController();
    final unregisterClose = _lifetime.token.onCancel(read.cancel);
    final unregisterCancel = cancellation?.onCancel(read.cancel);
    try {
      var renewed = false;
      for (var attempt = 0; attempt < 3; attempt++) {
        final item = _item;
        final cachedRedirect = _resolvedDownload;
        final Uri url;
        if (cachedRedirect != null) {
          url = cachedRedirect;
        } else {
          final pending = _download ??= _resolveLink(item);
          url = await read.token.wait(pending);
        }
        final response = await source._range(
          url,
          offset: offset,
          count: count,
          cancellation: read.token,
          onResolvedUri: (resolved) {
            if (identical(item, _item)) _resolvedDownload = resolved;
          },
        );
        if (cachedRedirect != null &&
            const {401, 403, 404}.contains(response.status)) {
          if (identical(item, _item)) _resolvedDownload = null;
          continue;
        }
        if (!renewed && const {401, 403, 404}.contains(response.status)) {
          renewed = true;
          if (identical(item, _item)) {
            _resolvedDownload = null;
            await read.token.wait(_renew());
          }
          continue;
        }
        return _rangeBody(response, offset, count, size);
      }
      throw oneDriveProtocol('OneDrive download retries exhausted');
    } finally {
      unregisterClose();
      unregisterCancel?.call();
    }
  }

  Future<_OneDriveItem> _renew() {
    return _refreshing ??= _refreshLink().whenComplete(
      () => _refreshing = null,
    );
  }

  Future<Uri> _resolveLink(_OneDriveItem item) async {
    try {
      return await source._downloadLink(locator, item, _lifetime.token);
    } catch (_) {
      _download = null;
      rethrow;
    }
  }

  Future<_OneDriveItem> _refreshLink() async {
    final item = await source._item(
      locator,
      includeDownload: true,
      cancellation: _lifetime.token,
    );
    if (item.size != _item.size || item.revision != _item.revision) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'OneDrive file changed during reading',
        retryable: false,
      );
    }
    _download = null;
    _resolvedDownload = null;
    return _item = item;
  }

  static Uint8List _rangeBody(
    OneDriveResponse response,
    int offset,
    int count,
    int size,
  ) {
    if (response.status == 200) {
      throw const SourceException(
        kind: SourceErrorKind.rangeUnsupported,
        message: 'OneDrive download server ignored the Range request',
        retryable: false,
      );
    }
    if (response.status != 206) throw oneDriveStatus(response.status);
    final range = _contentRange.firstMatch(
      response.headers[HttpHeaders.contentRangeHeader] ?? '',
    );
    final encoding = response.headers[HttpHeaders.contentEncodingHeader];
    if (range == null ||
        int.tryParse(range[1]!) != offset ||
        int.tryParse(range[2]!) != offset + count - 1 ||
        int.tryParse(range[3]!) != size ||
        (encoding != null && encoding != 'identity')) {
      throw oneDriveProtocol('Invalid OneDrive Content-Range response');
    }
    if (response.bytes.length != count) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Incomplete OneDrive Range response',
        retryable: false,
      );
    }
    return response.bytes;
  }

  @override
  Future<void> close() async => _lifetime.cancel();
}
