part of '../comicnotes_source_quark.dart';

final class QuarkAccountIdentity {
  const QuarkAccountIdentity(this.accountId, this.displayName);

  final String accountId;
  final String displayName;
}

/// A signed-in profile with drive access. The account ID is absent when the
/// provider does not return a trusted identifier.
typedef QuarkSessionProfile = ({String? accountId, String displayName});

/// Non-sensitive reasons why the account response could not verify identity.
enum QuarkAccountIssue {
  responseStatus,
  unreadableResponse,
  invalidEnvelope,
  emptyProfile,
  missingUid,
}

typedef QuarkAccountDiagnostic = ({
  QuarkAccountIssue issue,
  String? profileShape,
});

enum QuarkFileStage {
  metadata,
  downloadLink,
  pdfPreview,
  contentRequest,
  contentResponse,
}

enum QuarkLinkIssue { invalidData, invalidUrl, rejectedTarget }

/// A file request diagnostic contains no paths, identifiers, or credentials.
typedef QuarkFileDiagnostic = ({
  QuarkFileStage stage,
  SourceErrorKind kind,
  int? httpStatus,
  int? providerCode,
  QuarkLinkIssue? linkIssue,
});

typedef _QuarkResponseStatus = ({int httpStatus, int? providerCode});

const _originalDownloadSizeCode = 23018;

SourceException _withResponseStatus(
  SourceException error,
  int httpStatus,
  Object? providerCode,
) => SourceException(
  kind: error.kind,
  message: error.message,
  retryable: error.retryable,
  cause: (
    httpStatus: httpStatus,
    providerCode: providerCode is int ? providerCode : null,
  ),
);

SourceException _accountProtocol(
  QuarkAccountIssue issue, {
  String? profileShape,
}) => SourceException(
  kind: SourceErrorKind.protocol,
  message: '夸克账号接口未返回可核验的账号信息。',
  retryable: false,
  cause: (issue: issue, profileShape: profileShape),
);

final class QuarkApi {
  QuarkApi({
    required QuarkSession session,
    QuarkTransport? transport,
    this.expectedAccountId,
    bool requireVerifiedSession = false,
    bool compareOriginalLinkRoute = false,
    bool allowLegacyDownloadIdentityForComparison = false,
    void Function(String)? onOriginalLinkComparison,
    Future<void> Function()? onUnauthorized,
    void Function(QuarkFileDiagnostic)? onFileFailure,
  }) : _cookies = session,
       _transport = transport ?? HttpQuarkTransport(),
       _requireVerifiedSession = requireVerifiedSession,
       _compareOriginalLinkRoute = compareOriginalLinkRoute,
       _allowLegacyDownloadIdentityForComparison =
           allowLegacyDownloadIdentityForComparison,
       _onOriginalLinkComparison = onOriginalLinkComparison,
       _onUnauthorized = onUnauthorized,
       _onFileFailure = onFileFailure;

  final String? expectedAccountId;
  final QuarkSession _cookies;
  final QuarkTransport _transport;
  final bool _requireVerifiedSession;
  final bool _compareOriginalLinkRoute;
  final bool _allowLegacyDownloadIdentityForComparison;
  final void Function(String)? _onOriginalLinkComparison;
  final Future<void> Function()? _onUnauthorized;
  final void Function(QuarkFileDiagnostic)? _onFileFailure;
  final _lifetime = CancellationController();
  late final _bindingVerification = InFlightSourceRequests<Null, void>(
    (_, cancellation) => _run(cancellation, (token) async {
      await _verifySession(token);
      token.throwIfCancelled();
      _bound = true;
    }),
  );
  bool _expired = false;
  bool _bound = false;

  Future<T> _inFileStage<T>(
    QuarkFileStage stage,
    Future<T> Function() request,
  ) async {
    try {
      return await request();
    } on SourceException catch (error) {
      _reportFileFailure(stage, error);
      rethrow;
    }
  }

  void _reportFileFailure(
    QuarkFileStage stage,
    SourceException error, {
    int? httpStatus,
  }) {
    if (error.kind == SourceErrorKind.cancelled) return;
    final cause = error.cause;
    final status = cause is _QuarkResponseStatus ? cause : null;
    _onFileFailure?.call((
      stage: stage,
      kind: error.kind,
      httpStatus: httpStatus ?? status?.httpStatus,
      providerCode: status?.providerCode,
      linkIssue: cause is QuarkLinkIssue ? cause : null,
    ));
  }

