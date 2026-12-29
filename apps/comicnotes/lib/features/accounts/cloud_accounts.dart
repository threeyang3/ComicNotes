import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_115/comicnotes_source_115.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../platform/keychain_credential_store.dart';
import '../../platform/openlist_web_authorization.dart';
import 'quark_pin_verifier.dart';
import 'quark_web_authorization.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

const quarkExperimentEnabled =
    kDebugMode && bool.fromEnvironment('MANJIAN_QUARK_EXPERIMENT');
// The normal Mac and iPad app share the same source and synchronization flow.
// The separate experiment flag only controls the isolated diagnostics workspace.
const quarkEnabled = bool.fromEnvironment(
  'MANJIAN_QUARK_ENABLED',
  defaultValue: true,
);

bool isLocalQuarkSource(SourceAccount row) =>
    row.provider == CloudSourceKind.quark.id &&
    row.authProfileId == quarkLocalAuthProfileId;

enum CloudSourceKind {
  nutstore('nutstore', '坚果云'),
  oneDrive('onedrive', 'OneDrive'),
  webDav('webdav', 'WebDAV'),
  pan115('115', '115网盘'),
  quark('quark', '夸克网盘');

  const CloudSourceKind(this.id, this._label);
  final String id, _label;
  String get label => tr(_label);

  static CloudSourceKind? of(String id) =>
      values.where((kind) => kind.id == id).firstOrNull;

  bool get available => this != quark || quarkEnabled;

  SourceLocator get root => switch (this) {
    oneDrive => OneDriveLocator.root,
    pan115 => Pan115Locator.root,
    quark => QuarkLocator.root,
    _ => WebDavStorageSource.root,
  };
}

class CloudAccounts extends ChangeNotifier {
  CloudAccounts(
    this.accounts, {
    QuarkTransport Function()? quarkTransport,
    Future<String> Function(String nickname, String pin)? quarkLoginKey,
    OpenListWebAuthorization? webAuthorization,
  }) : _webAuthorization = webAuthorization,
       _quarkTransport = quarkTransport,
       _quarkLoginKey =
           quarkLoginKey ??
           ((nickname, pin) => _deviceQuarkLoginKey(accounts, nickname, pin));

  final SourceAccounts accounts;
  final OpenListWebAuthorization? _webAuthorization;
  bool get canAuthorize115 => _webAuthorization?.available == true;
  final QuarkTransport Function()? _quarkTransport;
  final Future<String> Function(String nickname, String pin) _quarkLoginKey;
  CancellationController? _operation;
  ({OpenListAuthorizationResult result, SourceId? reconnect})? _pending115;
  Timer? _pending115Expiry;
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

  String get keychainRecoveryLabel =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? tr('解锁后重试')
      : tr('允许读取本机登录信息');

  String rowStatus(SourceAccount row) {
    final problem = accounts.problems[row.id];
    if (isLocalQuarkSource(row) &&
        row.quarkPinVerifier == quarkLegacyPinVerifier &&
        row.quarkLoginKey == null) {
      return tr('等待原设备更新连接密码并同步');
    }
    if (isLocalQuarkSource(row) &&
        (row.lifecycle == SourceLifecycle.repairRequired ||
            problem == AccountProblem.missing ||
            problem == AccountProblem.corrupt ||
            problem == AccountProblem.needsReauth)) {
      return tr('登录已失效，请更新会话');
    }
    if (problem != null) return _accountMessage(problem);
    return switch (row.lifecycle) {
      SourceLifecycle.configured => tr('已连接'),
      SourceLifecycle.pending => tr('连接待完成'),
      SourceLifecycle.disconnecting => tr('已禁用，凭据清理待完成'),
      SourceLifecycle.disconnected =>
        row.provider == CloudSourceKind.quark.id ? tr('未授权此设备') : tr('已断开'),
      SourceLifecycle.repairRequired
          when row.provider == CloudSourceKind.pan115.id &&
              accounts.registry.contains(row.id) =>
        tr('已连接'),
      SourceLifecycle.repairRequired =>
        row.provider == CloudSourceKind.quark.id
            ? tr('登录已失效，请重新连接')
            : tr('需要重新连接'),
    };
  }

