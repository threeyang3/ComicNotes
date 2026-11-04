import 'dart:async';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum CloudSourceKind {
  nutstore('nutstore', '坚果云'),
  oneDrive('onedrive', 'OneDrive'),
  webDav('webdav', 'WebDAV');

  const CloudSourceKind(this.id, this.label);
  final String id, label;

  static CloudSourceKind? of(String id) =>
      values.where((kind) => kind.id == id).firstOrNull;

  SourceLocator get root =>
      this == oneDrive ? OneDriveLocator.root : WebDavStorageSource.root;
}

class CloudAccounts extends ChangeNotifier {
  CloudAccounts(this.accounts);

  final SourceAccounts accounts;
  CancellationController? _operation;
  bool _disconnecting = false;
  OneDriveDeviceChallenge? challenge;
  String? status;
  bool get busy => _operation != null || _disconnecting;
  bool get authorizing => _operation != null;
  bool _disposed = false;

  Iterable<SourceAccount> rows(CloudSourceKind kind) =>
      accounts.records.all().where((row) => row.provider == kind.id);

  bool needsKeychainAccess(SourceAccount row) =>
      accounts.problems[row.id] == AccountProblem.locked ||
      accounts.problems[row.id] == AccountProblem.denied;

  String rowStatus(SourceAccount row) {
    final problem = accounts.problems[row.id];
    if (problem != null) return _accountMessage(problem);
    return switch (row.lifecycle) {
      SourceLifecycle.configured => '已连接',
      SourceLifecycle.pending => '连接待完成',
      SourceLifecycle.disconnecting => '已禁用，凭据清理待完成',
      SourceLifecycle.disconnected => '已断开',
      SourceLifecycle.repairRequired => '需要重新连接',
    };
  }

  static String _accountMessage(AccountProblem problem) => switch (problem) {
    AccountProblem.configurationRequired => '请填写有效的应用 Client ID。',
    AccountProblem.needsReauth => '授权已失效，请重新连接。',
    AccountProblem.missing => '本机凭据不存在，请重新连接。',
    AccountProblem.locked ||
    AccountProblem.denied => '访问被拒绝。请检查网盘权限或 macOS 钥匙串授权。',
    AccountProblem.writeFailed => '无法保存登录信息，请检查 macOS 钥匙串权限。',
    AccountProblem.deleteFailed => '连接已停用。清除凭据失败，请重试断开。',
    AccountProblem.corrupt => '本机凭据损坏，请重新连接。',
    AccountProblem.offline => '无法连接网盘，请检查网络。',
    AccountProblem.timeout => '连接超时，请重试。',
    AccountProblem.accountMismatch => '账号或目录与原连接不一致。若要切换，请添加新来源。',
    AccountProblem.cancelled => '已取消。',
    AccountProblem.repairRequired => '登录信息需要更新，请重新连接。',
    _ => '连接未完成，请检查网盘和应用配置后重试。',
  };

