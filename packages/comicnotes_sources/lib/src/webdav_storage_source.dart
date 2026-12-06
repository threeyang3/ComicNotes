import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'cancellation.dart';
import 'persistent_range_cache.dart';
import 'random_access_data_source.dart';
import 'source_account.dart';
import 'source_exception.dart';
import 'storage_source.dart';

part 'folder_sync_access.dart';
part 'webdav_sync_storage.dart';
part 'webdav_personal_data_objects.dart';
part 'webdav_sync_delta.dart';

/// WebDAV over HTTPS. General manga access is read-only. Locators are relative
/// to this account's root.
final class WebDavStorageSource
    implements StorageSource, SessionBoundSource, SiblingStorageSource {
  WebDavStorageSource({
    required this.id,
    required this.displayName,
    required Uri endpoint,
    required String username,
    required String password,
    SourceSession? session,
    bool allowInsecureLoopback = false,
  }) : endpoint = _canonicalEndpoint(endpoint, allowInsecureLoopback),
       _authorization = _basicAuthorization(username, password),
       _folder = null,
       _client = (HttpClient()..autoUncompress = false),
       session = session ?? SourceSession() {
    _rootPath = _path(this.endpoint);
    this.session.cancellation.onCancel(() => _client!.close(force: true));
  }

  /// Uses the sync storage format in a user-authorized Files directory.
  /// This source does not connect to a server or require credentials.
  WebDavStorageSource.forFolderSync({
    required this.id,
    required SyncFolderAccess folder,
    this.displayName = 'iCloud Drive',
    SourceSession? session,
  }) : endpoint = Uri(scheme: 'sync-folder', host: 'selected', path: '/'),
       _authorization = null,
       _folder = folder,
       _client = null,
       session = session ?? SourceSession() {
    _rootPath = const [];
  }

  static final root = SourceLocator('webdav:/');
  static final nutstoreEndpoint = Uri.parse('https://dav.jianguoyun.com/dav/');
  static const directoryLimit = SourceException(
    kind: SourceErrorKind.protocol,
    message: 'Nutstore directory listing reached the server limit',
    retryable: false,
  );
  static const folderAlreadyExists = SourceException(
    kind: SourceErrorKind.protocol,
    message: 'A WebDAV resource with this name already exists',
    retryable: false,
  );

  static Uri parseEndpoint(String value) {
    final input = value.trim();
    final parsed = Uri.tryParse(input);
    // Uri normalizes an empty user info marker away.
    if (parsed == null || _authorityWithUserInfo.hasMatch(input)) {
      throw const FormatException('Invalid WebDAV address');
    }
    return _canonicalEndpoint(parsed, false);
  }

  static Uri _canonicalEndpoint(Uri endpoint, bool allowInsecureLoopback) {
    final loopback =
        endpoint.host == 'localhost' ||
        InternetAddress.tryParse(endpoint.host)?.isLoopback == true;
    if ((!endpoint.isScheme('https') &&
            !(allowInsecureLoopback &&
                endpoint.isScheme('http') &&
                loopback)) ||
        !endpoint.hasAuthority ||
        endpoint.host.isEmpty ||
        endpoint.authority.contains('@') ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw const FormatException('Invalid WebDAV address');
    }
    final segments = _path(endpoint);
    return segments.isEmpty
        ? endpoint.replace(path: '/')
        : endpoint.replace(pathSegments: [...segments, '']);
  }

  static String _basicAuthorization(String username, String password) {
    if (username.trim().isEmpty ||
        username.contains(':') ||
        _control.hasMatch(username) ||
        password.isEmpty ||
        _control.hasMatch(password)) {
      throw const FormatException('Invalid WebDAV credentials');
    }
    return 'Basic ${base64.encode(utf8.encode('$username:$password'))}';
  }

  @override
  final SourceId id;
  @override
  final String displayName;
  @override
  final SourceSession session;
  final Uri endpoint;
  final String? _authorization;
  final SyncFolderAccess? _folder;
  final HttpClient? _client;
  late final List<String> _rootPath;

  @override
  SourceCapabilities get capabilities => _folder == null
      ? const SourceCapabilities(browse: true, stat: true, randomAccess: true)
      : const SourceCapabilities(browse: true, stat: true, randomAccess: false);

  void dispose() => session.revoke();

  /// Restrict synchronization writes to a dedicated child of [parent].
  WebDavSyncStorage syncStorage(
    SourceLocator parent, {
    bool incremental = false,
    PersistentRangeCache? basesCache,
  }) {
    session.check();
    if (!parent.value.endsWith('/')) throw _notDirectory;
    return WebDavSyncStorage._(
      this,
      _relativeLocator(parent),
      incremental: incremental,
      basesCache: basesCache,
    );
  }

  /// Creates one child collection for the sync directory picker.
  Future<SourceEntry> createFolder(
    SourceLocator parent,
    String name, {
    CancellationToken? cancellation,
  }) async {
    final folderName = name.trim();
    if (!_isPathSegment(folderName) || _control.hasMatch(name)) {
      throw ArgumentError('Invalid WebDAV folder name');
    }
    if (!parent.value.endsWith('/')) throw _notDirectory;
    final locator = _locator([
      ..._relativeLocator(parent),
      folderName,
    ], SourceEntryKind.directory);
    final response = await _request(
      'MKCOL',
      _resourceUri(locator),
      headers: const {},
      expectedStatus: HttpStatus.created,
      alternateStatuses: const {HttpStatus.methodNotAllowed},
      maxBytes: 0,
      cancellation: cancellation,
      allowRedirects: false,
      readBody: false,
    );
    if (response.status == HttpStatus.methodNotAllowed) {
      throw folderAlreadyExists;
    }
    return SourceEntry(
      locator: locator,
      name: folderName,
      kind: SourceEntryKind.directory,
    );
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _list(locator, cancellation);

  Future<List<SourceEntry>> _list(
    SourceLocator locator,
    CancellationToken? cancellation, {
    bool allowRedirects = true,
  }) async {
    final listing = await _listWithCompleteness(
      locator,
      cancellation,
      allowRedirects: allowRedirects,
    );
    if (!listing.complete) throw directoryLimit;
    return listing.entries;
  }

  Future<({List<SourceEntry> entries, bool complete})> _listWithCompleteness(
    SourceLocator locator,
    CancellationToken? cancellation, {
    required bool allowRedirects,
  }) async {
    if (!locator.value.endsWith('/')) throw _notDirectory;
    final directoryPath = _relativeLocator(locator);
    if (_folder != null) {
      return (
        entries: await _folderEntries(directoryPath, cancellation),
        complete: true,
      );
    }
    final directory = _resourceUri(locator);
    final children = <SourceLocator, SourceEntry>{};
    final pages = <Uri>{};
    Uri? page = directory;
    while (page != null) {
      if (pages.length >= 50 || !pages.add(page)) throw _protocol;
      final response = await _properties(
        page,
        1,
        cancellation,
        allowRedirects: allowRedirects,
      );
      var hasSelf = false;
      for (final row in _rows(response.body)) {
        final relative = _relativeHref(row, directory);
        if (relative == null) continue;
        if (_samePath(relative, directoryPath)) {
          hasSelf = true;
          if (_metadata(row).kind != SourceEntryKind.directory) {
            throw _notDirectory;
          }
        } else if (relative.length == directoryPath.length + 1 &&
            _startsWith(relative, directoryPath)) {
          final status = _status(row);
          if (status == 403 || status == 404) continue;
          final metadata = _metadata(row);
          final child = _locator(relative, metadata.kind);
          children[child] = SourceEntry(
            locator: child,
            name: relative.last,
            kind: metadata.kind,
            size: metadata.size,
            modifiedAt: metadata.modifiedAt,
            revision: metadata.revision,
            path: '/${relative.join('/')}',
          );
        }
      }
      if (!hasSelf && children.isEmpty) throw _protocol;
      page = _nextPage(response.link, page, [..._rootPath, ...directoryPath]);
    }
    // A Nutstore response at the documented 750-row cap can omit children.
    return (
      entries: children.values.toList(growable: false),
      complete:
          endpoint.host != nutstoreEndpoint.host ||
          pages.length != 1 ||
          children.length < 749,
    );
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final metadata = await _stat(locator, cancellation);
    final relative = _relativeLocator(locator);
    return SourceStat(
      locator: locator,
      kind: metadata.kind,
      size: metadata.size,
      modifiedAt: metadata.modifiedAt,
      revision: metadata.revision,
      name: relative.lastOrNull,
      path: '/${relative.join('/')}',
    );
  }

  Future<_Metadata> _stat(
    SourceLocator locator,
    CancellationToken? cancellation, {
    bool allowRedirects = true,
  }) async {
    final target = _relativeLocator(locator);
    if (_folder != null) return _folderMetadata(target, cancellation);
    final resource = _resourceUri(locator);
    final response = await _properties(
      resource,
      0,
      cancellation,
      allowRedirects: allowRedirects,
    );
    for (final row in _rows(response.body)) {
      final relative = _relativeHref(row, resource);
      if (relative != null && _samePath(relative, target)) {
        return _metadata(row);
      }
    }
    throw _protocol;
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    cancellation?.throwIfCancelled();
    if (file.value.endsWith('/')) return null;
    final path = _relativeLocator(file);
    final name = '${path.removeLast()}$suffix';
    if (!_isPathSegment(name)) return null;
    return _locator([...path, name], SourceEntryKind.file);
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    if (_folder != null) throw _folderRangeUnsupported;
    final metadata = await _stat(locator, cancellation);
    if (metadata.kind != SourceEntryKind.file || metadata.size == null) {
      throw _protocol;
    }
    return _WebDavData(this, locator, metadata);
  }

  Future<_DavResponse> _properties(
    Uri uri,
    int depth,
    CancellationToken? cancellation, {
    bool allowRedirects = true,
  }) => _request(
    'PROPFIND',
    uri,
    headers: {
      'Depth': '$depth',
      'Content-Type': 'application/xml; charset=utf-8',
    },
    body: _propertyRequest,
    expectedStatus: 207,
    maxBytes: 8 * 1024 * 1024,
    cancellation: cancellation,
    allowRedirects: allowRedirects,
  );

  Future<Uint8List> _readRange(
    SourceLocator locator,
    _Metadata metadata,
    int offset,
    int count,
    CancellationToken? cancellation,
  ) async {
    final size = metadata.size!;
    final end = offset + count - 1;
    final etag = metadata.strongEtag;
    final response = await _request(
      'GET',
      _resourceUri(locator),
      headers: {
        HttpHeaders.rangeHeader: 'bytes=$offset-$end',
        if (etag != null)
          HttpHeaders.ifMatchHeader: etag
        else if (metadata.modifiedAt != null)
          HttpHeaders.ifUnmodifiedSinceHeader: HttpDate.format(
            metadata.modifiedAt!,
          ),
      },
      expectedStatus: HttpStatus.partialContent,
      maxBytes: count,
      cancellation: cancellation,
      checkRange: (response, authenticated) {
        final range = response.headers.value(HttpHeaders.contentRangeHeader);
        final parsed = range == null ? null : _contentRange.firstMatch(range);
        if (parsed == null ||
            int.tryParse(parsed[1]!) != offset ||
            int.tryParse(parsed[2]!) != end ||
            int.tryParse(parsed[3]!) != size) {
          throw _protocol;
        }
        final received = response.headers.value(HttpHeaders.etagHeader);
        if (authenticated &&
            etag != null &&
            received != null &&
            received != etag) {
          throw _changed;
        }
      },
    );
    if (response.body.length != count) throw _changed;
    return response.body;
  }

  Future<_DavResponse> _request(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    List<int>? body,
    required int expectedStatus,
    required int maxBytes,
    required CancellationToken? cancellation,
    void Function(HttpClientResponse, bool)? checkRange,
    Set<int> alternateStatuses = const {},
    bool allowRedirects = true,
    bool readBody = true,
  }) async {
    session.check();
    cancellation?.throwIfCancelled();
    if (!_insideRoot(uri)) throw _protocol;
    final client = _client;
    if (client == null) {
      return _folderRequest(
        method,
        uri,
        headers: headers,
        body: body,
        expectedStatus: expectedStatus,
        alternateStatuses: alternateStatuses,
        maxBytes: maxBytes,
        cancellation: cancellation,
      );
    }
    final authorization = _authorization!;
    final stop = CancellationController();
    final unregisterSession = session.cancellation.onCancel(stop.cancel);
    final unregisterCaller = cancellation?.onCancel(stop.cancel);
    var timedOut = false;
    final deadline = Timer(const Duration(seconds: 60), () {
      timedOut = true;
      stop.cancel();
    });
    HttpClientRequest? request;
    HttpClientResponse? unconsumed;
    StreamIterator<List<int>>? stream;
    var completed = false;
    var sendCredentials = true;
    try {
      for (var redirects = 0; ; redirects++) {
        stop.token.throwIfCancelled();
        final authenticated = sendCredentials && _insideRoot(uri);
        final current = uri;
        final opened = await stop.token.wait(
          client.openUrl(method, current).then((pending) {
            if (stop.token.isCancelled) pending.abort();
            return pending;
          }),
        );
        request = opened;
        opened.followRedirects = false;
        if (authenticated) {
          opened.headers.set(HttpHeaders.authorizationHeader, authorization);
          headers.forEach(opened.headers.set);
        } else {
          // The redirect target can use a signed URL and receives only Range.
          opened.headers.set(
            HttpHeaders.rangeHeader,
            headers[HttpHeaders.rangeHeader]!,
          );
        }
        opened.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (body != null) {
          opened.contentLength = body.length;
          opened.add(body);
        }
        final response = await stop.token.wait(
          opened.close().then((result) {
            if (stop.token.isCancelled) _discard(result);
            return result;
          }),
        );
        unconsumed = response;
        stop.token.throwIfCancelled();
        if (_redirectStatuses.contains(response.statusCode)) {
          if (!allowRedirects) throw _protocol;
          unconsumed = null;
          if (response.contentLength >= 0 && response.contentLength <= 8192) {
            final drainIterator = stream = StreamIterator<List<int>>(response);
            try {
              while (await stop.token.wait(drainIterator.moveNext())) {}
              stream = null;
            } catch (_) {
              stream = null;
              unawaited(drainIterator.cancel().catchError((Object _) {}));
              opened.abort();
              if (timedOut || stop.token.isCancelled) rethrow;
            }
          } else {
            _discard(response);
          }
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || redirects == 4) throw _protocol;
          uri = uri.resolve(location);
          if (!_insideRoot(uri)) {
            if (method != 'GET' || !_safeDownloadRedirect(uri)) throw _protocol;
            sendCredentials = false;
          }
          continue;
        }
        if (response.statusCode != expectedStatus &&
            !alternateStatuses.contains(response.statusCode)) {
          if (checkRange != null && response.statusCode == HttpStatus.ok) {
            throw const SourceException(
              kind: SourceErrorKind.rangeUnsupported,
              message: 'WebDAV server ignored the byte range',
              retryable: false,
            );
          }
          throw _statusError(response.statusCode);
        }
        if (!readBody) {
          if (response.contentLength >= 0 && response.contentLength <= 8192) {
            unconsumed = null;
            final drainIterator = stream = StreamIterator<List<int>>(response);
            try {
              while (await stop.token.wait(drainIterator.moveNext())) {}
              stream = null;
              completed = true;
            } catch (_) {
              stream = null;
              unawaited(drainIterator.cancel().catchError((Object _) {}));
              opened.abort();
              if (timedOut || stop.token.isCancelled) rethrow;
            }
          }
          return _DavResponse(
            Uint8List(0),
            response.headers['link'],
            response.statusCode,
            response.headers[HttpHeaders.etagHeader]?.singleOrNull,
          );
        }
        final encoding = response.headers.value(
          HttpHeaders.contentEncodingHeader,
        );
        if (response.contentLength > maxBytes) {
          throw WebDavSyncStorage.responseLimitExceeded;
        }
        if (encoding != null && encoding.toLowerCase() != 'identity') {
          throw _protocol;
        }
        checkRange?.call(response, authenticated);
        final iterator = stream = StreamIterator<List<int>>(response);
        unconsumed = null;
        final bytes = BytesBuilder(copy: false);
        while (await stop.token.wait(iterator.moveNext())) {
          final chunk = iterator.current;
          if (chunk.length > maxBytes - bytes.length) {
            throw WebDavSyncStorage.responseLimitExceeded;
          }
          bytes.add(chunk);
        }
        completed = true;
        return _DavResponse(
          bytes.takeBytes(),
          response.headers['link'],
          response.statusCode,
          response.headers[HttpHeaders.etagHeader]?.singleOrNull,
        );
      }
    } on SourceException {
      if (timedOut) throw _timeout;
      rethrow;
    } on SocketException {
      if (timedOut) throw _timeout;
      stop.token.throwIfCancelled();
      throw const SourceException(
        kind: SourceErrorKind.offline,
        message: 'Cannot connect to the WebDAV server',
        retryable: true,
      );
    } on TlsException {
      if (timedOut) throw _timeout;
      stop.token.throwIfCancelled();
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: 'Could not verify the WebDAV server certificate',
        retryable: false,
      );
    } on HttpException {
      if (timedOut) throw _timeout;
      stop.token.throwIfCancelled();
      throw _protocol;
    } on FormatException {
      throw _protocol;
    } finally {
      deadline.cancel();
      unregisterSession();
      unregisterCaller?.call();
      if (!completed) {
        request?.abort();
        if (unconsumed != null) _discard(unconsumed);
        final active = stream;
        if (active != null) {
          unawaited(active.cancel().catchError((Object _) {}));
        }
      }
    }
  }

  Uri _resourceUri(SourceLocator locator) {
    final relative = _relativeLocator(locator);
    if (relative.isEmpty) return endpoint;
    return endpoint.replace(
      pathSegments: [
        ..._rootPath,
        ...relative,
        if (locator.value.endsWith('/')) '',
      ],
    );
  }

  bool _sameOrigin(Uri uri) =>
      uri.scheme == endpoint.scheme &&
      uri.host == endpoint.host &&
      uri.port == endpoint.port;

  bool _insideRoot(Uri uri) =>
      _sameOrigin(uri) &&
      !uri.authority.contains('@') &&
      !uri.hasFragment &&
      _startsWith(_path(uri), _rootPath);

  bool _safeDownloadRedirect(Uri uri) =>
      !_sameOrigin(uri) &&
      uri.isScheme('https') &&
      uri.host.isNotEmpty &&
      !uri.authority.contains('@') &&
      !uri.hasFragment;

  List<String>? _relativeHref(XmlElement row, Uri directory) {
    final href = row.getElement('href', namespace: _dav)?.innerText.trim();
    if (href == null || href.isEmpty) return null;
    try {
      final uri = directory.resolve(href);
      return _insideRoot(uri) && !uri.hasQuery
          ? _path(uri).sublist(_rootPath.length)
          : null;
    } on FormatException {
      return null;
    }
  }

  Uri? _nextPage(List<String>? links, Uri page, List<String> directory) {
    if (links == null) return null;
    try {
      for (final link in links) {
        for (final match in _link.allMatches(link)) {
          final rel = _relation.firstMatch(match[2]!);
          final types = (rel?[1] ?? rel?[2])?.toLowerCase().split(' ');
          if (types?.contains('next') != true) continue;
          final next = page.resolve(match[1]!);
          if (!_insideRoot(next) || !_samePath(_path(next), directory)) {
            throw _protocol;
          }
          return next;
        }
      }
      return null;
    } on FormatException {
      throw _protocol;
    }
  }
}