  static String _accountMessage(AccountProblem problem) => switch (problem) {
    AccountProblem.configurationRequired => tr('请填写有效的应用 Client ID。'),
    AccountProblem.needsReauth => tr('授权已失效，请重新连接。'),
    AccountProblem.missing => tr('本机凭据不存在，请重新连接。'),
    AccountProblem.locked ||
    AccountProblem.denied => tr('访问被拒绝。请检查网盘权限或本机钥匙串授权。'),
    AccountProblem.writeFailed => tr('无法保存登录信息，请检查本机钥匙串权限。'),
    AccountProblem.deleteFailed => tr('连接已停用。清除凭据失败，请重试断开。'),
    AccountProblem.corrupt => tr('本机凭据损坏，请重新连接。'),
    AccountProblem.offline => tr('无法连接网盘，请检查网络。'),
    AccountProblem.timeout => tr('连接超时，请重试。'),
    AccountProblem.accountMismatch => tr('账号或目录与原连接不一致。若要切换，请添加新来源。'),
    AccountProblem.cancelled => tr('已取消。'),
    AccountProblem.repairRequired => tr('登录信息需要更新，请重新连接。'),
    _ => tr('连接未完成，请检查网盘和应用配置后重试。'),
  };

  void clearStatus() {
    if (busy) return;
    _discard115Verification();
    status = null;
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
    status = switch (kind) {
      CloudSourceKind.oneDrive => tr('正在请求 Microsoft 授权…'),
      CloudSourceKind.pan115 => tr('正在等待115网盘授权…'),
      CloudSourceKind.quark => tr('正在连接夸克网盘…'),
      _ => tr('正在验证网盘目录…'),
    };
    _notify();
    try {
      await action(operation.token);
      connected = true;
      status = tr('已连接，可以浏览网盘目录。');
    } on OpenListAuthorizationException catch (error) {
      status = switch (error.stage) {
        OpenListAuthorizationStage.start => tr('无法启动 115 授权，请稍后再试。'),
        OpenListAuthorizationStage.login => tr('115 官方登录页加载失败，请检查网络。'),
        OpenListAuthorizationStage.callback => tr('未能接收有效的 115 授权结果。'),
        OpenListAuthorizationStage.exchange => tr(
          'OpenList 未能交换 115 登录凭据，请稍后再试。',
        ),
      };
    } on AccountException catch (error) {
      if (error case Pan115VerificationException(
        problem: AccountProblem.protocol,
        :final step,
        :final detail,
      )) {
        final subject = switch (step) {
          Pan115VerificationStep.identity => tr('账号信息'),
          Pan115VerificationStep.rootDirectory => tr('根目录'),
        };
        status = trf('已收到 115 授权，{subject}验证失败（{detail}）。{null}', {
          'subject': subject,
          'detail': detail ?? tr('返回结构不符合预期'),
          'null': _pending115 == null ? '' : tr('可重试验证，无需重新登录。'),
        });
      } else {
        status = switch (error.problem) {
          _ when kind == CloudSourceKind.pan115 && _pending115 != null => tr(
            '115 网盘暂时无法验证。可重试验证，无需重新登录。',
          ),
          AccountProblem.protocol when kind == CloudSourceKind.pan115 => tr(
            '已收到 115 授权，但网盘账号或根目录验证失败。',
          ),
          AccountProblem.unavailable when kind == CloudSourceKind.pan115 => tr(
            '已收到 115 授权，网盘验证暂时不可用，请稍后再试。',
          ),
          AccountProblem.denied when kind == CloudSourceKind.pan115 => tr(
            '访问被拒绝，请检查 115 网盘权限或本机钥匙串授权。',
          ),
          _ => _accountMessage(error.problem),
        };
      }
    } on SourceException catch (error) {
      final diagnostic = quarkAccountDiagnosticMessage(error);
      status = switch (error.kind) {
        _ when diagnostic != null => diagnostic,
        SourceErrorKind.unauthorized =>
          kind == CloudSourceKind.nutstore
              ? tr('验证失败，请检查坚果云邮箱和应用密码。')
              : kind == CloudSourceKind.quark
              ? tr('夸克网盘登录未生效或已失效，请重新连接。')
              : tr('验证失败，请检查登录信息。'),
        SourceErrorKind.forbidden => tr('没有访问此目录的权限。'),
        SourceErrorKind.notFound => switch (kind) {
          CloudSourceKind.pan115 => tr('115网盘未返回可用的目录。'),
          CloudSourceKind.quark => tr('夸克网盘未返回可用的目录。'),
          _ => tr('找不到 WebDAV 目录，请检查服务器地址。'),
        },
        SourceErrorKind.offline => tr('无法连接网盘，请检查网络和服务器地址。'),
        SourceErrorKind.timeout => tr('连接超时，请重试。'),
        SourceErrorKind.cancelled => tr('已取消。'),
        _ => tr('网盘未返回有效的目录，请检查服务器地址或稍后重试。'),
      };
    } on _QuarkLocalLoginInput catch (error) {
      status = error.message;
    } on _IncompleteWebDavCredentials {
      status = kind == CloudSourceKind.nutstore
          ? tr('请填写坚果云邮箱和应用密码。')
          : tr('请填写用户名和密码。');
    } on FormatException {
      status = kind == CloudSourceKind.quark
          ? tr('无法使用此登录会话，请重试网页登录或检查输入。')
          : tr('请输入完整的 HTTPS WebDAV 目录地址。');
    } catch (_) {
      status = kind == CloudSourceKind.pan115
          ? tr('115授权未完成，请稍后重试。')
          : tr('连接未完成，请检查填写的信息后重试。');
    } finally {
      final hadChallenge = challenge != null;
      challenge = null;
      if (hadChallenge) await _closeBrowser();
      if (operation.token.isCancelled) status = tr('已取消。');
      _operation = null;
      _notify();
    }
    return connected && !operation.token.isCancelled;
  }

