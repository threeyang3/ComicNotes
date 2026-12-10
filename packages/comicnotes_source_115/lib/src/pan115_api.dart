part of '../comicnotes_source_115.dart';

const pan115OpenListAuthProfileId = 'openlist:115cloud_go';
const _pan115PageSize = 200;

enum Pan115VerificationStep { identity, rootDirectory }

final class Pan115VerificationException extends AccountException {
  const Pan115VerificationException(super.problem, this.step, this.detail);

  final Pan115VerificationStep step;
  final String? detail;
}

/// A complete credential pair issued by 115. Expiry comes from the response.
final class Pan115Tokens {
  const Pan115Tokens({
    required this.accessToken,
    required this.refreshToken,
    required this.receivedAt,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime receivedAt;
  final DateTime expiresAt;

  CredentialBundle bind(
    String accountId,
    String authProfileId, {
    required int revision,
    String scope = '',
  }) => CredentialBundle(
    accessToken: accessToken,
    refreshToken: refreshToken,
    accountId: accountId,
    authProfileId: authProfileId,
    receivedAt: receivedAt,
    expiresAt: expiresAt,
    revision: revision,
    scope: scope,
  );

  @override
  String toString() => 'Pan115Tokens(redacted)';
}

/// Read-only subset of the 115 Open Platform. Endpoints, fields, and request
/// methods are cross-checked against OpenListTeam/115-sdk-go at 788107ec.
final class Pan115Api {
  Pan115Api({
    HttpClient? client,
    Duration timeout = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _http = _Pan115Http(client: client, timeout: timeout),
       _clock = clock ?? DateTime.now;

  final _Pan115Http _http;
  final DateTime Function() _clock;
  final _lifetime = CancellationController();

  void close() {
    _lifetime.cancel();
    _http.close();
  }

  /// Verify both the provider's stable user ID and access to the account root.
  /// No display name, file path, or callback field is used as an identity.
  Future<({String accountId, String displayName})> verifyAccessToken(
    String accessToken, {
    CancellationToken? cancellation,
  }) => _run(cancellation, (token) async {
    var step = Pan115VerificationStep.identity;
    try {
      final user = _object(
        (await _fileApi('/open/user/info', accessToken, token))['data'],
      );
      final id = _id(user['user_id']);
      if (id == null || id == '0') throw _protocolWith(tr('缺少有效账号 ID'));
      final nickname = user['user_name'];
      final name = nickname is String && nickname.trim().isNotEmpty
          ? nickname
          : trf('115 账号 {id}', {'id': id});
      step = Pan115VerificationStep.rootDirectory;
      await _listPage('0', 0, accessToken, token);
      return (accountId: id, displayName: name);
    } on SourceException catch (error) {
      final cause = error.cause;
      throw Pan115VerificationException(
        _accountProblem(error.kind),
        step,
        cause is _ProtocolDetail ? cause.label : null,
      );
    }
  });

  Future<Pan115Tokens> refresh(
    String refreshToken, {
    CancellationToken? cancellation,
    Future<void> Function()? beforeDispatch,
  }) => _run(cancellation, (token) async {
    try {
      final requestedAt = _clock().toUtc();
      final json = await _http.json(
        Uri.https('passportapi.115.com', '/open/refreshToken'),
        token,
        form: {'refresh_token': refreshToken},
        refreshing: true,
        beforeDispatch: beforeDispatch,
      );
      final code = _providerCode(json);
      final state = json['state'];
      if (!_success(state) || code != null) {
        throw switch (code) {
          40140114 ||
          40140115 ||
          40140116 ||
          40140119 ||
          40140120 => const AccountException(AccountProblem.needsReauth),
          40110000 || 40140117 || 40140121 || 20130827 || 770004 || 911
              when state == false || _int(state) == 0 =>
            const _Pan115RefreshRejected(),
          _ => const AccountException(AccountProblem.protocol),
        };
      }
      final data = json['data'];
      if (data is! Map<String, Object?>) {
        throw const AccountException(AccountProblem.repairRequired);
      }
      final access = data['access_token'];
      final refresh = data['refresh_token'];
      final expiresIn = _int(data['expires_in']);
      if (!_validToken(access) ||
          !_validToken(refresh) ||
          expiresIn == null ||
          expiresIn <= 0 ||
          expiresIn > 315360000) {
        // The success envelope may already have invalidated the old token.
        throw const AccountException(AccountProblem.repairRequired);
      }
      return Pan115Tokens(
        accessToken: access as String,
        refreshToken: refresh as String,
        receivedAt: requestedAt,
        expiresAt: requestedAt.add(Duration(seconds: expiresIn)),
      );
    } on SourceException catch (error) {
      throw AccountException(_accountProblem(error.kind));
    }
  });

  Future<Map<String, Object?>> _fileApi(
    String path,
    String accessToken,
    CancellationToken token, {
    Map<String, String>? query,
    Map<String, String>? form,
  }) async {
    if (!_validToken(accessToken)) throw _unauthorized;
    final data = await _http.json(
      Uri.https('proapi.115.com', path, query),
      token,
      accessToken: accessToken,
      form: form,
    );
    if (!_success(data['state'])) {
      final code = _providerCode(data);
      throw switch (code) {
        99 || 40140123 || 40140124 || 40140125 || 40140126 => _unauthorized,
        40140116 || 40140119 => _unauthorized,
        430004 => _notFound,
        403 || 40101017 => _forbidden,
        40110000 ||
        40140117 ||
        40140121 ||
        20130827 ||
        770004 ||
        911 => _unavailable,
        _ => _protocolWith(
          code != null && code > 0 && code <= 99999999
              ? trf('115 错误码 {code}', {'code': code})
              : tr('接口返回状态异常'),
        ),
      };
    }
    return data;
  }

  Future<_Pan115Page> _listPage(
    String id,
    int offset,
    String accessToken,
    CancellationToken token,
  ) async {
    final result = await _fileApi(
      '/open/ufile/files',
      accessToken,
      token,
      query: {
        'cid': id,
        'offset': '$offset',
        'limit': '$_pan115PageSize',
        'show_dir': '1',
        'cur': '1',
        'asc': '1',
        'o': 'file_name',
      },
    );
    final count = _int(result['count']);
    if (count == null || count < 0) throw _protocolWith(tr('目录总数无效'));
    if (_int(result['offset']) != offset) throw _protocolWith(tr('分页偏移不匹配'));
    final directory = result['cid'];
    if (directory != null && _id(directory) != id) {
      throw _protocolWith(tr('返回的目录不匹配'));
    }
    final data = result['data'];
    if (data is! List) throw _protocolWith(tr('目录条目不是列表'));
    if (data.length > _pan115PageSize) {
      throw _protocolWith(tr('返回条数超出分页上限'));
    }
    final path = _listingPath(result['path'], id);
    final items = <_Pan115Item>[];
    for (final raw in data) {
      final item = _object(raw);
      if (_id(item['pid']) != id) throw _protocolWith(tr('文件所属目录不符'));
      final name = _name(item['fn']);
      items.add(
        _Pan115Item.parse(
          id: item['fid'],
          category: item['fc'],
          name: name,
          parent: id,
          path: path == null ? null : '$path/$name',
          size: item['fs'],
          sha: item['sha1'],
          modified: item['upt'],
          pickCode: item['pc'],
        ),
      );
    }
    return (count: count, items: items);
  }

  Future<_Pan115Item> _item(
    String id,
    String accessToken,
    CancellationToken token,
  ) async {
    final result = await _fileApi(
      '/open/folder/get_info',
      accessToken,
      token,
      query: {'file_id': id},
    );
    final raw = result['data'];
    if (raw is List && raw.isEmpty) throw _notFound;
    final data = _object(raw is List && raw.length == 1 ? raw.single : raw);
    if (_id(data['file_id']) != id) throw _protocol;
    final name = _name(data['file_name']);
    final parent = _metadataParent(data['paths'], id);
    return _Pan115Item.parse(
      id: id,
      category: data['file_category'],
      name: name,
      parent: parent?.id,
      path: parent == null ? null : '${parent.path}/$name',
      size: data['size_byte'],
      sha: data['sha1'],
      modified: data['utime'],
      pickCode: data['pick_code'],
    );
  }

  Future<Uri> _link(
    _Pan115Item item,
    String accessToken,
    CancellationToken token,
  ) async {
    final code = item.pickCode;
    if (code == null) throw _originalUnavailable;
    final Map<String, Object?> result;
    try {
      result = await _fileApi(
        '/open/ufile/downurl',
        accessToken,
        token,
        form: {'pick_code': code},
      );
    } on SourceException catch (error) {
      if (error.kind == SourceErrorKind.forbidden ||
          error.kind == SourceErrorKind.notFound) {
        // The ID lookup already found the object. A failed link request is
        // not sufficient evidence to mark a library entry missing.
        throw _originalUnavailable;
      }
      rethrow;
    }
    final files = _object(result['data']);
    if (!files.containsKey(item.id)) {
      if (files.isEmpty) throw _originalUnavailable;
      throw _changed;
    }
    final file = _object(files[item.id]);
    if (_int(file['file_size']) != item.size ||
        _sha1(file['sha1']) != item.sha ||
        file['pick_code'] != code) {
      throw _changed;
    }
    final target = _object(file['url'])['url'];
    final uri = target is String ? Uri.tryParse(target) : null;
    if (uri == null || !_secureUri(uri)) throw _protocol;
    return uri;
  }

  Future<T> _run<T>(
    CancellationToken? cancellation,
    Future<T> Function(CancellationToken) work,
  ) async {
    final operation = CancellationController();
    final stop = _lifetime.token.onCancel(operation.cancel);
    final cancel = cancellation?.onCancel(operation.cancel);
    try {
      operation.token.throwIfCancelled();
      return await work(operation.token);
    } finally {
      cancel?.call();
      stop();
    }
  }
}

/// A recognized rejection envelope confirms that no token was rotated.
final class _Pan115RefreshRejected extends AccountException {
  const _Pan115RefreshRejected() : super(AccountProblem.unavailable);
}

typedef _Pan115Page = ({int count, List<_Pan115Item> items});

// Only fixed text and bounded error codes may reach verification UI.
final class _ProtocolDetail {
  const _ProtocolDetail(this.label);

  final String label;
}

SourceException _protocolWith(String label) => SourceException(
  kind: SourceErrorKind.protocol,
  message: _protocol.message,
  retryable: _protocol.retryable,
  cause: _ProtocolDetail(label),
);

final class _Pan115Item {
  const _Pan115Item({
    required this.id,
    required this.kind,
    required this.name,
    this.parent,
    this.path,
    this.size,
    this.sha,
    this.modifiedAt,
    this.pickCode,
  });

  factory _Pan115Item.parse({
    required Object? id,
    required Object? category,
    required String name,
    String? parent,
    String? path,
    Object? size,
    Object? sha,
    Object? modified,
    Object? pickCode,
  }) {
    final itemId = _id(id);
    final type = _int(category);
    if (itemId == null || itemId == '0' || (type != 0 && type != 1)) {
      throw _protocol;
    }
    final fileSize = type == 1 ? _int(size) : null;
    if (type == 1 && (fileSize == null || fileSize < 0)) throw _protocol;
    final updated = _int(modified);
    return _Pan115Item(
      id: itemId,
      kind: type == 1 ? SourceEntryKind.file : SourceEntryKind.directory,
      name: name,
      parent: parent,
      path: path,
      size: fileSize,
      sha: type == 1 ? _sha1(sha) : null,
      modifiedAt: updated != null && updated > 0 && updated < 8640000000000
          ? DateTime.fromMillisecondsSinceEpoch(updated * 1000, isUtc: true)
          : null,
      pickCode: _validToken(pickCode) ? pickCode as String : null,
    );
  }

  final String id;
  final SourceEntryKind kind;
  final String name;
  final String? parent;
  final String? path;
  final int? size;
  final String? sha;
  final DateTime? modifiedAt;
  final String? pickCode;

  bool get isFile => kind == SourceEntryKind.file;
  String? get revision => sha == null ? null : 'sha1:$sha:$size';
  SourceLocator get locator =>
      isFile ? Pan115Locator.file(id) : Pan115Locator.directory(id);
}

final _controls = RegExp(r'[\x00-\x1F\x7F]');
final _shaPattern = RegExp(r'^[a-fA-F0-9]{40}$');

int? _int(Object? value) => switch (value) {
  int n => n,
  String s => int.tryParse(s),
  _ => null,
};

String? _sha1(Object? value) =>
    value is String && _shaPattern.hasMatch(value) ? value.toLowerCase() : null;

String _name(Object? value) {
  if (value is! String || value.isEmpty) throw _protocol;
  return value;
}

bool _validToken(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.trim() == value &&
    !_controls.hasMatch(value);

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) throw _protocol;
  return value;
}

bool _success(Object? value) => value == true || _int(value) == 1;

int? _providerCode(Map<String, Object?> data) {
  final code = _int(data['code']);
  if (code != null && code != 0) return code;
  final errno = _int(data['errno']);
  if (errno != null && errno != 0) return errno;
  // Some rate-limit responses put the number in message and text in code.
  return _int(data['message']) == 770004 ? 770004 : null;
}

String? _listingPath(Object? raw, String directory) {
  if (directory == '0') return '';
  if (raw is! List || raw.isEmpty) return null;
  final parts = raw.map(_object).toList();
  if (_id(parts.last['cid']) != directory) return null;
  return '/${parts.where((item) => _id(item['cid']) != '0').map((item) => _name(item['name'])).join('/')}';
}

({String id, String path})? _metadataParent(Object? raw, String current) {
  if (raw is! List || raw.isEmpty) return null;
  final parts = raw
      .map(_object)
      .where((item) => _id(item['file_id']) != current)
      .toList();
  if (parts.isEmpty) return null;
  // get_info returns ancestors in nearest-first order.
  final parent = _id(parts.first['file_id']);
  if (parent == null) throw _protocol;
  final names = parts.reversed
      .where((item) => _id(item['file_id']) != '0')
      .map((item) => _name(item['file_name']));
  return (id: parent, path: names.isEmpty ? '' : '/${names.join('/')}');
}

AccountProblem _accountProblem(SourceErrorKind kind) => switch (kind) {
  SourceErrorKind.unauthorized => AccountProblem.needsReauth,
  SourceErrorKind.forbidden => AccountProblem.denied,
  SourceErrorKind.offline => AccountProblem.offline,
  SourceErrorKind.timeout => AccountProblem.timeout,
  SourceErrorKind.cancelled => AccountProblem.cancelled,
  SourceErrorKind.unavailable => AccountProblem.unavailable,
  _ => AccountProblem.protocol,
};