final class _WebDavData
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  _WebDavData(this.source, this.locator, this.metadata);
  final WebDavStorageSource source;
  final SourceLocator locator;
  final _Metadata metadata;
  final _close = CancellationController();

  @override
  String get identifier => '${source.id.value}:${locator.value}';

  @override
  bool get supportsRandomAccess => true;

  void _checkOpen() {
    if (_close.token.isCancelled) throw StateError('Data source is closed');
    source.session.check();
  }

  @override
  Future<int> length() async {
    _checkOpen();
    return metadata.size!;
  }

  @override
  Future<String?> contentRevision() async {
    _checkOpen();
    return metadata.revision;
  }

  @override
  Future<String?> initialContentRevision() async {
    _checkOpen();
    return metadata.strongEtag;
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
    _checkOpen();
    cancellation?.throwIfCancelled();
    final size = metadata.size!;
    RangeError.checkValueInInterval(offset, 0, size, 'offset');
    RangeError.checkNotNegative(maxLength, 'maxLength');
    final count = math.min(maxLength, size - offset);
    if (count == 0) return Uint8List(0);

    final operation = CancellationController();
    final removeClose = _close.token.onCancel(operation.cancel);
    final removeCaller = cancellation?.onCancel(operation.cancel);
    try {
      return await source._readRange(
        locator,
        metadata,
        offset,
        count,
        operation.token,
      );
    } finally {
      removeClose();
      removeCaller?.call();
    }
  }

  @override
  Future<void> close() async => _close.cancel();
}