  Future<bool> connect115({SourceId? reconnect}) async {
    final authorization = _webAuthorization;
    if (authorization == null || !authorization.available) return false;
    return _connect(CloudSourceKind.pan115, (token) async {
      _discard115Verification();
      final result = await authorization.authorize(
        OpenListProvider.cloud115,
        token,
      );
      token.throwIfCancelled();
      _pending115 = (result: result, reconnect: reconnect);
      const retryWindow = Duration(minutes: 5);
      final lifetime = result.expiresAt?.difference(result.receivedAt);
      _pending115Expiry = Timer(
        lifetime != null && lifetime < retryWindow ? lifetime : retryWindow,
        () {
          _discard115Verification();
          if (!busy) {
            status = tr('这次 115 授权的验证已超时。');
            _notify();
          }
        },
      );
      await _verify115(result, reconnect, token);
    });
  }

  bool canRetry115Verification(SourceId? reconnect) {
    final pending = _pending115;
    return pending != null && pending.reconnect == reconnect;
  }

  Future<bool> retry115Verification({SourceId? reconnect}) async {
    if (busy || _disposed) return false;
    final pending = _pending115;
    if (pending == null || pending.reconnect != reconnect) {
      status = tr('这次 115 授权的验证已超时。');
      _notify();
      return false;
    }
    return _connect(
      CloudSourceKind.pan115,
      (token) => _verify115(pending.result, reconnect, token),
    );
  }

  Future<void> _verify115(
    OpenListAuthorizationResult result,
    SourceId? reconnect,
    CancellationToken token,
  ) async {
    status = tr('已收到 115 授权，正在验证网盘账号和根目录…');
    _notify();
    final api = Pan115Api();
    var canRetry = false;
    try {
      final identity = await api.verifyAccessToken(
        result.accessToken,
        cancellation: token,
      );
      _discard115Verification();
      await accounts.connect(
        provider: CloudSourceKind.pan115.id,
        name: identity.displayName,
        bundle: CredentialBundle(
          accessToken: result.accessToken,
          refreshToken: result.refreshToken,
          receivedAt: result.receivedAt,
          expiresAt: result.expiresAt,
          scope: '',
          accountId: identity.accountId,
          authProfileId: pan115OpenListAuthProfileId,
          revision: 1,
        ),
        operation: token,
        reconnect: reconnect,
      );
    } on AccountException catch (error) {
      canRetry =
          error is Pan115VerificationException &&
          const {
            AccountProblem.offline,
            AccountProblem.timeout,
            AccountProblem.unavailable,
            AccountProblem.protocol,
          }.contains(error.problem);
      rethrow;
    } finally {
      if (!canRetry || token.isCancelled) _discard115Verification();
      api.close();
    }
  }

  void _discard115Verification() {
    _pending115 = null;
    _pending115Expiry?.cancel();
    _pending115Expiry = null;
  }