  void clearStatus() {
    if (!busy) status = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void runtimeChanged() => _notify();

  Future<bool> _connect(
    CloudSourceKind kind,
    Future<void> Function(CancellationToken) action,
  ) async {
    if (busy || _disposed) return false;
    final operation = _operation = CancellationController();
    var connected = false;
    status = kind == CloudSourceKind.oneDrive
        ? '正在请求 Microsoft 授权…'
        : '正在验证网盘目录…';
    _notify();
    try {
      await action(operation.token);
      connected = true;
      status = '已连接，可以浏览网盘目录。';
    } on AccountException catch (error) {
      status = _accountMessage(error.problem);
    } on SourceException catch (error) {
      status = switch (error.kind) {
        SourceErrorKind.unauthorized =>
          kind == CloudSourceKind.nutstore
              ? '验证失败，请检查坚果云邮箱和应用密码。'
              : '验证失败，请检查登录信息。',
        SourceErrorKind.forbidden => '没有访问此目录的权限。',
        SourceErrorKind.notFound => '找不到 WebDAV 目录，请检查服务器地址。',
        SourceErrorKind.offline => '无法连接网盘，请检查网络和服务器地址。',
        SourceErrorKind.timeout => '连接超时，请重试。',
        SourceErrorKind.cancelled => '已取消。',
        _ => '网盘未返回有效的目录，请检查服务器地址或稍后重试。',
      };
    } on _IncompleteWebDavCredentials {
      status = kind == CloudSourceKind.nutstore
          ? '请填写坚果云邮箱和应用密码。'
          : '请填写用户名和密码。';
    } on FormatException {
      status = '请输入完整的 HTTPS WebDAV 目录地址。';
    } catch (_) {
      status = '连接未完成，请检查填写的信息后重试。';
    } finally {
      final hadChallenge = challenge != null;
      challenge = null;
      if (hadChallenge) await _closeBrowser();
      if (operation.token.isCancelled) status = '已取消。';
      _operation = null;
      _notify();
    }
    return connected && !operation.token.isCancelled;
  }

  Future<bool> connectWebDav({
    required CloudSourceKind kind,
    required String address,
    required String username,
    required String password,
    String? name,
    SourceId? reconnect,
  }) => _connect(kind, (token) async {
    if (kind == CloudSourceKind.oneDrive) throw StateError('Invalid provider');
    final account = username.trim();
    if (account.isEmpty || account.contains(':') || password.isEmpty) {
      throw const _IncompleteWebDavCredentials();
    }
    final endpoint = kind == CloudSourceKind.nutstore
        ? WebDavStorageSource.nutstoreEndpoint
        : WebDavStorageSource.parseEndpoint(address.trim());
    final label = name?.trim();
    final displayName = label == null || label.isEmpty ? kind.label : label;
    final probe = WebDavStorageSource(
      id: const SourceId('webdav-probe'),
      displayName: displayName,
      endpoint: endpoint,
      username: account,
      password: password,
    );
    try {
      final entry = await probe.stat(kind.root, cancellation: token);
      if (entry.kind != SourceEntryKind.directory) {
        throw const SourceException(
          kind: SourceErrorKind.notFound,
          message: 'WebDAV root is not a directory',
          retryable: false,
        );
      }
    } finally {
      probe.dispose();
    }
    final now = DateTime.now().toUtc();
    await accounts.connect(
      provider: kind.id,
      name: displayName,
      bundle: CredentialBundle(
        accessToken: password,
        refreshToken: 'webdav',
        receivedAt: now,
        expiresAt: now.add(const Duration(days: 1)),
        scope: 'webdav.read',
        accountId: account,
        authProfileId: endpoint.toString(),
        revision: 1,
      ),
      operation: token,
      reconnect: reconnect,
    );
  });

  Future<bool> connectOneDrive({
    required String clientId,
    String? name,
    SourceId? reconnect,
  }) => _connect(CloudSourceKind.oneDrive, (token) async {
    final id = clientId.trim();
    if (!OneDriveAuth.validClientId(id)) {
      throw const AccountException(AccountProblem.configurationRequired);
    }
    final auth = OneDriveAuth(clientId: id);
    try {
      challenge = await auth.begin(cancellation: token);
      status = '请在 Microsoft 页面输入授权码。';
      _notify();
      final bundle = await auth.complete(challenge!, cancellation: token);
      await accounts.connect(
        provider: CloudSourceKind.oneDrive.id,
        name: name?.trim().isNotEmpty == true ? name!.trim() : 'OneDrive',
        bundle: bundle,
        operation: token,
        reconnect: reconnect,
      );
    } finally {
      auth.dispose();
    }
  });

  static const _platform = MethodChannel('comicnotes/platform');

  Future<void> openBrowser() async {
    final current = challenge;
    if (current == null || !current.expiresAt.isAfter(DateTime.now())) return;
    try {
      final opened = await _platform.invokeMethod<bool>(
        'openOneDriveAuthorization',
        {'url': current.verificationUri.toString()},
      );
      if (opened == true) return;
    } catch (_) {
      // The URL stays visible so the user can open it themselves.
    }
    if (identical(current, challenge)) {
      status = '登录窗口未能打开，请复制下方地址。';
      _notify();
    }
  }

  static Future<void> _closeBrowser() async {
    try {
      await _platform.invokeMethod<void>('closeAuthorization');
    } on PlatformException {
      // Closing the presentation does not change the result of authorization.
    } on MissingPluginException {
      // The fallback dialog displays a selectable URL.
    }
  }

  void cancel() {
    _operation?.cancel();
  }

  Future<void> allowKeychainAccess(SourceAccount row) async {
    if (busy || _disposed || !needsKeychainAccess(row)) return;
    _disconnecting = true;
    status = '请在 macOS 提示中允许漫笺读取登录信息。';
    _notify();
    try {
      await _platform.invokeMethod<void>('authorizeAccountCredentials', {
        'keys': [row.credentialRef],
      });
      await accounts.restore(sourceId: row.id);
      status = accounts.registry.contains(row.id)
          ? '登录信息已恢复，可以浏览网盘目录。'
          : '连接尚未恢复，请查看状态或重新连接。';
    } catch (_) {
      status = '钥匙串访问未获允许，请解锁钥匙串后重试。';
    } finally {
      _disconnecting = false;
      _notify();
    }
  }

  Future<void> disconnect(SourceId id) async {
    if (busy || _disposed) return;
    _disconnecting = true;
    _notify();
    try {
      await accounts.disconnect(id);
      status = '已断开。已登记的漫画、进度和本地副本仍保留。';
    } on AccountException catch (error) {
      status = _accountMessage(error.problem);
    } catch (_) {
      status = '断开尚未完成，请重试。';
    } finally {
      _disconnecting = false;
      _notify();
    }
  }

  static AccountRuntime runtime(
    SourceAccount record,
    CredentialBundle bundle,
    SourceSession session,
    Future<void> Function(CredentialBundle) save,
    Future<void> Function() markRepair,
  ) {
    final kind = CloudSourceKind.of(record.provider);
    if (kind == null) throw const AccountException(AccountProblem.corrupt);
    if (kind == CloudSourceKind.oneDrive) {
      final auth = OneDriveAuth(clientId: record.authProfileId);
      final credentials = _OneDriveCredentials(
        auth,
        bundle,
        session,
        save,
        markRepair,
      );
      final source = OneDriveStorageSource(
        id: record.id,
        displayName: record.displayName,
        driveId: record.accountId,
        accessToken: credentials.accessToken,
      );
      return AccountRuntime(SessionStorageSource(source, session), () {
        source.dispose();
        auth.dispose();
      });
    }
    final source = WebDavStorageSource(
      id: record.id,
      displayName: record.displayName,
      endpoint: WebDavStorageSource.parseEndpoint(record.authProfileId),
      username: record.accountId,
      password: bundle.accessToken,
      session: session,
    );
    return AccountRuntime(source, source.dispose);
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}

class _IncompleteWebDavCredentials implements Exception {
  const _IncompleteWebDavCredentials();
}

class _OneDriveCredentials {
  _OneDriveCredentials(
    this.auth,
    this._bundle,
    this.session,
    this.save,
    this.markRepair,
  );

  final OneDriveAuth auth;
  final SourceSession session;
  final Future<void> Function(CredentialBundle) save;
  final Future<void> Function() markRepair;
  CredentialBundle _bundle;
  Future<String>? _inFlight;
  bool _needsRepair = false;

  Future<String> accessToken({
    required bool forceRefresh,
    CancellationToken? cancellation,
  }) async {
    session.check();
    cancellation?.throwIfCancelled();
    if (_needsRepair) {
      throw const AccountException(AccountProblem.needsReauth);
    }
    if (_inFlight == null &&
        !forceRefresh &&
        _bundle.expiresAt.isAfter(
          DateTime.now().add(const Duration(minutes: 1)),
        )) {
      return _bundle.accessToken;
    }
    final refresh = _inFlight ??= _refresh().whenComplete(() {
      _inFlight = null;
    });
    return cancellation == null ? refresh : cancellation.wait(refresh);
  }

  Future<String> _refresh() async {
    try {
      final next = await auth.refresh(
        _bundle,
        cancellation: session.cancellation,
      );
      session.check();
      try {
        await save(next);
      } catch (_) {
        _needsRepair = true;
        if (session.active) await markRepair();
        rethrow;
      }
      _bundle = next;
      return next.accessToken;
    } on AccountException catch (error) {
      if (error.problem == AccountProblem.needsReauth ||
          error.problem == AccountProblem.accountMismatch) {
        _needsRepair = true;
        if (session.active) await markRepair();
      }
      rethrow;
    }
  }
}