final class _DavResponse {
  const _DavResponse(this.body, this.link, this.status, this.etag);
  final Uint8List body;
  final List<String>? link;
  final int status;
  final String? etag;
}

final class _Metadata {
  const _Metadata(this.kind, this.size, this.modifiedAt, this.etag);
  final SourceEntryKind kind;
  final int? size;
  final DateTime? modifiedAt;
  final String? etag;

  String? get strongEtag =>
      etag != null && _strongEtag.hasMatch(etag!) ? etag : null;
  String? get revision => etag ?? modifiedAt?.toUtc().toIso8601String();
}

const _dav = 'DAV:';
final _propertyRequest = utf8.encode('''
<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:resourcetype/>
    <d:getcontentlength/>
    <d:getlastmodified/>
    <d:getetag/>
  </d:prop>
</d:propfind>
''');

Iterable<XmlElement> _rows(Uint8List bytes) {
  try {
    final document = XmlDocument.parse(utf8.decode(bytes));
    final root = document.rootElement;
    if (root.localName != 'multistatus' || root.namespaceUri != _dav) {
      throw _protocol;
    }
    return root.findElements('response', namespace: _dav);
  } on XmlException {
    throw _protocol;
  } on FormatException {
    throw _protocol;
  } on StateError {
    throw _protocol;
  }
}

