import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

typedef CloudSession = ({
  String accountId,
  String username,
  String token,
  int expiresAt,
});

typedef CloudOptions = ({bool emailEnabled, bool inviteRequired});
typedef CloudDevice = ({
  String id,
  String platform,
  int createdAt,
  int expiresAt,
  bool current,
});
typedef CloudSecurity = ({String? email, List<CloudDevice> devices});

final _emailLocal = RegExp(r"^[a-z0-9.!#$%&'*+/=?^_\x60{|}~-]+$");
final _emailLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

/// Keep input validation aligned with the account service's mail provider.
bool validCloudEmail(String input) {
  final email = input.trim().toLowerCase();
  final at = email.indexOf('@');
  if (email.length > 254 || at < 1 || at > 64) return false;
  final local = email.substring(0, at);
  final labels = email.substring(at + 1).split('.');
  return _emailLocal.hasMatch(local) &&
      !local.startsWith('.') &&
      !local.endsWith('.') &&
      !local.contains('..') &&
      labels.length >= 2 &&
      labels.every(_emailLabel.hasMatch);
}

class CloudApiException implements Exception {
  const CloudApiException(this.code);
  final String code;
}

/// Optional transport capability. A null payload acknowledges a cached copy
/// only when the server confirms the exact revision in this account session.
abstract interface class IncrementalLibraryApi implements CloudApi {
  /// Optional evidence comes from the same checkpoint as [knownRevision].
  /// [prefixLength] counts complete Base64 groups ending inside the catalog.
  Future<({int revision, String? payload, bool canPatch})> readLibrarySince(
    String token,
    int? knownRevision, {
    String? basePayload,
    int? prefixLength,
    String? prefixDigest,
  });

  /// Replace `[start, end)` in the previous Base64 text. The digest covers
  /// the entire resulting Base64 text.
  Future<void> writeLibraryPatch(
    String token,
    int revision, {
    required int start,
    required int end,
    required String replacement,
    required String digest,
  });
}

typedef LibraryPatch = ({
  int start,
  int end,
  String replacement,
  String digest,
});

/// Recheck the caller's session and privacy rules at the last synchronous
/// point before sending a snapshot, even after async encoding and connection.
Future<void> publishLibrary(
  CloudApi api,
  String token,
  int revision,
  String payload,
  void Function() guard, {
  LibraryPatch? patch,
}) async {
  guard();
  if (api is _HttpCloudApi) {
    return api._writeLibrary(
      token,
      revision,
      payload: payload,
      patch: patch,
      beforeSend: guard,
    );
  }
  if (api is IncrementalLibraryApi && patch != null) {
    return api.writeLibraryPatch(
      token,
      revision,
      start: patch.start,
      end: patch.end,
      replacement: patch.replacement,
      digest: patch.digest,
    );
  }
  return api.writeLibrary(token, revision, payload);
}

// Keep the HTTP client and bearer token on the caller's isolate. Small
// splices and revision acknowledgements don't need a background worker.
const _largeEnvelope = 128 * 1024;
Future<Uint8List> _encodeLibraryEnvelope(Map<String, Object> body) =>
    Isolate.run(() => utf8.encode(jsonEncode(body)));
Future<Object?> _decodeLibraryEnvelope(Uint8List bytes) =>
    Isolate.run(() => jsonDecode(utf8.decode(bytes)));

// An idle exchange never enters this worker. Verify both the exact cached
// prefix and the reconstructed snapshot before exposing bytes to the merger.
Future<String?> _restoreLibraryTail(
  String base,
  int length,
  String prefixDigest,
  String suffix,
  String digest,
) => Isolate.run(() {
  final payload = base.substring(0, length) + suffix;
  // Avoid backtracking over a potential 4 MiB match on the isolate stack.
  final padding = payload.endsWith('==')
      ? 2
      : payload.endsWith('=')
      ? 1
      : 0;
  if (!payload.startsWith('H4sI') ||
      RegExp(r'[^A-Za-z0-9+/=]').hasMatch(payload) ||
      payload.indexOf('=') != (padding == 0 ? -1 : payload.length - padding)) {
    return null;
  }
  final bytes = utf8.encode(payload);
  final prefix = Uint8List.sublistView(bytes, 0, length);
  if (sha256.convert(prefix).toString() != prefixDigest) return null;
  return sha256.convert(bytes).toString() == digest ? payload : null;
});

