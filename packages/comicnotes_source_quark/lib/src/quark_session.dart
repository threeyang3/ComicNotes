part of '../comicnotes_source_quark.dart';

/// In-memory, scoped cookie jar for a single account. Persist [snapshot] only
/// in the platform credential store.
final class QuarkSession {
  QuarkSession._(this._cookies, this._onCookieChanged);

  factory QuarkSession.fromCookieHeader(
    String cookie, {
    Future<void> Function(String snapshot)? onCookieChanged,
  }) {
    if (cookie.contains('\n') || cookie.contains('\r')) {
      throw const AccountException(AccountProblem.corrupt);
    }
    var header = cookie.trim();
    if (header.toLowerCase().startsWith('cookie:')) {
      header = header.substring(7).trim();
    }
    final pairs = <String, String>{};
    for (final part in header.split(';')) {
      final pair = part.trim();
      if (pair.isEmpty) continue;
      final delimiter = pair.indexOf('=');
      if (delimiter < 1) {
        throw const AccountException(AccountProblem.corrupt);
      }
      final name = pair.substring(0, delimiter);
      final value = pair.substring(delimiter + 1);
      if (!_QuarkCookie.validPair(name, value) || pairs.containsKey(name)) {
        throw const AccountException(AccountProblem.corrupt);
      }
      pairs[name] = value;
    }
    if (pairs.isEmpty) throw const AccountException(AccountProblem.missing);
    // Pasted headers have no domain metadata. This debug entry point grants
    // access to the two fixed account/drive origins, never to download hosts.
    return QuarkSession._([
      for (final entry in pairs.entries)
        for (final host in [_panHost, _driveHost])
          _QuarkCookie(
            entry.key,
            entry.value,
            host,
            '/',
            true,
            null,
            manual: true,
          ),
    ], onCookieChanged);
  }

  factory QuarkSession.fromCookies(
    List<Map<String, Object?>> cookies, {
    Future<void> Function(String snapshot)? onCookieChanged,
  }) {
    final parsed = <(String, String, String), _QuarkCookie>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in cookies) {
      final cookie = _QuarkCookie.fromMap(row);
      if (cookie != null && !cookie.expired(now)) parsed[cookie.key] = cookie;
    }
    if (parsed.isEmpty) {
      throw const AccountException(AccountProblem.missing);
    }
    return QuarkSession._(parsed.values.toList(), onCookieChanged);
  }

  factory QuarkSession.restore(
    String snapshot, {
    Future<void> Function(String snapshot)? onCookieChanged,
  }) {
    try {
      final decoded = jsonDecode(snapshot) as Map<String, dynamic>;
      if (decoded['version'] != 1) throw const FormatException();
      return QuarkSession.fromCookies(
        (decoded['cookies'] as List).cast<Map<String, Object?>>(),
        onCookieChanged: onCookieChanged,
      );
    } on AccountException {
      rethrow;
    } catch (_) {
      throw const AccountException(AccountProblem.corrupt);
    }
  }

  final List<_QuarkCookie> _cookies;
  final Future<void> Function(String snapshot)? _onCookieChanged;
  final _commits = CommitQueue();
  bool _closed = false;

  String get snapshot {
    if (_closed) throw _disconnected;
    final now = DateTime.now().millisecondsSinceEpoch;
    return jsonEncode({
      'version': 1,
      'cookies': [
        for (final cookie in _cookies)
          if (!cookie.expired(now)) cookie.toMap(),
      ],
    });
  }

  String? _header(Uri uri) {
    if (_closed) throw _disconnected;
    final now = DateTime.now().millisecondsSinceEpoch;
    final matching = [
      for (final cookie in _cookies)
        if (!cookie.expired(now) && cookie.matches(uri)) cookie,
    ]..sort((a, b) => b.path.length.compareTo(a.path.length));
    return matching.isEmpty
        ? null
        : matching.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
  }

  Future<void> _receive(Uri uri, List<String> values) async {
    if (_closed) throw _disconnected;
    if (values.isEmpty) return;
    await _commits.run(() async {
      if (_closed) throw _disconnected;
      final now = DateTime.now().millisecondsSinceEpoch;
      var changed = false;
      for (final value in values) {
        final next = _QuarkCookie.fromResponse(uri, value, now);
        if (next == null) continue;
        final previousCount = _cookies.length;
        // Once the server supplies scope, retire synthetic copies that would
        // otherwise shadow the rotated value on an explicitly covered host.
        _cookies.removeWhere(
          (cookie) =>
              cookie.manual &&
              cookie.name == next.name &&
              cookie.path == next.path &&
              next.matches(Uri.https(cookie.domain, cookie.path)),
        );
        changed |= _cookies.length != previousCount;
        final existing = _cookies.indexWhere(
          (cookie) => cookie.key == next.key,
        );
        if (next.expired(now)) {
          if (existing >= 0) {
            _cookies.removeAt(existing);
            changed = true;
          }
        } else if (existing < 0) {
          _cookies.add(next);
          changed = true;
        } else if (!_cookies[existing].sameValue(next)) {
          _cookies[existing] = next;
          changed = true;
        }
      }
      if (changed) await _onCookieChanged?.call(snapshot);
    });
  }

  void _close() {
    _closed = true;
    _cookies.clear();
  }

  @override
  String toString() => 'QuarkSession(redacted)';
}