  void _validateContentResponse(
    QuarkResponse response,
    void Function() validate,
  ) {
    try {
      validate();
    } on SourceException catch (error) {
      _reportFileFailure(
        QuarkFileStage.contentResponse,
        error,
        httpStatus: response.statusCode,
      );
      rethrow;
    }
  }

  Future<QuarkAccountIdentity> verifyAccount({
    CancellationToken? cancellation,
    void Function()? onIdentityVerified,
  }) => _run(cancellation, (token) async {
    final profile = await _verifySession(
      token,
      requireAccountId: true,
      onProfileVerified: onIdentityVerified,
    );
    return QuarkAccountIdentity(profile.accountId!, profile.displayName);
  });

  /// Checks a signed-in profile and root access. A configured
  /// [expectedAccountId] always requires an exact provider ID match.
  Future<QuarkSessionProfile> verifySession({
    CancellationToken? cancellation,
    void Function()? onProfileVerified,
  }) => _run(
    cancellation,
    (token) => _verifySession(token, onProfileVerified: onProfileVerified),
  );

  Future<QuarkSessionProfile> _verifySession(
    CancellationToken cancellation, {
    bool requireAccountId = false,
    void Function()? onProfileVerified,
  }) async {
    late final QuarkSessionProfile profile;
    await _json(
      Uri.https(_panHost, '/account/info', {'fr': 'pc', 'platform': 'pc'}),
      cancellation,
      validateAccount: (data) {
        profile = _accountProfile(data, requireAccountId: requireAccountId);
      },
    );
    onProfileVerified?.call();
    // Verify the same jar can access the web drive as well as the account site.
    await _listPage('0', 1, 1, cancellation);
    return profile;
  }

  QuarkSessionProfile _accountProfile(
    Map<String, dynamic> data, {
    required bool requireAccountId,
  }) {
    final uid = _providerUid(data['uid']) ?? _providerUid(data['user_id']);
    if (uid == null && (requireAccountId || expectedAccountId != null)) {
      throw _accountProtocol(
        QuarkAccountIssue.missingUid,
        profileShape: _accountProfileShape(data),
      );
    }
    final accountId = uid == null
        ? null
        : 'uid-sha256:${sha256.convert(utf8.encode(uid))}';
    if (expectedAccountId != null && accountId != expectedAccountId) {
      throw const AccountException(AccountProblem.accountMismatch);
    }
    final nickname = data['nickname'];
    final displayName = nickname is String ? nickname.trim() : '';
    if (uid == null && displayName.isEmpty) {
      throw _accountProtocol(QuarkAccountIssue.invalidEnvelope);
    }
    return (
      accountId: accountId,
      displayName: displayName.isNotEmpty ? displayName : '夸克网盘',
    );
  }

  Future<void> _ensureBound(CancellationToken cancellation) async {
    if (_bound || (expectedAccountId == null && !_requireVerifiedSession)) {
      return;
    }
    await _bindingVerification.run(null, cancellation);
  }

  void close() {
    if (_lifetime.token.isCancelled) return;
    _lifetime.cancel();
    _cookies._close();
    _transport.close();
  }

  Future<T> _run<T>(
    CancellationToken? cancellation,
    Future<T> Function(CancellationToken) operation,
  ) async {
    final (token, dispose) = _operation(cancellation);
    try {
      return await operation(token);
    } finally {
      dispose();
    }
  }

  (CancellationToken, void Function()) _operation(
    CancellationToken? cancellation, [
    CancellationToken? owner,
  ]) {
    _lifetime.token.throwIfCancelled();
    cancellation?.throwIfCancelled();
    owner?.throwIfCancelled();
    if (_expired) throw _reauth;
    final controller = CancellationController();
    final removeLifetime = _lifetime.token.onCancel(controller.cancel);
    final removeCaller = cancellation?.onCancel(controller.cancel);
    final removeOwner = owner?.onCancel(controller.cancel);
    return (
      controller.token,
      () {
        removeLifetime();
        removeCaller?.call();
        removeOwner?.call();
      },
    );
  }