int? _status(XmlElement node) {
  final status = node.getElement('status', namespace: _dav)?.innerText.trim();
  final code = status == null ? null : _statusLine.firstMatch(status)?[1];
  return code == null ? null : int.parse(code);
}

_Metadata _metadata(XmlElement row) {
  final status = _status(row);
  if (status != null && (status < 200 || status >= 300)) {
    throw _statusError(status);
  }
  final properties = <String, XmlElement>{};
  for (final propstat in row.findElements('propstat', namespace: _dav)) {
    final code = _status(propstat);
    if (code == null || code < 200 || code >= 300) continue;
    final prop = propstat.getElement('prop', namespace: _dav);
    if (prop == null) continue;
    for (final element in prop.childElements) {
      if (element.namespaceUri == _dav) properties[element.localName] = element;
    }
  }
  final resourceType = properties['resourcetype'];
  if (resourceType == null) throw _protocol;
  final directory =
      resourceType.getElement('collection', namespace: _dav) != null;
  final size = int.tryParse(
    properties['getcontentlength']?.innerText.trim() ?? '',
  );
  final modified = properties['getlastmodified']?.innerText.trim();
  final etag = properties['getetag']?.innerText.trim();
  DateTime? modifiedAt;
  if (modified != null) {
    try {
      modifiedAt = HttpDate.parse(modified);
    } on HttpException {
      // Some servers supply an ISO timestamp.
      modifiedAt = DateTime.tryParse(modified);
    }
  }
  return _Metadata(
    directory ? SourceEntryKind.directory : SourceEntryKind.file,
    !directory && size != null && size >= 0 ? size : null,
    modifiedAt,
    etag != null && etag.isNotEmpty && !_control.hasMatch(etag) ? etag : null,
  );
}

