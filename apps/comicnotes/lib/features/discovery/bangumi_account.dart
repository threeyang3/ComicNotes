import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class BangumiProfile {
  const BangumiProfile({
    required this.id,
    required this.username,
    required this.nickname,
  });

  final int id;
  final String username, nickname;
}

class BangumiCollection {
  BangumiCollection._(Map<String, dynamic> data)
    : tags = List.unmodifiable({
        for (final tag in (data['tags'] as List? ?? []).whereType<String>())
          if (tag.trim().isNotEmpty) tag.trim(),
      }),
      volumes = _count(data['vol_status']),
      chapters = _count(data['ep_status']),
      hasRating = data.containsKey('rate'),
      rating = switch (data['rate']) {
        final int rate when rate >= 1 && rate <= 10 => rate,
        _ => null,
      },
      hasComment = data.containsKey('comment'),
      comment = data['comment'] is String ? data['comment'] as String : null,
      statusType = data['type'] is int ? data['type'] as int : null,
      statusLabel = switch (data['type']) {
        1 => tr('想读'),
        2 => tr('已读'),
        3 => tr('在读'),
        4 => tr('搁置'),
        5 => tr('弃读'),
        _ => null,
      };

  final List<String> tags;
  final int? volumes, chapters;
  final int? rating;
  final bool hasRating, hasComment;
  final String? comment;
  final int? statusType;
  final String? statusLabel;
  bool get isReading => statusType == 3;

  static int? _count(Object? value) =>
      value is int && value >= 0 ? value : null;
}

class BangumiAccountException implements Exception {
  const BangumiAccountException(this.message) : _unauthorized = false;
  BangumiAccountException._expired()
    : message = tr('Bangumi 访问令牌无效或已过期，请重新连接。'),
      _unauthorized = true;

  final String message;
  final bool _unauthorized;

  @override
  String toString() => message;
}

/// Read-only access to the connected user's Bangumi collection. Private data
/// is cached only in the current session, separately from public metadata.
class BangumiAccount extends ChangeNotifier {
  BangumiAccount({required CredentialStore credentials, Uri? apiBase})
    : _credentials = credentials,
      _apiBase = _trustedOrigin(apiBase);

  static const _reference = 'comicnotes/bangumi/personal';
  static const _profileId = 'bangumi-personal-access-token';
  static const _timeout = Duration(seconds: 15);
  static BangumiAccountException get _invalidResponse =>
      BangumiAccountException(tr('Bangumi 返回的账号资料无法读取。'));
  static final _bearer = RegExp(r'^[A-Za-z0-9._~+/\-]+=*$');

  final CredentialStore _credentials;
  final Uri _apiBase;
  final _client = HttpClient()..connectionTimeout = _timeout;
  _BangumiSession? _session;
  bool _busy = false;
  bool _disposed = false;
  bool _hasSavedCredentials = false;
  String? _restoreError;

  BangumiProfile? get profile => _session?.profile;
  bool get busy => _busy;
  bool get hasSavedCredentials => _hasSavedCredentials;
  String? get restoreError => _restoreError;

  BangumiCollection? cachedCollection(int subjectId) =>
      _session?.collections[subjectId];

  static Uri _trustedOrigin(Uri? input) {
    if (input == null) return Uri.https('api.bgm.tv');
    // Local HTTP is available for fixture servers, never for a user-supplied
    // service URL. The production constructor uses the fixed HTTPS origin.
    if (input.scheme == 'http' && input.host == '127.0.0.1') {
      return Uri(scheme: 'http', host: input.host, port: input.port);
    }
    throw ArgumentError('Bangumi account API origin is not trusted');
  }

  Future<void> restore() async {
    if (_busy || _disposed || _session != null) return;
    await _mutate(() async {
      _restoreError = null;
      try {
        final saved = await _keychain(
          () => _credentials.read(_reference),
          tr('无法读取 Bangumi 登录信息。'),
        );
        if (_disposed) return;
        _hasSavedCredentials = saved != null;
        if (saved == null) return;
        if (saved.authProfileId != _profileId) {
          throw BangumiAccountException(tr('Bangumi 登录信息无法读取，请重新连接。'));
        }
        final token = _validateToken(saved.accessToken);
        final current = await _identify(token);
        if (saved.accountId != '${current.id}') {
          throw BangumiAccountException(tr('Bangumi 账号与保存的登录信息不一致，请重新连接。'));
        }
        if (!_disposed) _session = _BangumiSession(current, token);
      } on BangumiAccountException catch (error) {
        if (!_disposed) _restoreError = error.message;
      }
    });
  }

  Future<void> signIn(String accessToken) => _mutate(() async {
    final token = _validateToken(accessToken);
    final current = await _identify(token);
    if (_disposed) return;
    await _keychain(
      () => _credentials.write(
        _reference,
        CredentialBundle(
          accessToken: token,
          // The shared Keychain envelope requires a refresh field and an
          // expiration. Personal tokens have no refresh flow, so neither
          // placeholder is used for authorization or renewal.
          refreshToken: 'unused',
          receivedAt: DateTime.now().toUtc(),
          expiresAt: DateTime.utc(9999),
          scope: '',
          accountId: '${current.id}',
          authProfileId: _profileId,
          revision: 1,
        ),
      ),
      tr('无法保存 Bangumi 登录信息。'),
    );
    if (_disposed) return;
    _hasSavedCredentials = true;
    _restoreError = null;
    _session = _BangumiSession(current, token);
  });