  Future<Map<String, dynamic>> _json(
    Uri uri,
    CancellationToken cancellation, {
    Map<String, Object>? body,
    void Function(Map<String, dynamic>)? validateAccount,
    String? userAgent,
  }) async {
    final account = validateAccount != null;
    final preview = uri.path == '/1/clouddrive/pdf/preview';
    final originalDownload = uri.path == '/1/clouddrive/file/download';
    final comparison = originalDownload && uri.host == 'drive.quark.cn';
    cancellation.throwIfCancelled();
    final cookie = _cookies._header(uri);
    if (comparison && cookie == null) {
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: '当前夸克网页登录未授权此取链域名。',
        retryable: false,
      );
    }
    if (cookie == null) await _unauthorized(cancellation);
    final response = await _send(
      body == null ? 'GET' : 'POST',
      uri,
      {
        'Accept': comparison
            ? 'application/json, text/plain, */*'
            : 'application/json',
        'Accept-Encoding': 'identity',
        'Referer': comparison ? _origin : '$_origin/',
        if (!comparison) 'Origin': _origin,
        'Cookie': cookie,
        if (body != null)
          'Content-Type': comparison
              ? 'application/json'
              : 'application/json; charset=utf-8',
      },
      cancellation,
      body: body == null ? null : jsonEncode(body),
      userAgent: userAgent,
    );
    try {
      final status = response.statusCode;
      if (status == 401 && !comparison) {
        await _unauthorized(cancellation, httpStatus: preview ? status : null);
      }
      if (status != 200) {
        final failure = _statusError(status);
        if (account) {
          throw failure.kind == SourceErrorKind.protocol
              ? _accountProtocol(QuarkAccountIssue.responseStatus)
              : failure;
        }
        final code =
            (originalDownload && status == 400) ||
                (preview && _onFileFailure != null)
            ? await _downloadErrorCode(response, cancellation)
            : null;
        if (originalDownload && code == _originalDownloadSizeCode) {
          throw QuarkStorageSource.originalDownloadTooLarge;
        }
        throw _withResponseStatus(failure, status, code);
      }
      final bytes = await _readBounded(response, 4 * 1024 * 1024, cancellation);
      Object? value;
      try {
        value = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw account
            ? _accountProtocol(QuarkAccountIssue.unreadableResponse)
            : _badResponse;
      }
      if (account && value is! Map<String, dynamic>) {
        throw _accountProtocol(QuarkAccountIssue.invalidEnvelope);
      }
      final decoded = _object(value);
      if (validateAccount != null) {
        final success = decoded['success'];
        if (success == false) await _unauthorized(cancellation);
        if (success != true &&
            (decoded.containsKey('success') || decoded['code'] != 'OK')) {
          throw _accountProtocol(QuarkAccountIssue.invalidEnvelope);
        }
        final data = decoded['data'];
        if (data is! Map<String, dynamic>) {
          throw _accountProtocol(QuarkAccountIssue.invalidEnvelope);
        }
        // Logged-out requests can return success=true and data={}.
        if (data.isEmpty) {
          await _unauthorized(
            cancellation,
            issue: QuarkAccountIssue.emptyProfile,
          );
        }
        // Do not persist cookies from an identity mismatch.
        validateAccount(data);
      } else {
        final status = decoded['status'];
        final code = decoded['code'];
        if ((status == 401 || code == 401) && !comparison) {
          await _unauthorized(
            cancellation,
            httpStatus: preview ? response.statusCode : null,
            providerCode: code,
          );
        }
        if (status is int && status >= 400) {
          throw _withResponseStatus(
            _statusError(status),
            response.statusCode,
            code,
          );
        }
        if (code is int && code >= 400 && code <= 599) {
          throw _withResponseStatus(
            _statusError(code),
            response.statusCode,
            code,
          );
        }
        if (code != 0 && code != 200) {
          throw _withResponseStatus(_badResponse, response.statusCode, code);
        }
      }
      cancellation.throwIfCancelled();
      // Only the two API origins can rotate persisted account credentials.
      if (!comparison) {
        await _cookies._receive(uri, response.values('set-cookie'));
      }
      cancellation.throwIfCancelled();
      return decoded;
    } finally {
      await response.close();
    }
  }

  static Future<int?> _downloadErrorCode(
    QuarkResponse response,
    CancellationToken cancellation,
  ) async {
    try {
      final bytes = await _readBounded(response, 16 * 1024, cancellation);
      final body = jsonDecode(utf8.decode(bytes));
      final code = body is Map<String, dynamic> ? body['code'] : null;
      return code is int ? code : null;
    } on FormatException {
      return null;
    } on SourceException {
      cancellation.throwIfCancelled();
      return null;
    }
  }

  Future<Never> _unauthorized(
    CancellationToken cancellation, {
    QuarkAccountIssue? issue,
    int? httpStatus,
    Object? providerCode,
  }) async {
    cancellation.throwIfCancelled();
    if (!_expired) {
      _expired = true;
      await _onUnauthorized?.call();
    }
    throw issue == null
        ? (httpStatus == null
              ? _reauth
              : _withResponseStatus(_reauth, httpStatus, providerCode))
        : SourceException(
            kind: _reauth.kind,
            message: _reauth.message,
            retryable: _reauth.retryable,
            cause: (issue: issue, profileShape: null as String?),
          );
  }

  Future<QuarkResponse> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    CancellationToken cancellation, {
    String? body,
    String? userAgent,
  }) async {
    cancellation.throwIfCancelled();
    if (_expired) throw _reauth;
    try {
      final response = await _transport.send(
        method,
        uri,
        headers: {...headers, 'User-Agent': userAgent ?? _userAgent},
        body: body,
        cancellation: cancellation,
      );
      if (cancellation.isCancelled) await response.close();
      cancellation.throwIfCancelled();
      return response;
    } catch (error) {
      cancellation.throwIfCancelled();
      throw _networkError(error);
    }
  }

  static Uri _drive(String path, [Map<String, String> query = const {}]) =>
      Uri.https(_driveHost, '/1/clouddrive/$path', {
        'pr': 'ucpro',
        'fr': 'pc',
        'uc_param_str': '',
        ...query,
      });

  Future<({List<dynamic> rows, int? total, int? pageSize})> _listPage(
    String parent,
    int page,
    int size,
    CancellationToken cancellation,
  ) async {
    final response = await _json(
      _drive('file/sort', {
        'pdir_fid': parent,
        '_page': '$page',
        '_size': '$size',
        '_fetch_total': '1',
        '_fetch_sub_dirs': '0',
        'fetch_all_file': '1',
      }),
      cancellation,
    );
    final meta = response['metadata'];
    final total = meta is Map ? _nonnegativeInt(meta['_total']) : null;
    final pageSize = meta is Map ? _nonnegativeInt(meta['_size']) : null;
    final actualPage = meta is Map ? _nonnegativeInt(meta['_page']) : null;
    if (actualPage != null && actualPage != page) throw _badResponse;
    return (
      rows: _array(_object(response['data'])['list']),
      total: total,
      pageSize: pageSize == 0 ? null : pageSize,
    );
  }

  Future<List<_QuarkItem>> _list(
    String parent,
    CancellationToken cancellation,
  ) async {
    const requestedSize = 100;
    final items = <String, _QuarkItem>{};
    var seen = 0;
    for (var page = 1; ; page++) {
      final result = await _listPage(parent, page, requestedSize, cancellation);
      if (result.rows.isEmpty) {
        if (result.total != null && seen < result.total!) throw _badResponse;
        break;
      }
      final countBefore = items.length;
      for (final row in result.rows) {
        final item = _QuarkItem.parse(row, parent: parent);
        if (item.fid == parent) throw _badResponse;
        items[item.fid] = item;
      }
      seen += result.rows.length;
      if (items.length == countBefore) throw _badResponse;
      if (result.total != null
          ? seen >= result.total!
          : result.rows.length < (result.pageSize ?? requestedSize)) {
        break;
      }
    }
    return items.values.toList();
  }

  Future<List<_QuarkItem>> _search(
    String query,
    CancellationToken cancellation,
  ) async {
    final response = await _json(
      _drive('file/search', {'q': query, '_page': '1', '_size': '50'}),
      cancellation,
    );
    return [
      for (final item in _array(_object(response['data'])['list']))
        _QuarkItem.parse(item),
    ];
  }

  Future<_QuarkItem> _stat(String fid, CancellationToken cancellation) async {
    final response = await _json(
      _drive('file/info', {
        'fid': fid,
        '_fetch_full_path': '0',
        'need_profile_tags': '1',
      }),
      cancellation,
    );
    final item = _object(response['data']);
    if (item['status'] == 0) throw _missing;
    if (item['fid'] != fid) throw _badResponse;
    return _QuarkItem.parse(item);
  }

  static const _legacyComparisonUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 '
      'Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch';
  Future<_QuarkLink> _link(
    _QuarkItem item,
    CancellationToken cancellation, {
    required bool ranged,
  }) async {
    final fid = item.fid;
    final uri = _compareOriginalLinkRoute
        ? Uri.https('drive.quark.cn', '/1/clouddrive/file/download', {
            'pr': 'ucpro',
            'fr': 'pc',
          })
        : _drive('file/download');
    Future<Map<String, dynamic>> request({String? userAgent}) => _json(
      uri,
      cancellation,
      body: {
        'fids': [fid],
      },
      userAgent: userAgent,
    );
    Map<String, dynamic> response;
    var usedLegacy = false;
    try {
      response = await request();
    } on SourceException catch (error) {
      final name = item.name.toLowerCase();
      if (!_compareOriginalLinkRoute ||
          !_allowLegacyDownloadIdentityForComparison ||
          !ranged ||
          !identical(error, QuarkStorageSource.originalDownloadTooLarge) ||
          !(name.endsWith('.epub') || name.endsWith('.cbz'))) {
        rethrow;
      }
      _onOriginalLinkComparison?.call('identity=manjian http=400 code=23018');
      usedLegacy = true;
      response = await request(userAgent: _legacyComparisonUserAgent);
    }
    final data = response['data'];
    if (usedLegacy && data is List && data.length == 1) {
      final row = data.single;
      final raw = row is Map ? row['download_url'] : null;
      final host = raw is String ? Uri.tryParse(raw)?.host : null;
      if (host != null &&
          RegExp(
            r'^dl-[a-z0-9-]{1,30}\.(?:drive|pds)\.quark\.cn$',
          ).hasMatch(host)) {
        _onOriginalLinkComparison?.call('identity=legacy deliveryHost=$host');
      }
    }
    final direct = _directLink(data, fid);
    if (direct != null) {
      if (_compareOriginalLinkRoute) {
        _onOriginalLinkComparison?.call(
          'identity=${usedLegacy ? 'legacy' : 'manjian'} link=accepted',
        );
      }
      return direct;
    }
    if (data is! Map<String, dynamic>) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    final immediate = data['task_resp'];
    if (immediate is Map && immediate['data'] is List) {
      return _parseLink(immediate['data'], fid);
    }
    final taskId = data['task_id'];
    if (taskId is! String || !QuarkLocator._valid(taskId)) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    for (var attempt = 0; attempt < 15; attempt++) {
      final response = await _json(
        _drive('task', {'task_id': taskId, 'retry_index': '0'}),
        cancellation,
      );
      final payload = _object(response['data']);
      if (payload['task_id'] != null && payload['task_id'] != taskId) {
        throw _badResponse;
      }
      if (_downloadUrlKeys.any((key) => payload[key] is String)) {
        return _parseLink([payload], fid);
      }
      if (payload['data'] is List && (payload['data'] as List).isNotEmpty) {
        return _parseLink(payload['data'], fid);
      }
      if (payload['status'] != 0 && payload['status'] != 1) {
        throw _badResponse;
      }
      final delayMs = switch (attempt) {
        0 => 150,
        1 => 300,
        2 => 500,
        _ => 1000,
      };
      await cancellation.wait(
        Future<void>.delayed(Duration(milliseconds: delayMs)),
      );
    }
    throw const SourceException(
      kind: SourceErrorKind.timeout,
      message: '夸克网盘暂未生成下载地址，请重试。',
      retryable: true,
    );
  }

  Future<_QuarkPdfPreview> _pdfPreview(
    String fid,
    CancellationToken cancellation,
  ) => _inFileStage(QuarkFileStage.pdfPreview, () async {
    final response = await _json(
      _drive('pdf/preview'),
      cancellation,
      body: {'fid': fid},
    );
    final data = response['data'];
    if (data is! Map<String, dynamic>) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    final pageCount = _nonnegativeInt(data['page_number']);
    if (data['page_number'] != null && (pageCount == null || pageCount == 0)) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    final link = _parseLink([data], fid, preview: true);
    if (link.size == null || link.size == 0) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    return (link: link, pageCount: pageCount);
  });

  static const _downloadUrlKeys = ['download_url', 'downloadUrl', 'url'];
  static const _originalDownloadHost = 'dl-pc-zb.drive.quark.cn';
  static const _comparisonDownloadHost = 'dl-pc-sz.drive.quark.cn';
  static const _pdfPreviewHost = 'dl-c-zb-u.drive.quark.cn';

  _QuarkLink? _directLink(Object? data, String fid) {
    if (data is List) return _parseLink(data, fid);
    if (data is! Map<String, dynamic>) return null;
    if (data['list'] is List) return _parseLink(data['list'], fid);
    if (data.containsKey(fid)) {
      if (data.length != 1) throw _linkProtocol(QuarkLinkIssue.invalidData);
      return _parseLink([data[fid]], fid);
    }
    if (_downloadUrlKeys.any(data.containsKey)) return _parseLink([data], fid);
    return null;
  }

  _QuarkLink _parseLink(Object? value, String fid, {bool preview = false}) {
    if (value is! List || value.length != 1) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    final item = value.single;
    if (item is! Map<String, dynamic> ||
        (item['fid'] != null && item['fid'] != fid)) {
      throw _linkProtocol(QuarkLinkIssue.invalidData);
    }
    final raw = _downloadUrlKeys
        .map((key) => item[key])
        .whereType<String>()
        .where((url) => url.trim().isNotEmpty)
        .firstOrNull;
    final uri = raw == null ? null : Uri.tryParse(raw);
    if (uri == null) throw _linkProtocol(QuarkLinkIssue.invalidUrl);
    if (!_downloadTarget(uri, preview: preview)) {
      throw _linkProtocol(QuarkLinkIssue.rejectedTarget);
    }
    return _QuarkLink(
      uri,
      _nonnegativeInt(item['size']),
      _modifiedTime(item)?.millisecondsSinceEpoch,
      _digest(item['md5']),
    );
  }

  static SourceException _linkProtocol(QuarkLinkIssue issue) => SourceException(
    kind: _badResponse.kind,
    message: _badResponse.message,
    retryable: _badResponse.retryable,
    cause: issue,
  );

  Future<QuarkResponse> _download(
    _QuarkLink link,
    CancellationToken cancellation, {
    required bool preview,
    String? range,
    String? ifMatch,
    void Function()? onRequest,
  }) async {
    var target = link.uri;
    for (var redirects = 0; redirects <= 4; redirects++) {
      if (!_downloadTarget(target, preview: preview)) throw _badResponse;
      final previewHost = preview && target.host == _pdfPreviewHost;
      final originalHost = !preview && _originalContentHost(target.host);
      final cookie =
          _firstPartyDownloadHost(target.host) || previewHost || originalHost
          ? _cookies._header(target)
          : null;
      onRequest?.call();
      final response = await _send('GET', target, {
        'Accept-Encoding': 'identity',
        'Referer': '$_origin/',
        if (previewHost) 'Origin': _origin,
        if (cookie != null) 'Cookie': cookie,
        if (range != null) 'Range': range,
        if (ifMatch != null) 'If-Match': ifMatch,
      }, cancellation);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.header('location');
      await response.close();
      if (location == null || location.isEmpty) throw _badResponse;
      try {
        target = target.resolve(location);
      } on FormatException {
        throw _badResponse;
      }
    }
    throw _badResponse;
  }

  bool _downloadTarget(Uri uri, {required bool preview}) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      uri.port == 443 &&
      (_firstPartyDownloadHost(uri.host) ||
          uri.host.endsWith('.aliyuncs.com') ||
          (preview
              ? uri.host == _pdfPreviewHost
              : _originalContentHost(uri.host)));

  bool _originalContentHost(String host) =>
      host == _originalDownloadHost ||
      (_compareOriginalLinkRoute && host == _comparisonDownloadHost);

  static bool _firstPartyDownloadHost(String host) =>
      host == _driveHost ||
      host == 'drive.quark.cn' ||
      (host.startsWith('dl-') && host.endsWith('.pds.quark.cn'));
}