SourceLocator _locator(List<String> segments, SourceEntryKind kind) {
  if (segments.isEmpty) return WebDavStorageSource.root;
  final suffix = kind == SourceEntryKind.directory ? '/' : '';
  return SourceLocator(
    'webdav:/${segments.map(Uri.encodeComponent).join('/')}$suffix',
  );
}

List<String> _relativeLocator(SourceLocator locator) {
  final uri = Uri.tryParse(locator.value);
  if (uri == null ||
      !uri.isScheme('webdav') ||
      uri.hasAuthority ||
      uri.hasFragment ||
      uri.hasQuery ||
      !uri.path.startsWith('/')) {
    throw _protocol;
  }
  try {
    final path = _path(uri);
    final kind = locator.value.endsWith('/')
        ? SourceEntryKind.directory
        : SourceEntryKind.file;
    if (_locator(path, kind) != locator) throw _protocol;
    return path;
  } on FormatException {
    throw _protocol;
  }
}

List<String> _path(Uri uri) {
  final segments = uri.pathSegments.toList();
  if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
  if (!segments.every(_isPathSegment)) {
    throw const FormatException('Invalid WebDAV path');
  }
  return segments;
}

bool _isPathSegment(String value) =>
    value.isNotEmpty &&
    value != '.' &&
    value != '..' &&
    !value.contains('/') &&
    !value.contains('\\') &&
    !_control.hasMatch(value);