  Future<void> signOut() => _mutate(() async {
    await _keychain(
      () => _credentials.delete(_reference),
      tr('无法移除 Bangumi 登录信息。'),
    );
    _session = null;
    _hasSavedCredentials = false;
    _restoreError = null;
  });

  Future<void> _mutate(Future<void> Function() action) async {
    if (_disposed) return;
    if (_busy) throw BangumiAccountException(tr('Bangumi 账号操作正在进行。'));
    _busy = true;
    notifyListeners();
    try {
      await action();
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<T> _keychain<T>(Future<T> Function() action, String failure) async {
    try {
      return await action();
    } on AccountException catch (error) {
      throw BangumiAccountException(switch (error.problem) {
        AccountProblem.locked => tr('系统钥匙串已锁定，请解锁后重试。'),
        AccountProblem.denied => tr('系统钥匙串未允许访问 Bangumi 登录信息。'),
        _ => trf('{failure} 请检查系统钥匙串后重试。', {'failure': failure}),
      });
    }
  }

  static String _validateToken(String input) {
    final token = input.trim();
    if (token.length > 4096 || !_bearer.hasMatch(token)) {
      throw BangumiAccountException(tr('请输入 Bangumi 个人访问令牌。'));
    }
    return token;
  }

  Future<BangumiProfile> _identify(String token) async {
    final data = await _get(['v0', 'me'], token);
    final id = data?['id'];
    final username = data?['username'];
    final nickname = data?['nickname'];
    if (id is! int || id <= 0 || username == '.' || username == '..') {
      throw _invalidResponse;
    }
    // Bangumi accepts the numeric ID until the user sets a username.
    final handle = username is String && username.trim().isNotEmpty
        ? username
        : '$id';
    return BangumiProfile(
      id: id,
      username: handle,
      nickname: nickname is String && nickname.trim().isNotEmpty
          ? nickname
          : handle,
    );
  }

  Future<BangumiCollection?> collection(
    int subjectId, {
    bool refresh = false,
  }) async {
    final session = _session;
    if (session == null || _disposed) return null;
    if (subjectId <= 0) {
      throw BangumiAccountException(tr('Bangumi 条目 ID 无效。'));
    }
    final cached = session.collections[subjectId];
    if (!refresh && cached != null) return cached;
    final pending = session.pending[subjectId];
    if (pending != null) return pending;
    final request = session.pending[subjectId] = _loadCollection(
      session,
      subjectId,
    );
    try {
      return await request;
    } finally {
      session.pending.remove(subjectId);
    }
  }

  Future<BangumiCollection?> _loadCollection(
    _BangumiSession session,
    int subjectId,
  ) async {
    try {
      final data = await _get(
        ['v0', 'users', session.profile.username, 'collections', '$subjectId'],
        session.token,
        missingIsEmpty: true,
      );
      if (_session != session) return null;
      if (data != null &&
          (data['subject_id'] != subjectId ||
              (data['tags'] != null && data['tags'] is! List) ||
              (data['comment'] != null && data['comment'] is! String) ||
              (data['rate'] != null &&
                  (data['rate'] is! int ||
                      (data['rate'] as int) < 0 ||
                      (data['rate'] as int) > 10)))) {
        throw _invalidResponse;
      }
      final previous = session.collections[subjectId];
      final collection = data == null ? null : BangumiCollection._(data);
      if (collection == null) {
        // Reopening the details can pick up a newly added collection.
        session.collections.remove(subjectId);
      } else {
        session.collections[subjectId] = collection;
      }
      if (collection?.rating != previous?.rating ||
          !listEquals(
            collection?.tags ?? const <String>[],
            previous?.tags ?? const <String>[],
          )) {
        notifyListeners();
      }
      return collection;
    } on BangumiAccountException catch (error) {
      if (_session != session) return null;
      if (error._unauthorized) {
        _session = null;
        _restoreError = error.message;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> _get(
    List<String> path,
    String token, {
    bool missingIsEmpty = false,
  }) async {
    try {
      final request = await _client
          .getUrl(_apiBase.replace(pathSegments: path))
          .timeout(_timeout);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'threeyang3/Manjian/1.0.0 (https://github.com/threeyang3/ComicNotes)',
      );
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close().timeout(_timeout);
      final status = response.statusCode;
      if (status != HttpStatus.ok) {
        await response.listen((_) {}).cancel();
        if (missingIsEmpty && status == HttpStatus.notFound) return null;
        if (status == HttpStatus.unauthorized ||
            status == HttpStatus.forbidden) {
          throw BangumiAccountException._expired();
        }
        if (status == HttpStatus.tooManyRequests) {
          throw BangumiAccountException(tr('Bangumi 请求过于频繁，请稍后重试。'));
        }
        throw BangumiAccountException(
          trf('Bangumi 账号资料暂不可用（{status}）。', {'status': status}),
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(_timeout)) {
        if (bytes.length + chunk.length > 256 * 1024) throw _invalidResponse;
        bytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) throw _invalidResponse;
      return data;
    } on FormatException {
      throw _invalidResponse;
    } on TimeoutException {
      throw BangumiAccountException(tr('Bangumi 连接超时，请稍后重试。'));
    } on IOException {
      throw BangumiAccountException(tr('无法连接 Bangumi，请检查网络后重试。'));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _session = null;
    _client.close(force: true);
    super.dispose();
  }
}

class _BangumiSession {
  _BangumiSession(this.profile, this.token);

  final BangumiProfile profile;
  final String token;
  final collections = <int, BangumiCollection>{};
  final pending = <int, Future<BangumiCollection?>>{};
}