final class _QuarkItem {
  const _QuarkItem({
    required this.fid,
    required this.name,
    required this.isFile,
    this.parent,
    this.path,
    this.size,
    this.modifiedAt,
  });

  factory _QuarkItem.parse(Object? value, {String? parent}) {
    final item = _object(value);
    final fid = item['fid'];
    final name = item['file_name'];
    final file = item['file'];
    final directory = item['dir'];
    final parentFid = item['pdir_fid'];
    final rawPath = item['file_path'];
    if (fid is! String ||
        !QuarkLocator._valid(fid) ||
        name is! String ||
        name.isEmpty ||
        (file is! bool && directory is! bool) ||
        (file is bool && directory is bool && file == directory) ||
        (parent != null && parentFid != null && parentFid != parent)) {
      throw _badResponse;
    }
    final isFile = file is bool ? file : directory == false;
    final size = _nonnegativeInt(item['size']);
    if (isFile && size == null) throw _badResponse;
    return _QuarkItem(
      fid: fid,
      name: _decodeFileName(name),
      isFile: isFile,
      parent: parentFid is String ? parentFid : parent,
      path: rawPath is String && rawPath.startsWith('/')
          ? _decodeFileName(rawPath)
          : null,
      size: isFile ? size : null,
      modifiedAt: _modifiedTime(item),
    );
  }