bool _startsWith(List<String> path, List<String> prefix) {
  if (prefix.length > path.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (path[i] != prefix[i]) return false;
  }
  return true;
}

bool _samePath(List<String> first, List<String> second) =>
    first.length == second.length && _startsWith(first, second);

void _discard(HttpClientResponse response) {
  unawaited(
    response
        .listen(null, onError: (Object _) {})
        .cancel()
        .catchError((Object _) {}),
  );
}

final _control = RegExp(r'[\x00-\x1F\x7F]');
final _authorityWithUserInfo = RegExp(r'^[^:]+://[^/?#]*@');
final _statusLine = RegExp(r'^HTTP/\d(?:\.\d)?\s+(\d{3})(?:\s|$)');
final _link = RegExp(r'<([^>]+)>\s*((?:;[^,<]*)*)');
final _relation = RegExp(
  r';\s*rel\s*=\s*(?:"([^"]+)"|([^\s;]+))',
  caseSensitive: false,
);
final _strongEtag = RegExp(r'^"[^"]*"$');
final _contentRange = RegExp(
  r'^bytes (\d+)-(\d+)/(\d+)$',
  caseSensitive: false,
);
const _redirectStatuses = {301, 302, 303, 307, 308};

const _protocol = SourceException(
  kind: SourceErrorKind.protocol,
  message: 'Invalid WebDAV server response or locator',
  retryable: false,
);
const _timeout = SourceException(
  kind: SourceErrorKind.timeout,
  message: 'WebDAV request timed out',
  retryable: true,
);
const _changed = SourceException(
  kind: SourceErrorKind.integrity,
  message: 'WebDAV file changed or was truncated',
  retryable: false,
);
const _notDirectory = SourceException(
  kind: SourceErrorKind.notFound,
  message: 'The WebDAV directory does not exist',
  retryable: false,
);

SourceException _statusError(int status) {
  final kind = switch (status) {
    401 => SourceErrorKind.unauthorized,
    403 => SourceErrorKind.forbidden,
    404 || 410 => SourceErrorKind.notFound,
    408 || 504 => SourceErrorKind.timeout,
    412 || 416 => SourceErrorKind.integrity,
    429 || >= 500 => SourceErrorKind.unavailable,
    _ => SourceErrorKind.protocol,
  };
  return SourceException(
    kind: kind,
    message: 'WebDAV HTTP status $status',
    cause: status == 413 || status == 507 ? status : null,
    retryable:
        kind == SourceErrorKind.timeout || kind == SourceErrorKind.unavailable,
  );
}