/// Dedicated transport for one account service. Locations from a response
/// can never change the destination of credentials or progress.
class CloudApi {
  factory CloudApi(Uri origin) = _HttpCloudApi;

  CloudApi._(Uri origin)
    : _base = _validateOrigin(origin),
      _client = _newClient();

  static const _unavailable = CloudApiException('unavailable');
  static const _errors = {
    'invalid',
    'invalidCredentials',
    'invalidInvite',
    'usernameTaken',
    'emailUnavailable',
    'invalidCode',
    'emailTaken',
    'invalidEmail',
    'emailRequired',
    'expired',
    'limited',
    'capacity',
    'coverCapacity',
    'libraryCapacity',
    'libraryConflict',
    'unavailable',
  };
  static const _pageSize = 500;
  static const _maxRows = 20000;
  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static final _deviceId = RegExp(r'^[0-9a-f]{32}$');
  static const _platforms = {
    'macos',
    'ios',
    'windows',
    'android',
    'linux',
    'unknown',
  };
  static final _digits = RegExp(r'^[0-9]{6}$');
  static final _user = RegExp(r'^[a-z0-9][a-z0-9_-]{2,31}$');
  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
  );

  final Uri _base;
  HttpClient? _client;
  // Capability discovery may overlap an active login or restore. A timeout
  // while probing the service must never abort a credential exchange.
  HttpClient? _optionsClient;
  bool _closed = false;
  String get origin => _base.origin;

  static Uri _validateOrigin(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        uri.userInfo.isNotEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.path != '' && uri.path != '/' ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('Expected a plain HTTPS origin');
    }
    return uri;
  }

  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 15);

  Future<CloudOptions> loadOptions() async {
    final data = await _request('options');
    if (data case {
      'emailEnabled': bool email,
      'inviteRequired': bool invite,
    } when data.length == 2) {
      return (emailEnabled: email, inviteRequired: invite);
    }
    throw _unavailable;
  }

  static String _email(String input) {
    final address = input.trim().toLowerCase();
    if (!validCloudEmail(address)) {
      throw const CloudApiException('invalidEmail');
    }
    return address;
  }

  static Map<String, String> _verification(String email, String code) {
    final digits = code.trim();
    if (!_digits.hasMatch(digits)) throw const CloudApiException('invalidCode');
    return {'email': _email(email), 'code': digits};
  }

  Future<void> requestCode(
    String purpose,
    String email, {
    String? invite,
    String? password,
    String? token,
  }) async {
    final body = {'purpose': purpose, 'email': _email(email)};
    switch (purpose) {
      case 'register':
        body['invite'] = invite?.trim() ?? '';
      case 'bind':
        if (token == null || password == null) {
          throw const CloudApiException('invalid');
        }
        body['password'] = password;
      case 'login':
      case 'reset':
        break;
      default:
        throw const CloudApiException('invalid');
    }
    await _confirm('email/code', purpose == 'bind' ? token : null, body);
  }

  Future<CloudSession> signIn(String username, String password) async {
    final isEmail = username.contains('@');
    return _session(
      await _request(
        'login',
        body: {
          'username': isEmail ? _email(username) : username,
          'password': password,
        },
      ),
      expectedUsername: isEmail ? null : username,
    );
  }

  Future<CloudSession> signInWithCode(String email, String code) async =>
      _session(await _request('email/login', body: _verification(email, code)));

  Future<CloudSession> register(
    String username,
    String password,
    String invite,
  ) async => _session(
    await _request(
      'register',
      body: {'username': username, 'password': password, 'invite': invite},
    ),
    expectedUsername: username,
  );

  Future<CloudSession> registerEmail(
    String username,
    String password,
    String invite,
    String email,
    String code,
  ) async => _session(
    await _request(
      'register',
      body: {
        'username': username,
        'password': password,
        'invite': invite.trim(),
        ..._verification(email, code),
      },
    ),
    expectedUsername: username,
  );

  Future<void> resetPassword(
    String email,
    String code,
    String password,
  ) async => _confirm('email/reset', null, {
    ..._verification(email, code),
    'password': password,
  });

  Future<void> bindEmail(
    String token,
    String email,
    String code,
    String password,
  ) async => _confirm('email/bind', token, {
    ..._verification(email, code),
    'password': password,
  });

  Future<CloudSecurity> loadSecurity(String token) async {
    final data = await _request('security', token: token);
    final email = data['email'];
    final rows = data['devices'];
    if (data.length != 2 ||
        !data.containsKey('email') ||
        email != null &&
            (email is! String ||
                email != email.trim().toLowerCase() ||
                !validCloudEmail(email)) ||
        rows is! List ||
        rows.isEmpty ||
        rows.length > 12) {
      throw _unavailable;
    }
    final devices = <CloudDevice>[];
    final ids = <String>{};
    for (final row in rows) {
      if (row
          case {
            'id': String id,
            'platform': String platform,
            'createdAt': int createdAt,
            'expiresAt': int expiresAt,
            'current': bool current,
          }
          when row.length == 5 &&
              _deviceId.hasMatch(id) &&
              ids.add(id) &&
              _platforms.contains(platform) &&
              createdAt > 0 &&
              expiresAt > createdAt &&
              expiresAt <= 8640000000000000) {
        devices.add((
          id: id,
          platform: platform,
          createdAt: createdAt,
          expiresAt: expiresAt,
          current: current,
        ));
      } else {
        throw _unavailable;
      }
    }
    if (devices.where((device) => device.current).length != 1) {
      throw _unavailable;
    }
    return (
      email: email as String?,
      devices: List<CloudDevice>.unmodifiable(devices),
    );
  }

  Future<void> revokeDevice(String token, String id) async {
    if (!_deviceId.hasMatch(id)) throw const CloudApiException('invalid');
    await _confirm('devices/revoke', token, {'id': id});
  }

  Future<CloudSession> restore(String token) async =>
      _session(await _request('session', token: token), savedToken: token);

  CloudSession _session(
    Map<String, Object?> data, {
    String? savedToken,
    String? expectedUsername,
  }) {
    final token = savedToken ?? data['token'];
    if (data
        case {
          'accountId': final String id,
          'username': final String name,
          'expiresAt': final int expiry,
        }
        when data.length == (savedToken == null ? 4 : 3) &&
            _uuid.hasMatch(id) &&
            _user.hasMatch(name) &&
            (expectedUsername == null ||
                name == expectedUsername.toLowerCase()) &&
            token is String &&
            _hex.hasMatch(token) &&
            expiry > 0 &&
            expiry <= 8640000000000000) {
      if (expiry <= DateTime.now().millisecondsSinceEpoch) {
        throw const CloudApiException('expired');
      }
      return (accountId: id, username: name, token: token, expiresAt: expiry);
    }
    throw _unavailable;
  }

  Future<void> signOut(String token) => _confirm('logout', token, const {});

  Future<void> deleteAccount(String token, String password) =>
      _confirm('delete', token, {'password': password});

  Future<void> _confirm(
    String path,
    String? token,
    Map<String, Object> body,
  ) async {
    final result = await _request(path, token: token, body: body);
    if (result.length != 1 || result['ok'] != true) throw _unavailable;
  }

  static bool _validRow(Map<String, Object?> row) => switch (row) {
    {
      'id': String id,
      'page': int page,
      'completed': bool _,
      'updated': int updated,
    } =>
      row.length == 4 &&
          _hex.hasMatch(id) &&
          page >= 0 &&
          page < 10000000 &&
          updated > 0 &&
          updated <= 9007199254740991,
    _ => false,
  };

  Future<List<Map<String, Object?>>> readProgress(
    String token, {
    bool Function()? shouldPause,
  }) async {
    final rows = <Map<String, Object?>>[];
    String? after;
    while (true) {
      // Never return an incomplete snapshot. Resuming starts at page one.
      if (shouldPause?.call() == true) throw const CloudApiException('paused');
      final data = await _request('progress', token: token, after: after);
      final batch = data['rows'];
      if (data.length != 2 ||
          !data.containsKey('next') ||
          batch is! List ||
          batch.length > _pageSize) {
        throw _unavailable;
      }
      for (final row in batch) {
        if (row is! Map<String, Object?> || !_validRow(row)) throw _unavailable;
        final id = row['id'] as String;
        if (after != null && id.compareTo(after) <= 0) throw _unavailable;
        rows.add(row);
        after = id;
      }
      // The worker returns a full, ordered page whenever there is a cursor.
      // This bounds one sync to at most 40 requests, even on bad responses.
      if (data['next'] == null) return rows;
      if (batch.length != _pageSize || data['next'] != after) {
        throw _unavailable;
      }
      if (rows.length >= _maxRows) throw const CloudApiException('capacity');
    }
  }

  Future<void> writeProgress(
    String token,
    List<Map<String, Object>> rows,
  ) async {
    final ids = <String>{};
    if (rows.length > _pageSize ||
        rows.any((row) => !_validRow(row) || !ids.add(row['id'] as String))) {
      throw const CloudApiException('invalid');
    }
    final result = await _request(
      'progress',
      token: token,
      body: {'rows': rows},
    );
    final changed = result['changed'];
    if (result.length != 1 ||
        changed is! int ||
        changed < 0 ||
        changed > ids.length) {
      throw _unavailable;
    }
  }

  Future<({int revision, String payload})> readLibrary(String token) async {
    final data = await _request('library', token: token);
    return _librarySnapshot(data);
  }

  static ({int revision, String payload}) _librarySnapshot(
    Map<String, Object?> data,
  ) {
    if (data
        case {'revision': final int revision, 'payload': final String payload}
        when data.length == 2 &&
            revision >= 0 &&
            revision <= _maxRevision &&
            payload.length <= _maxPayload &&
            (revision == 0) == payload.isEmpty) {
      return (revision: revision, payload: payload);
    }
    throw _unavailable;
  }

  Future<({Set<String> stored, int used})> reconcileCovers(
    String token,
    int revision,
    Set<String> keep,
  ) async {
    final result = await _request(
      'covers',
      token: token,
      body: {'revision': revision, 'keep': keep.toList()},
    );
    final rows = result['stored'];
    if (rows is! List || !rows.every(keep.contains)) throw _unavailable;
    final used = result['used'];
    if (used is! int || used < 0 || used > 24 * 1048576) throw _unavailable;
    return (stored: rows.cast<String>().toSet(), used: used);
  }

  Future<Uint8List?> exchangeCover(
    String token,
    int revision,
    String digest, {
    Uint8List? upload,
  }) async {
    final result = await _request(
      'covers',
      token: token,
      body: {
        'revision': revision,
        'digest': digest,
        if (upload != null) 'image': base64Encode(upload),
      },
    );
    if (upload != null) {
      if (result['ok'] != true) throw _unavailable;
      return null;
    }
    final image = result['image'];
    if (image == null) return null;
    if (image is! String || image.length > 1398104) throw _unavailable;
    return base64Decode(image);
  }

  Future<void> writeLibrary(String token, int revision, String payload) =>
      _writeLibrary(token, revision, payload: payload);

  static const _maxPayload = 4194304;
  static const _maxRevision = 9007199254740991;

  Future<void> _writeLibrary(
    String token,
    int revision, {
    String? payload,
    LibraryPatch? patch,
    void Function()? beforeSend,
  }) async {
    if (revision < 0 || revision >= _maxRevision) {
      throw const CloudApiException('invalid');
    }
    if (payload != null && payload.length > _maxPayload) {
      throw const CloudApiException('libraryCapacity');
    }
    if (patch != null &&
        (revision == 0 ||
            patch.start < 0 ||
            patch.start > patch.end ||
            patch.end > _maxPayload ||
            patch.replacement.length > _maxPayload ||
            !_hex.hasMatch(patch.digest))) {
      throw const CloudApiException('invalid');
    }
    final data = await _request(
      'library',
      token: token,
      beforeSend: beforeSend,
      body: {
        'revision': revision,
        if (patch == null)
          'payload': payload!
        else ...{
          'patch': _HttpCloudApi._patch,
          'start': patch.start,
          'end': patch.end,
          'replacement': patch.replacement,
          'digest': patch.digest,
        },
      },
    );
    if (data.length != 1 ||
        data['revision'] is! int ||
        data['revision'] != revision + 1) {
      throw _unavailable;
    }
  }

  Future<Map<String, Object?>> _request(
    String path, {
    String? token,
    String? after,
    String? libraryOffer,
    String? libraryPrefix,
    Map<String, Object>? body,
    void Function()? beforeSend,
  }) async {
    if (_closed) throw _unavailable;
    if (token != null && !_hex.hasMatch(token)) {
      throw const CloudApiException('expired');
    }
    final uri = _base.replace(
      path: '/v1/$path',
      queryParameters: after == null ? null : {'after': after},
    );
    final client = path == 'options'
        ? (_optionsClient ??= _newClient())
        : (_client ??= _newClient());
    try {
      // Mutable progress batches must be serialized synchronously. Library
      // writes use a detached envelope containing only strings and integers.
      final text = body?['payload'] ?? body?['replacement'];
      final payload = body == null
          ? null
          : path == 'library' && text is String && text.length > _largeEnvelope
          ? await _encodeLibraryEnvelope(body)
          : utf8.encode(jsonEncode(body));
      if (_closed) throw _unavailable;
      if (payload != null &&
          payload.length >
              (path == 'library' || path == 'covers'
                  ? 4194432
                  : path == 'progress'
                  ? 96 * 1024
                  : 2048)) {
        throw const CloudApiException('invalid');
      }
      final progressPage = path == 'progress' && body == null;
      return await _exchange(
        client,
        uri,
        token,
        payload,
        path == 'library' || path == 'covers'
            ? 4194432
            : progressPage
            ? 96 * 1024
            : 4096,
        libraryOffer: libraryOffer,
        libraryPrefix: libraryPrefix,
        beforeSend: beforeSend,
      ).timeout(const Duration(seconds: 20));
    } on CloudApiException {
      rethrow;
    } catch (_) {
      // Abort outstanding IO on timeout. Never propagate a URL, server body,
      // credentials or lower-level exception text to the account controller.
      if (identical(client, _client)) {
        _client = null;
        client.close(force: true);
      } else if (identical(client, _optionsClient)) {
        _optionsClient = null;
        client.close(force: true);
      }
      throw _unavailable;
    }
  }

  Future<Map<String, Object?>> _exchange(
    HttpClient client,
    Uri uri,
    String? token,
    List<int>? payload,
    int limit, {
    String? libraryOffer,
    String? libraryPrefix,
    void Function()? beforeSend,
  }) async {
    final request = await client.openUrl(payload == null ? 'GET' : 'POST', uri);
    try {
      if (_closed ||
          !identical(client, _client) && !identical(client, _optionsClient)) {
        throw _unavailable;
      }
      beforeSend?.call();
    } catch (_) {
      // abort() completes done with an error, but this request will never
      // be closed or awaited. Preserve the original privacy/session error.
      request.done.ignore();
      request.abort();
      rethrow;
    }
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (libraryOffer != null) {
      request.headers.set('X-Manjian-Library', libraryOffer);
    }
    if (libraryPrefix != null) {
      request.headers.set('X-Manjian-Library-Prefix', libraryPrefix);
    }
    if (const {
      '/v1/login',
      '/v1/register',
      '/v1/email/login',
    }.contains(uri.path)) {
      final platform = Platform.operatingSystem;
      request.headers.set(
        'X-Manjian-Platform',
        _platforms.contains(platform) ? platform : 'unknown',
      );
    }
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (payload != null) {
      request.headers.contentType = ContentType.json;
      request.contentLength = payload.length;
      request.add(payload);
    }
    final response = await request.close();
    final status = response.statusCode;
    if (_closed ||
        status >= 300 && status < 400 ||
        response.contentLength > limit) {
      await response.listen(null).cancel();
      throw _unavailable;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (_closed || bytes.length + chunk.length > limit) throw _unavailable;
      bytes.add(chunk);
    }
    final data = uri.path == '/v1/library' && bytes.length > _largeEnvelope
        ? await _decodeLibraryEnvelope(bytes.takeBytes())
        : jsonDecode(utf8.decode(bytes.takeBytes()));
    if (_closed || data is! Map<String, Object?>) throw _unavailable;
    if (status < 200 || status >= 300) {
      final code = data['error'];
      if (code is String && _errors.contains(code)) {
        throw CloudApiException(code);
      }
      throw _unavailable;
    }
    return data;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _client?.close(force: true);
    _client = null;
    _optionsClient?.close(force: true);
    _optionsClient = null;
  }
}