  final String fid;
  final String name;
  final String? parent;
  final String? path;
  final bool isFile;
  final int? size;
  final DateTime? modifiedAt;

  String? get revision =>
      modifiedAt == null ? null : 'mtime:${modifiedAt!.millisecondsSinceEpoch}';
}

typedef _QuarkPdfPreview = ({_QuarkLink link, int? pageCount});

final class _QuarkLink {
  const _QuarkLink(this.uri, this.size, this.mtime, this.md5);

  final Uri uri;
  final int? size;
  final int? mtime;
  final String? md5;
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw _badResponse;
}

List<dynamic> _array(Object? value) {
  if (value is List) return value;
  throw _badResponse;
}

String? _providerUid(Object? value) => switch (value) {
  String() when QuarkLocator._valid(value) => value,
  int() when value > 0 => '$value',
  _ => null,
};

// Only fixed protocol field names and value types may enter diagnostics.
String _accountProfileShape(Map<String, dynamic> data) {
  const identityFields = [
    'uid',
    'user_id',
    'userId',
    'userID',
    'account_id',
    'accountId',
    'id',
    'uid_str',
    'uidStr',
    'quark_id',
    'quarkId',
    'quark_uid',
    'uuid',
    'nickname',
    'config',
  ];
  return [
    'fields:${data.length}',
    for (final field in identityFields)
      if (data.containsKey(field))
        '$field:${switch (data[field]) {
          String() => 'string',
          int() => 'int',
          num() => 'number',
          Map() => 'object',
          null => 'null',
          _ => 'other',
        }}',
  ].join(',');
}