final class _QuarkCookie {
  const _QuarkCookie(
    this.name,
    this.value,
    this.domain,
    this.path,
    this.secure,
    this.expiresAt, {
    this.manual = false,
  });

  static _QuarkCookie? fromMap(Map<String, Object?> fields) {
    final name = fields['name'];
    final value = fields['value'];
    final domain = fields['domain'];
    final path = fields['path'];
    final secure = fields['secure'];
    final expiresAt = fields['expiresAt'];
    if (name is! String ||
        value is! String ||
        domain is! String ||
        path is! String ||
        secure is! bool ||
        (expiresAt != null && expiresAt is! int) ||
        !validPair(name, value) ||
        !path.startsWith('/') ||
        QuarkLocator._controls.hasMatch(path) ||
        !_quarkDomain(_plainDomain(domain.toLowerCase()))) {
      return null;
    }
    return _QuarkCookie(
      name,
      value,
      domain.toLowerCase(),
      path,
      secure,
      expiresAt as int?,
      manual: fields['manual'] == true,
    );
  }

  static _QuarkCookie? fromResponse(Uri origin, String header, int now) {
    Cookie parsed;
    try {
      parsed = Cookie.fromSetCookieValue(header);
    } on FormatException {
      return null;
    }
    if (!validPair(parsed.name, parsed.value)) return null;
    final providedDomain = parsed.domain?.toLowerCase();
    final scopedDomain = providedDomain == null
        ? origin.host
        : _plainDomain(providedDomain);
    if (!_quarkDomain(scopedDomain) ||
        !_domainMatches(scopedDomain, origin.host)) {
      return null;
    }
    final path = parsed.path;
    final separator = origin.path.lastIndexOf('/');
    return _QuarkCookie(
      parsed.name,
      parsed.value,
      providedDomain == null ? scopedDomain : '.$scopedDomain',
      path != null && path.startsWith('/')
          ? path
          : separator <= 0
          ? '/'
          : origin.path.substring(0, separator),
      parsed.secure,
      switch (parsed.maxAge) {
        final int age when age <= 0 => 0,
        final int age => now + age * 1000,
        _ => parsed.expires?.millisecondsSinceEpoch,
      },
    );
  }

  final String name;
  final String value;
  final String domain;
  final String path;
  final bool secure;
  final int? expiresAt;
  final bool manual;

  bool sameValue(_QuarkCookie other) =>
      value == other.value &&
      domain == other.domain &&
      secure == other.secure &&
      expiresAt == other.expiresAt &&
      manual == other.manual;

  (String, String, String) get key => (name, _plainDomain(domain), path);

  bool expired(int now) => expiresAt != null && expiresAt! <= now;

  bool matches(Uri uri) {
    if (secure && uri.scheme != 'https') return false;
    if (domain.startsWith('.')
        ? !_domainMatches(_plainDomain(domain), uri.host)
        : domain != uri.host) {
      return false;
    }
    return uri.path == path ||
        (uri.path.startsWith(path) &&
            (path.endsWith('/') || uri.path[path.length] == '/'));
  }

  Map<String, Object?> toMap() => {
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    'secure': secure,
    'expiresAt': expiresAt,
    if (manual) 'manual': true,
  };

  static final _cookieName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
  static final _cookieValue = RegExp(r'^[\x21-\x2B\x2D-\x3A\x3C-\x7E]*$');
  static bool validPair(String name, String value) =>
      _cookieName.hasMatch(name) && _cookieValue.hasMatch(value);

  static String _plainDomain(String domain) =>
      domain.startsWith('.') ? domain.substring(1) : domain;

  static bool _domainMatches(String domain, String host) =>
      host == domain || host.endsWith('.$domain');

  static bool _quarkDomain(String host) => _domainMatches('quark.cn', host);
}