final class _HttpCloudApi extends CloudApi implements IncrementalLibraryApi {
  _HttpCloudApi(super.origin) : super._();
  static const _patch = 'splice-v1';

  @override
  Future<({int revision, String? payload, bool canPatch})> readLibrarySince(
    String token,
    int? knownRevision, {
    String? basePayload,
    int? prefixLength,
    String? prefixDigest,
  }) async {
    if (knownRevision != null &&
        (knownRevision < 0 || knownRevision > CloudApi._maxRevision)) {
      throw const CloudApiException('invalid');
    }
    // Keep the prefix offer separate so servers supporting only uploads
    // still recognize the original revision negotiation.
    final offerPrefix =
        knownRevision != null &&
        knownRevision > 0 &&
        basePayload != null &&
        basePayload.length <= CloudApi._maxPayload &&
        prefixLength != null &&
        prefixLength > 192 &&
        prefixLength % 4 == 0 &&
        prefixLength < basePayload.length &&
        prefixDigest != null &&
        CloudApi._hex.hasMatch(prefixDigest);
    final data = await _request(
      'library',
      token: token,
      libraryOffer: knownRevision == null ? _patch : '$_patch/$knownRevision',
      libraryPrefix: offerPrefix ? '$prefixLength/$prefixDigest' : null,
    );
    // Older servers ignore the request header. Their normal two-field
    // response is usable, but cannot authorize an incremental write.
    final canPatch = data.containsKey('patch');
    if (canPatch && data.remove('patch') != _patch) throw CloudApi._unavailable;
    if (data case {'revision': final int revision, 'payload': null}
        when data.length == 2 &&
            canPatch &&
            revision > 0 &&
            revision == knownRevision) {
      return (revision: revision, payload: null, canPatch: true);
    }
    if (data
        case {
          'revision': final int revision,
          'prefixLength': final int length,
          'suffix': final String suffix,
          'digest': final String digest,
        }
        when data.length == 4 &&
            canPatch &&
            offerPrefix &&
            revision > knownRevision &&
            revision <= CloudApi._maxRevision &&
            length == prefixLength &&
            suffix.isNotEmpty &&
            suffix.length % 4 == 0 &&
            length + suffix.length <= CloudApi._maxPayload &&
            CloudApi._hex.hasMatch(digest)) {
      final payload = await _restoreLibraryTail(
        basePayload,
        length,
        prefixDigest,
        suffix,
        digest,
      );
      if (_closed || payload == null) throw CloudApi._unavailable;
      return (revision: revision, payload: payload, canPatch: true);
    }
    final snapshot = CloudApi._librarySnapshot(data);
    return (
      revision: snapshot.revision,
      payload: snapshot.payload,
      canPatch: canPatch,
    );
  }

  @override
  Future<void> writeLibraryPatch(
    String token,
    int revision, {
    required int start,
    required int end,
    required String replacement,
    required String digest,
  }) => _writeLibrary(
    token,
    revision,
    patch: (start: start, end: end, replacement: replacement, digest: digest),
  );
}