int? _nonnegativeInt(Object? value) =>
    value is int && value >= 0 ? value : null;

DateTime? _modifiedTime(Map<String, dynamic> item) {
  final value = _nonnegativeInt(item['updated_at']);
  if (value == null || value == 0 || value > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

// The web directory API escapes display names; decode once without treating
// names as HTML markup or changing unescaped Unicode.
final _nameEntity = RegExp(r'&(amp|lt|gt|quot|apos|#\d+|#[xX][0-9a-fA-F]+);');

String _decodeFileName(String name) =>
    name.replaceAllMapped(_nameEntity, (match) {
      final entity = match[1]!;
      return switch (entity) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        _ => _decodeNumericEntity(entity, match[0]!),
      };
    });

String _decodeNumericEntity(String entity, String original) {
  final hex = entity.startsWith('#x') || entity.startsWith('#X');
  final value = int.tryParse(
    entity.substring(hex ? 2 : 1),
    radix: hex ? 16 : 10,
  );
  if (value == null ||
      value < 32 ||
      value > 0x10ffff ||
      (value >= 0xd800 && value <= 0xdfff)) {
    return original;
  }
  return String.fromCharCode(value);
}

final _md5Pattern = RegExp(r'^[a-fA-F0-9]{32}$');
String? _digest(Object? value) =>
    value is String && _md5Pattern.hasMatch(value) ? value.toLowerCase() : null;

SourceException _statusError(int status) => switch (status) {
  401 => _reauth,
  403 => const SourceException(
    kind: SourceErrorKind.forbidden,
    message: '当前账号没有读取此夸克网盘文件的权限。',
    retryable: false,
  ),
  404 || 410 => _missing,
  412 => _changed,
  408 || 504 => const SourceException(
    kind: SourceErrorKind.timeout,
    message: '夸克网盘响应超时，请重试。',
    retryable: true,
  ),
  429 || >= 500 => const SourceException(
    kind: SourceErrorKind.unavailable,
    message: '夸克网盘暂时不可用，请稍后重试。',
    retryable: true,
  ),
  _ => _badResponse,
};