  Future<bool> connectWebDav({
    required CloudSourceKind kind,
    required String address,
    required String username,
    required String password,
    String? name,
    SourceId? reconnect,
  }) => _connect(kind, (token) async {
    if (kind != CloudSourceKind.webDav && kind != CloudSourceKind.nutstore) {
      throw StateError('Invalid WebDAV provider');
    }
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
      status = tr('请在 Microsoft 页面输入授权码。');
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

  Future<bool> connectQuark({
    String? cookie,
    SourceId? reconnect,
    String? pin,
    bool confirmLocalAccount = false,
  }) async {
    if (!quarkEnabled) return false;
    return _connect(CloudSourceKind.quark, (token) async {
      final existing = reconnect == null
          ? null
          : rows(
              CloudSourceKind.quark,
            ).where((row) => row.id == reconnect).firstOrNull;
      if (reconnect != null && existing == null) {
        throw const AccountException(AccountProblem.accountMismatch);
      }
      final localReconnect = existing != null && isLocalQuarkSource(existing);
      if (localReconnect &&
          existing.quarkPinVerifier == quarkLegacyPinVerifier &&
          existing.quarkLoginKey == null) {
        throw _QuarkLocalLoginInput(tr('请先在原设备设置连接密码，或用原密码更新会话，再同步到此设备。'));
      }
      final enteredPin = pin?.trim() ?? '';
      final usesLocalLogin =
          (localReconnect || existing == null) &&
          (localReconnect || enteredPin.isNotEmpty);
      if (usesLocalLogin && !RegExp(r'^[0-9]{6}$').hasMatch(enteredPin)) {
        throw _QuarkLocalLoginInput(tr('请输入 6 位数字连接密码。'));
      }
      if (usesLocalLogin && !confirmLocalAccount) {
        throw _QuarkLocalLoginInput(tr('请确认所登录的夸克账号。'));
      }
      Future<void> connect(
        QuarkSession session,
        CancellationToken token,
      ) async {
        final api = QuarkApi(
          session: session,
          expectedAccountId: localReconnect ? null : existing?.accountId,
          transport: _quarkTransport?.call(),
        );
        var profileVerified = false;
        try {
          final profile = await api.verifySession(
            cancellation: token,
            onProfileVerified: () => profileVerified = true,
          );
          var target = existing;
          String? pinVerifier;
          if (usesLocalLogin) {
            if (localReconnect && existing.displayName != profile.displayName) {
              throw const AccountException(AccountProblem.accountMismatch);
            }
            final quarkRows = rows(CloudSourceKind.quark);
            final hasVerifiedSource =
                profile.accountId != null &&
                quarkRows.any(
                  (row) =>
                      row.authProfileId == quarkVerifiedAuthProfileId &&
                      row.accountId == profile.accountId,
                );
            if (localReconnect || !hasVerifiedSource) {
              final candidates = localReconnect
                  ? [existing]
                  : quarkRows.where(
                      (row) =>
                          isLocalQuarkSource(row) &&
                          row.displayName == profile.displayName,
                    );
              final matches = <SourceAccount>[];
              String? legacyKey;
              var awaitsLegacyUpgrade = false;
              for (final candidate in candidates) {
                token.throwIfCancelled();
                final verifier = candidate.quarkPinVerifier;
                final legacy = candidate.quarkLoginKey;
                if (isPortableQuarkPinVerifier(verifier)) {
                  if (await matchesQuarkPinVerifier(
                    verifier!,
                    profile.displayName,
                    enteredPin,
                  )) {
                    matches.add(candidate);
                  }
                } else if (legacy != null) {
                  legacyKey ??= await _quarkLoginKey(
                    profile.displayName,
                    enteredPin,
                  );
                  if (legacy == legacyKey) matches.add(candidate);
                } else if (verifier == quarkLegacyPinVerifier) {
                  awaitsLegacyUpgrade = true;
                } else if (localReconnect) {
                  matches.add(candidate);
                }
              }
              if (matches.length > 1 || localReconnect && matches.isEmpty) {
                throw const AccountException(AccountProblem.accountMismatch);
              }
              target = matches.singleOrNull;
              if (target == null &&
                  profile.accountId == null &&
                  awaitsLegacyUpgrade) {
                throw const AccountException(AccountProblem.repairRequired);
              }
              if (target != null || profile.accountId == null) {
                final verifier = target?.quarkPinVerifier;
                token.throwIfCancelled();
                pinVerifier = isPortableQuarkPinVerifier(verifier)
                    ? verifier
                    : await createQuarkPinVerifier(
                        profile.displayName,
                        enteredPin,
                      );
              }
            }
          }
          final local = target != null
              ? isLocalQuarkSource(target)
              : profile.accountId == null;
          final now = DateTime.now().toUtc();
          await accounts.connect(
            provider: CloudSourceKind.quark.id,
            name: profile.displayName,
            bundle: _quarkBundle(
              local
                  ? target?.accountId ?? 'local:${generateUuidV4()}'
                  : profile.accountId!,
              session.snapshot,
              now,
              1,
              authProfileId: local
                  ? quarkLocalAuthProfileId
                  : quarkVerifiedAuthProfileId,
            ),
            operation: token,
            reconnect: target?.id,
            quarkLoginKey: local ? target?.quarkLoginKey : null,
            quarkPinVerifier: local ? pinVerifier : null,
          );
        } on SourceException catch (error) {
          final cause = error.cause;
          final diagnostic = cause is QuarkAccountDiagnostic ? cause : null;
          final profile = diagnostic?.profileShape;
          debugPrint(
            'Quark authorization stage=${profileVerified ? 'directory' : 'account'} '
            'kind=${error.kind.name}'
            '${diagnostic == null ? '' : ' detail=${diagnostic.issue.name}'}'
            '${profile == null ? '' : ' profile=$profile'}',
          );
          rethrow;
        } finally {
          api.close();
        }
      }

      if (cookie == null) {
        await authorizeQuarkInWebView(
          cancellation: token,
          connect: connect,
          confirmAccountManually: usesLocalLogin,
        );
      } else {
        await connect(QuarkSession.fromCookieHeader(cookie), token);
      }
    });
  }

  static const _quarkLoginSecretRef = 'comicnotes/quark/local-login-key-v1';
  static final _quarkLoginSecretQueue = CommitQueue();

  static Future<String> _deviceQuarkLoginKey(
    SourceAccounts accounts,
    String nickname,
    String pin,
  ) => _quarkLoginSecretQueue.run(() async {
    const keychain = KeychainCredentialStore();
    final stored = await keychain.readSecret(_quarkLoginSecretRef);
    final List<int> key;
    if (stored == null) {
      if (accounts.records.all().any((row) => row.quarkLoginKey != null)) {
        throw const AccountException(AccountProblem.missing);
      }
      final random = Random.secure();
      key = List.generate(32, (_) => random.nextInt(256));
      await keychain.writeSecret(_quarkLoginSecretRef, base64Url.encode(key));
    } else {
      try {
        key = base64Url.decode(stored);
        if (key.length != 32) throw const FormatException();
      } on FormatException {
        throw const AccountException(AccountProblem.corrupt);
      }
    }
    return Hmac(
      sha256,
      key,
    ).convert(utf8.encode(jsonEncode([nickname, pin]))).toString();
  });

  static CredentialBundle _quarkBundle(
    String accountId,
    String snapshot,
    DateTime now,
    int revision, {
    required String authProfileId,
  }) => CredentialBundle(
    accessToken: snapshot,
    refreshToken: 'quark-cookie-session',
    receivedAt: now,
    // The cookie jar applies provider expiry; this is the Keychain envelope.
    expiresAt: now.add(const Duration(days: 1)),
    scope: 'quark.read',
    accountId: accountId,
    authProfileId: authProfileId,
    revision: revision,
  );

  static const _platform = MethodChannel('comicnotes/platform');

  Future<void> openBrowser() async {
    final current = challenge;
    if (current == null || !current.expiresAt.isAfter(DateTime.now())) return;
    try {
      final opened = await _platform.invokeMethod<bool>(
        defaultTargetPlatform == TargetPlatform.windows
            ? 'openAuthorization'
            : 'openOneDriveAuthorization',
        {'url': current.verificationUri.toString()},
      );
      if (opened == true) return;
    } catch (_) {
      // The URL stays visible so the user can open it themselves.
    }
    if (identical(current, challenge)) {
      status = tr('登录窗口未能打开，请复制下方地址。');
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
    _discard115Verification();
    _operation?.cancel();
  }

  Future<void> allowKeychainAccess(SourceAccount row) async {
    if (busy || _disposed || !needsKeychainAccess(row)) return;
    final promptOnMac = defaultTargetPlatform == TargetPlatform.macOS;
    _disconnecting = true;
    status = promptOnMac ? tr('请在 macOS 提示中允许漫笺读取登录信息。') : tr('正在重新读取本机登录信息。');
    _notify();
    try {
      if (promptOnMac) {
        await _platform.invokeMethod<void>('authorizeAccountCredentials', {
          'keys': [row.credentialRef],
        });
      }
      await accounts.restore(sourceId: row.id);
      status = accounts.registry.contains(row.id)
          ? tr('登录信息已恢复，可以浏览网盘目录。')
          : tr('连接尚未恢复，请查看状态或重新连接。');
    } catch (_) {
      status = promptOnMac
          ? tr('钥匙串访问未获允许，请解锁钥匙串后重试。')
          : tr('无法读取加密登录信息，请重新连接。');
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
      status = tr('已断开。已登记的漫画、进度和本地副本仍保留。');
    } on AccountException catch (error) {
      status = _accountMessage(error.problem);
    } catch (_) {
      status = tr('断开尚未完成，请重试。');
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
    Future<void> Function() markRepair, {
    void Function()? onRepairRequired,
  }) {
    final kind = CloudSourceKind.of(record.provider);
    if (kind == null) throw const AccountException(AccountProblem.corrupt);
    Future<void> requireRepair() async {
      await markRepair();
      onRepairRequired?.call();
    }

    if (kind == CloudSourceKind.pan115) {
      if (record.authProfileId != pan115OpenListAuthProfileId) {
        throw const AccountException(AccountProblem.configurationRequired);
      }
      final api = Pan115Api();
      final credentials = Pan115Credentials(
        initial: bundle,
        api: api,
        session: session,
        persist: save,
        markRepair: markRepair,
        onRepairRequired: onRepairRequired,
      );
      return AccountRuntime(
        Pan115StorageSource(
          id: record.id,
          displayName: record.displayName,
          api: api,
          credentials: credentials,
          session: session,
        ),
        api.close,
      );
    }
    if (kind == CloudSourceKind.quark) {
      final local = isLocalQuarkSource(record);
      if (!quarkEnabled ||
          (!local && record.authProfileId != quarkVerifiedAuthProfileId)) {
        throw const AccountException(AccountProblem.unavailable);
      }
      var revision = bundle.revision;
      final cookies = QuarkSession.restore(
        bundle.accessToken,
        onCookieChanged: (snapshot) => save(
          _quarkBundle(
            record.accountId,
            snapshot,
            DateTime.now().toUtc(),
            ++revision,
            authProfileId: record.authProfileId,
          ),
        ),
      );
      final api = QuarkApi(
        session: cookies,
        expectedAccountId: local ? null : record.accountId,
        requireVerifiedSession: local,
        compareOriginalLinkRoute: const bool.fromEnvironment(
          'MANJIAN_QUARK_LINK_COMPARISON',
        ),
        allowLegacyDownloadIdentityForComparison: const bool.fromEnvironment(
          'MANJIAN_QUARK_LINK_COMPARISON_LEGACY',
        ),
        onOriginalLinkComparison: (event) =>
            debugPrint('Quark link comparison $event'),
        onUnauthorized: () async {
          if (session.active) await requireRepair();
        },
        onFileFailure: (failure) => debugPrint(
          'Quark file stage=${failure.stage.name} kind=${failure.kind.name} '
          'http=${failure.httpStatus ?? '-'} code=${failure.providerCode ?? '-'} '
          'linkIssue=${failure.linkIssue?.name ?? '-'}',
        ),
      );
      final source = QuarkStorageSource(
        id: record.id,
        displayName: record.displayName,
        api: api,
        session: session,
        onReadSample: (sample) => debugPrint(
          'Quark ${sample.fullDownload ? 'download' : 'range'} '
          'size=${sample.totalBytes} offset=${sample.offset} '
          'bytes=${sample.bytes} requests=${sample.contentRequests} '
          'ms=${sample.elapsed.inMilliseconds}',
        ),
      );
      return AccountRuntime(source, api.close);
    }
    if (kind == CloudSourceKind.oneDrive) {
      final auth = OneDriveAuth(clientId: record.authProfileId);
      final credentials = _OneDriveCredentials(
        auth,
        bundle,
        session,
        save,
        requireRepair,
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

class _QuarkLocalLoginInput implements Exception {
  const _QuarkLocalLoginInput(this.message);
  final String message;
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
        _bundle.expiresAt?.isAfter(
              DateTime.now().add(const Duration(minutes: 1)),
            ) ==
            true) {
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
