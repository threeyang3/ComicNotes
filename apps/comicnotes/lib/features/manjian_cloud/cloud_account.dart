import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../platform/keychain_credential_store.dart';
import '../privacy/private_library_store.dart';
import 'cloud_api.dart';
import 'cloud_library.dart';
import 'cloud_progress.dart';
import 'cloud_sync_report.dart';

export 'cloud_sync_report.dart';

export 'cloud_api.dart' show CloudDevice, validCloudEmail;

/// An optional account, independent of drive credentials, library backups and
/// the user's other sync targets. Signing in alone never publishes progress.
class CloudAccount extends ChangeNotifier {
  CloudAccount({
    required CloudApi api,
    required CloudProgressStore progress,
    KeychainCredentialStore credentials = const KeychainCredentialStore(),
  }) : _api = api,
       _progress = progress,
       _credentials = credentials;

  static CloudAccount? configured({
    required SqliteLibraryCatalog catalog,
    required PrivateLibraryStore privacy,
  }) {
    const endpoint = String.fromEnvironment(
      'MANJIAN_ACCOUNT_ORIGIN',
      defaultValue: 'https://manjian-account.threeyang9.workers.dev',
    );
    if (endpoint.isEmpty) return null;
    try {
      return CloudAccount(
        api: CloudApi(Uri.parse(endpoint)),
        progress: CloudProgressStore(catalog: catalog, privacy: privacy),
      );
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  final CloudApi _api;
  final CloudProgressStore _progress;
  final KeychainCredentialStore _credentials;
  // A build pointed at another service cannot recover a previous host's token.
  late final String _reference =
      'comicnotes/manjian/v1/${sha256.convert(utf8.encode(_api.origin))}';
  CloudSession? _session;
  CloudSecurity? _security;
  // The OPDS scope includes configured server addresses. A saved opt-in
  // from an older release covered fewer records and cannot publish them.
  static const _libraryConsentVersion = 3;
  static const _defaultOptions = (emailEnabled: false, inviteRequired: true);
  CloudOptions _options = _defaultOptions;
  Future<void>? _loadingOptions;
  String? _pendingToken;
  bool _restorePending = false;
  bool _disposed = false, _busy = false, _paused = false, _auto = false;
  String? _error;
  DateTime? _lastSync;
  CloudSyncReport? _syncReport;
  CloudSyncReport? get syncReport => _syncReport;
  int _revision = 0;
  Timer? _wake;
  String? _retryRestoreToken;
  bool _dirty = false, _due = false, _limited = false;
  int _retrySeconds = 0;

  bool get signedIn => _session != null;
  String get origin => _api.origin;
  String? get sessionToken => _session?.token;
  bool get canRetryRestore => _restorePending && !signedIn;
  bool get busy => _busy;
  bool get autoSync => _auto;
  bool get autoLibrary => _autoLibrary;
  bool get needsLibraryConsent => _needsLibraryConsent;
  bool _needsLibraryConsent = false;
  bool _autoLibrary = false, _libraryDirty = false, _mergingLibrary = false;
  Timer? _libraryWake;
  String? _settingsDigest;
  DateTime? _lastLibrarySync;
  DateTime? get lastLibrarySync => _lastLibrarySync;
  String? get libraryUsage {
    final store = library;
    if (!signedIn || store == null || store.snapshotBytes == 0) return null;
    return trf('最近合并用量 · 资料 {data} / 3 MiB，封面 {covers} / 24 MiB', {
      'data': (store.snapshotBytes / 1048576).toStringAsFixed(3),
      'covers': (store.coverBytes / 1048576).toStringAsFixed(2),
    });
  }

  String? get username => _session?.username;
  bool get emailEnabled => _options.emailEnabled;
  bool get inviteRequired => _options.inviteRequired;
  String? get email => _security?.email;
  List<CloudDevice> get devices => _security?.devices ?? const [];
  String? get error => _error;
  DateTime? get lastSync => _lastSync;
  int get revision => _revision;

  // Only the account panel requests service options. Older servers and
  // offline sessions keep the original username and invitation flow.
  Future<void> loadOptions() => _loadingOptions ??= _refreshOptions()
      .whenComplete(() => _loadingOptions = null);

  Future<void> _refreshOptions() async {
    if (_disposed) return;
    CloudOptions options;
    try {
      options = await _api.loadOptions();
    } on CloudApiException {
      options = _defaultOptions;
    }
    // Independent from _run so opening the panel never clears an error
    // or delays a sign-in, including a pending retry of a saved session.
    if (_disposed || options == _options) return;
    _options = options;
    notifyListeners();
  }

  Future<void> _save(
    String token,
    bool enabled, {
    bool? libraryEnabled,
    String? settingsDigest,
  }) => _credentials.writeSecret(
    _reference,
    jsonEncode({
      'token': token,
      'autoSync': enabled,
      if (libraryEnabled ?? _autoLibrary) ...{
        'autoLibrary': true,
        'libraryConsentVersion': _libraryConsentVersion,
        'settingsDigest': ?(settingsDigest ?? _settingsDigest),
      },
    }),
  );

  Future<void> restore() => _restore();

  Future<void> _restore({String? retryToken}) => _run(() async {
    if (signedIn) return;
    _wake?.cancel();
    _limited = false;
    _retryRestoreToken = null;
    // Keep the last known token for explicit sign-out if the vault locks.
    // Only _retryRestoreToken can authorize another automatic attempt.
    _restorePending = true;
    final saved = await _credentials.readSecret(_reference);
    if (_disposed) return;
    if (saved == null) {
      _restorePending = false;
      _pendingToken = null;
      return;
    }
    final Object? record;
    try {
      record = jsonDecode(saved);
    } on FormatException {
      throw const CloudApiException('expired');
    }
    if (record case {
      'token': final String token,
      'autoSync': final bool auto,
    } when RegExp(r'^[0-9a-f]{64}$').hasMatch(token)) {
      // A scheduled retry must recheck consent and may only resume the
      // original session. A failed keychain read leaves no retry armed.
      final libraryAuto =
          record['autoLibrary'] == true &&
          record['libraryConsentVersion'] == _libraryConsentVersion;
      final resume = auto || libraryAuto;
      _pendingToken = token;
      if (retryToken != null && (token != retryToken || !resume)) return;
      if (resume && _paused) {
        _retryRestoreToken = token;
        return;
      }
      final CloudSession current;
      try {
        current = await _api.restore(token);
      } on CloudApiException catch (error) {
        if (!_disposed && resume && _backOff(error)) _retryRestoreToken = token;
        rethrow;
      }
      if (_disposed) return;
      _pendingToken = null;
      _restorePending = false;
      _session = current;
      _auto = auto;
      _autoLibrary = libraryAuto;
      _needsLibraryConsent = record['autoLibrary'] == true && !libraryAuto;
      if (libraryAuto) {
        if (record['settingsDigest'] case final String digest) {
          _settingsDigest = digest;
        }
        _scheduleLibrary(const Duration(seconds: 5));
      }
      _retrySeconds = 0;
      if (_auto && !_paused) await _exchange(current, automatic: true);
    } else {
      throw const CloudApiException('expired');
    }
  });

  Future<void> signIn(String username, String password) => _authenticate(
    () => _api.signIn(username.trim(), password),
    email: username.contains('@') ? username : null,
  );

  Future<void> register(String username, String password, String invite) =>
      _authenticate(
        () => _api.register(username.trim(), password, invite.trim()),
      );

  Future<void> registerEmail(
    String username,
    String password,
    String invite,
    String email,
    String code,
  ) => _authenticate(
    () => _api.registerEmail(
      username.trim(),
      password,
      invite.trim(),
      email,
      code,
    ),
    email: email,
  );

  Future<void> signInWithCode(String email, String code) =>
      _authenticate(() => _api.signInWithCode(email, code), email: email);

  Future<void> requestCode(
    String purpose,
    String email, {
    String? invite,
    String? password,
  }) => _run(() async {
    final binding = purpose == 'bind';
    if (_restorePending || binding != signedIn) {
      throw const CloudApiException('invalid');
    }
    await _api.requestCode(
      purpose,
      email,
      invite: purpose == 'register' ? invite : null,
      password: binding ? password : null,
      token: binding ? _session?.token : null,
    );
  });

  Future<void> resetPassword(String email, String code, String password) =>
      _run(() async {
        if (signedIn || _restorePending) {
          throw const CloudApiException('invalid');
        }
        await _api.resetPassword(email, code, password);
      });

  Future<void> _authenticate(
    Future<CloudSession> Function() request, {
    String? email,
  }) => _run(() async {
    if (signedIn || _restorePending) return;
    final current = await request();
    if (_disposed) return;
    _session = current;
    _security = (email: email?.trim().toLowerCase(), devices: const []);
    _auto = false;
    _stopLibrary();
    if (library case final store?) {
      store.snapshotBytes = 0;
      store.coverBytes = 0;
    }
    _lastSync = null;
    _syncReport = null;
    try {
      await _save(current.token, false);
    } catch (_) {
      // Never fall back to preferences or the backup folder.
      _error = tr('系统凭据库不可用，本次登录仅在应用运行期间有效。');
    }
  });

  Future<void> loadSecurity() => _run(() async {
    final current = _session;
    if (current != null) await _refreshSecurity(current.token);
  });

  Future<void> _refreshSecurity(String token) async {
    final security = await _api.loadSecurity(token);
    if (!_disposed) _security = security;
  }

  Future<void> bindEmail(String email, String code, String password) =>
      _run(() async {
        final current = _session;
        if (current == null) throw const CloudApiException('invalid');
        await _api.bindEmail(current.token, email, code, password);
        if (_disposed) return;
        // Binding invalidates every other session. A failed follow-up read
        // must not tell the user to repeat an already completed change.
        _security = (
          email: email.trim().toLowerCase(),
          devices: List<CloudDevice>.unmodifiable(
            devices.where((d) => d.current),
          ),
        );
        try {
          await _refreshSecurity(current.token);
        } on CloudApiException catch (error) {
          if (error.code == 'expired') rethrow;
        }
      });

  Future<void> revokeDevice(String id) => _run(() async {
    final current = _session;
    if (current == null || !devices.any((d) => d.id == id && !d.current)) {
      throw const CloudApiException('invalid');
    }
    await _api.revokeDevice(current.token, id);
    if (_disposed) return;
    _security = (
      email: email,
      devices: List<CloudDevice>.unmodifiable(devices.where((d) => d.id != id)),
    );
  });

  Future<void> signOut() => _run(() async {
    final token = _session?.token ?? _pendingToken;
    if (token == null) {
      if (_restorePending) await _clear();
      return;
    }
    try {
      await _api.signOut(token);
    } on CloudApiException catch (e) {
      if (e.code != 'expired') {
        _error = tr('已退出本机，未能确认云端会话已撤销。');
      }
    }
    await _clear();
  });

  Future<void> deleteAccount(String password) => _run(() async {
    final current = _session;
    if (current == null) return;
    await _api.deleteAccount(current.token, password);
    await _clear();
  });

  Future<void> _clear() async {
    _session = null;
    _security = null;
    _pendingToken = null;
    _restorePending = false;
    _auto = false;
    _stopLibrary();
    if (library case final store?) {
      store.snapshotBytes = 0;
      store.coverBytes = 0;
    }
    _lastSync = null;
    _syncReport = null;
    _cancelAutomaticWork();
    try {
      await _credentials.delete(_reference);
    } catch (_) {
      _restorePending = true;
      _error = tr('未能清除系统凭据库中的会话，请检查系统权限。');
    }
  }

  Future<void> setAutoSync(bool enabled) => _run(() async {
    final current = _session;
    if (current == null || enabled == _auto) return;
    // Pausing takes effect now, even if the OS refuses to persist the change.
    if (!enabled) {
      _auto = false;
      _cancelAutomaticWork();
      try {
        await _save(current.token, false);
      } catch (_) {
        _error = tr('已暂停本次自动同步，但设置未能保存。请检查系统凭据库或退出本机登录。');
      }
      return;
    }
    // Persist consent before any background exchange.
    await _save(current.token, true);
    if (_disposed) return;
    _auto = true;
    if (!_paused) await _exchange(current, automatic: true);
  });

  bool get _canSchedule =>
      !_disposed &&
      !_paused &&
      ((signedIn && _auto) || _retryRestoreToken != null);

  void _cancelAutomaticWork() {
    _wake?.cancel();
    _retryRestoreToken = null;
    _dirty = _due = _limited = false;
    _retrySeconds = 0;
  }

  bool _backOff(CloudApiException error, {int? previous}) {
    _due = false;
    _limited = error.code == 'limited';
    if (!_limited && error.code != 'unavailable') {
      _retrySeconds = 0;
      return false;
    }
    _retrySeconds = ((previous ?? _retrySeconds) * 2).clamp(
      _limited ? 60 : 15,
      600,
    );
    return true;
  }

  // One foreground wake-up, so polling and further page turns cannot
  // overtake a retry or race a manual sync. Busy operations rearm on exit.
  void _schedule() {
    if (!_canSchedule || _busy || _wake?.isActive == true) return;
    _wake = Timer(_nextDelay, _runAutomatic);
  }

  Duration get _nextDelay {
    if (_due) return Duration.zero;
    if (_retrySeconds > 0) return Duration(seconds: _retrySeconds);
    return _dirty ? const Duration(seconds: 20) : const Duration(minutes: 10);
  }

  void _runAutomatic() {
    _limited = false;
    if (!_canSchedule) return;
    _wake?.cancel();
    if (_busy) {
      _due = true;
      return;
    }
    _due = false;
    final token = _retryRestoreToken;
    unawaited(
      token == null ? _sync(automatic: true) : _restore(retryToken: token),
    );
  }

  void setPollingPaused(bool paused) {
    if (_disposed || _paused == paused) return;
    _paused = paused;
    _libraryWake?.cancel();
    if (!paused) _scheduleLibrary(const Duration(seconds: 5));
    // Keep a running server cooldown across foreground transitions. Its
    // callback clears the limit but cannot dispatch a request while paused.
    if (_limited && _wake?.isActive == true) return;
    _wake?.cancel();
    if (!_canSchedule) return;
    _due = !_limited;
    _schedule();
  }

  void localProgressChanged() {
    localLibraryChanged();
    if (_disposed || !_auto || _dirty) return;
    _dirty = true;
    if (_retrySeconds > 0) return;
    _wake?.cancel();
    _schedule();
  }

  /// Publish the last page before switching devices, without an idle poll
  /// every time a reader closes or bypassing a temporary service limit.
  void readerClosed() {
    if (_dirty && _retrySeconds == 0) _runAutomatic();
  }

  CloudLibrary? library;
  bool get libraryAvailable => library?.study != null;
  void _stopLibrary() {
    library?.clearCheckpoint();
    _libraryWake?.cancel();
    _autoLibrary = _libraryDirty = _needsLibraryConsent = false;
    _settingsDigest = null;
    _lastLibrarySync = null;
  }

  Future<void> setAutoLibrary(bool enabled, {bool useLocalSettings = false}) =>
      _run(() async {
        final current = _session;
        if (current == null || enabled == _autoLibrary) return;
        if (!enabled) {
          _stopLibrary();
          try {
            await _save(current.token, _auto);
          } catch (_) {
            _error = tr('已暂停本次自动同步，但设置未能保存。请检查系统凭据库或退出本机登录。');
          }
          return;
        }
        if (!libraryAvailable) {
          throw const CloudApiException('libraryUnavailable');
        }
        await _save(current.token, _auto, libraryEnabled: true);
        if (_disposed) return;
        _autoLibrary = true;
        _needsLibraryConsent = false;
        if (!_paused) await _exchangeLibrary(useLocalSettings, automatic: true);
      });

  // Keep large snapshots off the per-page progress timer. The account lock
  // serializes both transports and any changes to session credentials.
  void localLibraryChanged() {
    // Applying a snapshot can notify every store. Avoid triggering another
    // upload from those notifications. The idle poll catches concurrent edits.
    if (!_autoLibrary || _disposed || _libraryDirty || _mergingLibrary) return;
    _libraryDirty = true;
    _scheduleLibrary(const Duration(minutes: 2));
  }

  void _scheduleLibrary(Duration delay) {
    if (_disposed || !_autoLibrary || _paused || !signedIn) return;
    _libraryWake?.cancel();
    _libraryWake = Timer(delay, () {
      if (_disposed || !_autoLibrary || _paused || !signedIn) return;
      if (_busy || _limited || !libraryAvailable) {
        _scheduleLibrary(const Duration(seconds: 30));
        return;
      }
      unawaited(_run(() => _exchangeLibrary(false, automatic: true)));
    });
  }

  Future<void> syncLibrary({required bool useLocalSettings}) =>
      _run(() => _exchangeLibrary(useLocalSettings, automatic: false));

  Future<void> _exchangeLibrary(
    bool useLocalSettings, {
    required bool automatic,
  }) async {
    final session = _session;
    final store = library;
    if (session == null || store == null) {
      throw const CloudApiException('libraryUnavailable');
    }
    _libraryWake?.cancel();
    _libraryDirty = false;
    _mergingLibrary = true;
    var delay = const Duration(minutes: 15);
    try {
      await store.exchange(
        _api,
        session.token,
        useLocalSettings: useLocalSettings,
        previousSettings: automatic ? _settingsDigest : null,
        active: () =>
            !_disposed &&
            identical(session, _session) &&
            (!automatic || (!_paused && _autoLibrary)),
        onCommitted: (digest) async {
          if (_disposed || !identical(session, _session)) return;
          _lastLibrarySync = DateTime.now();
          if (!_autoLibrary || _settingsDigest == digest) return;
          // Commit the main snapshot independently of retryable cover work.
          // Only mark the new baseline durable after the vault accepts it.
          await _save(session.token, _auto, settingsDigest: digest);
          if (!_disposed && identical(session, _session)) {
            _settingsDigest = digest;
          }
        },
      );
    } on CloudApiException catch (e) {
      if (automatic && _paused && e.code == 'privacy') return;
      if (e.code == 'libraryConflict') delay = const Duration(minutes: 2);
      rethrow;
    } finally {
      _mergingLibrary = false;
      if (!_disposed) _revision++;
      if (_libraryWake?.isActive != true) _scheduleLibrary(delay);
    }
  }

  Future<void> syncNow() => _sync(automatic: false);

  Future<void> _sync({required bool automatic}) => _run(() async {
    final current = _session;
    if (current != null && (!automatic || !_paused)) {
      await _exchange(current, automatic: automatic);
    }
  });

  Future<void> _exchange(
    CloudSession session, {
    required bool automatic,
  }) async {
    _wake?.cancel();
    _dirty = _due = _limited = false;
    final previous = _retrySeconds;
    _retrySeconds = 0;
    _syncReport = const CloudSyncReport(phase: CloudSyncPhase.checking);
    notifyListeners();
    try {
      await _transfer(session, automatic: automatic);
    } on CloudApiException catch (error) {
      if (automatic && error.code == 'paused') return;
      if (!_disposed && _auto) _backOff(error, previous: previous);
      _syncReport = _syncReport?.finish(CloudSyncPhase.failed);
      rethrow;
    } catch (_) {
      _syncReport = _syncReport?.finish(CloudSyncPhase.failed);
      rethrow;
    } finally {
      // A paused foreground transfer can exit before the first request or
      // between batches. Do not advance the timestamp for an incomplete run.
      if (_syncReport?.phase == CloudSyncPhase.checking ||
          _syncReport?.phase == CloudSyncPhase.sending) {
        _syncReport = _syncReport?.finish(CloudSyncPhase.paused);
      }
    }
  }

  Future<void> _transfer(
    CloudSession session, {
    required bool automatic,
  }) async {
    if (_disposed || (automatic && _paused)) return;
    final rows = await _api.readProgress(
      session.token,
      shouldPause: automatic ? () => _paused || _disposed : null,
    );
    if (_disposed || (automatic && _paused)) return;
    // Validate the full download before touching the catalog. Never derive
    // outgoing records from the remote payload, only the current local view.
    final merged = _progress.mergeRows(session.accountId, rows);
    if (merged > 0) _revision++;
    final remote = {for (final row in rows) row['id']: row};
    final local = _progress.exportRows(session.accountId);
    // Edits up to this snapshot are included. Edits during an upload
    // schedule a fresh exchange, even if the reader closed while busy.
    _dirty = _due = false;
    final pending = <Map<String, Object>>[];
    var count = remote.length;
    for (final row in local) {
      final peer = remote[row['id']];
      if (peer == null) count++;
      if (!mapEquals(row, peer)) pending.add(row);
    }
    CloudSyncReport progress(int sent) => CloudSyncReport(
      phase: CloudSyncPhase.sending,
      merged: merged,
      total: pending.length,
      sent: sent,
    );
    _syncReport = progress(0);
    if (count > 20000) throw const CloudApiException('capacity');
    var privacyChanged = false;
    void changed() => privacyChanged = true;
    _progress.privacy.addListener(changed);
    try {
      for (var i = 0; i < pending.length; i += 500) {
        notifyListeners();
        if (_disposed || (automatic && _paused)) return;
        if (privacyChanged) throw const CloudApiException('privacy');
        final end = (i + 500).clamp(0, pending.length);
        await _api.writeProgress(session.token, pending.sublist(i, end));
        if (_disposed) return;
        _syncReport = progress(end);
        if (privacyChanged) throw const CloudApiException('privacy');
      }
    } finally {
      _progress.privacy.removeListener(changed);
    }
    if (!_disposed) {
      _syncReport = _syncReport?.finish(CloudSyncPhase.complete);
      _lastSync = DateTime.now();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_disposed || _busy) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await action();
    } on CloudApiException catch (e) {
      if (_disposed) return;
      _error = switch (e.code) {
        'invalidCredentials' => tr('用户名或密码不正确。'),
        'invalidInvite' => tr('邀请码无效、已使用或已过期。'),
        'usernameTaken' => tr('该用户名已被使用，请换一个。'),
        'emailUnavailable' => tr('暂时无法发送邮箱验证码，请稍后再试。'),
        'invalidCode' => tr('邮箱验证码不正确或已过期。'),
        'emailTaken' => tr('该邮箱已被使用，请换一个。'),
        'invalidEmail' => tr('请输入有效的邮箱地址。'),
        'emailRequired' => tr('请使用邮箱验证码注册。'),
        'limited' => tr('请求过于频繁，请稍后再试。'),
        'expired' => tr('登录已过期，请重新登录。'),
        'coverCapacity' => tr('书库已合并，部分封面超过容量或暂不可用。请保留本机封面。'),
        'libraryCapacity' => tr('书库资料超过同步容量，未覆盖云端资料。可改用文件夹同步。'),
        'libraryPrivate' => tr('云端书库与本机私密作品重叠，已暂停资料同步。'),
        'libraryConflict' => tr('云端资料已更改或版本无法匹配。请重新同步并核对书库。'),
        'libraryUnavailable' => tr('阅读资料尚未就绪，请稍后重试。'),
        'capacity' => tr('账号最多同步 20000 条阅读进度。'),
        'invalid' => tr('请求内容无效，请检查输入或更新漫笺。'),
        'privacy' => tr('隐私设置已变更，请重新同步。'),
        _ => tr('暂时无法连接漫笺账号服务，请稍后重试。'),
      };
      if (e.code == 'expired') await _clear();
    } catch (_) {
      _error = _progress.privacy.unavailable
          ? tr('本机隐私空间资料无法读取。')
          : tr('漫笺账号操作未完成，请检查系统凭据库和同步数据。');
    } finally {
      _busy = false;
      _schedule();
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopLibrary();
    _syncReport = null;
    _cancelAutomaticWork();
    _session = null;
    _security = null;
    _pendingToken = null;
    _api.close();
    super.dispose();
  }
}
