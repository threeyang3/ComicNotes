import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import '../features/accounts/account_model.dart';
import '../features/accounts/cloud_accounts.dart';
import '../platform/personal_baidu_configuration.dart';
import '../platform/openlist_web_authorization.dart';

/// Returns null without touching environment in Profile/Release.
DevelopmentDirectTokenExchange? developmentExchange({
  required bool debug,
  required Map<String, String> Function() environment,
  required HttpBaiduHttpTransport transport,
}) {
  if (!debug) return null;
  final env = environment();
  if (env['COMICNOTES_DEVELOPMENT_AUTH'] != '1') return null;
  return DevelopmentDirectTokenExchange(
    clientId: env['BAIDU_CLIENT_ID'] ?? '',
    secret: env['BAIDU_CLIENT_SECRET'] ?? '',
    scope: env['BAIDU_SCOPE'] ?? '',
    transport: transport,
  );
}

class _UnavailableExchange implements BaiduTokenExchange {
  _UnavailableExchange(this.profileId);
  @override
  final String profileId;
  @override
  bool get configured => false;
  Never _fail() =>
      throw const AccountException(AccountProblem.configurationRequired);
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async => _fail();
  @override
  Future<TokenResult> poll(
    DeviceChallenge device,
    CancellationToken token,
  ) async => _fail();
  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async => _fail();
  @override
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  ) async => _fail();
}

class _BaiduSessionStorageSource extends SessionStorageSource
    implements DownloadStorageSource {
  _BaiduSessionStorageSource(this._source, SourceSession session)
    : super(_source, session);

  final BaiduNetdiskStorageSource _source;

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    session.check();
    final operation = CancellationController();
    final stopSession = session.cancellation.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    try {
      operation.token.throwIfCancelled();
      await for (final chunk in _source.openDownload(
        locator,
        cancellation: operation.token,
      )) {
        operation.token.throwIfCancelled();
        yield chunk;
      }
      operation.token.throwIfCancelled();
    } finally {
      stopSession();
      stopCaller?.call();
    }
  }
}

class AccountController extends AccountModel {
  AccountController({
    required SourceAccountStore records,
    required CredentialStore credentials,
    required SourceRegistry registry,
    BaiduTokenExchange? exchange,
    PersonalBaiduConfiguration? personalConfiguration,
    AccountProblem? configurationProblem,
    Future<void> Function(Uri)? browser,
    bool? debug,
    Future<Uint8List> Function(Uri)? qrLoader,
    OpenListWebAuthorization? webAuthorization,
    bool allowDevelopmentAuthorization = true,
  }) : _personal = personalConfiguration != null,
       _configurationProblem = configurationProblem,
       _debug = debug ?? kDebugMode,
       _browser = browser ?? _openBrowser,
       _qrLoader = qrLoader,
       _webAuthorization = webAuthorization {
    final authTransport = HttpBaiduHttpTransport();
    _authTransport = authTransport;
    _exchange =
        exchange ??
        (personalConfiguration == null
            ? null
            : DevelopmentDirectTokenExchange(
                clientId: personalConfiguration.clientId,
                secret: personalConfiguration.secret,
                scope: 'basic netdisk',
                transport: authTransport,
              )) ??
        developmentExchange(
          debug: _debug && allowDevelopmentAuthorization,
          environment: () => Platform.environment,
          transport: authTransport,
        );
    if (_exchange != null) _authorization = BaiduAuthorization(_exchange!);
    _openListExchange = BaiduOpenListTokenExchange(
      transport: authTransport,
      configured: webAuthorization?.available == true,
    );
    accounts = SourceAccounts(
      records: records,
      credentials: credentials,
      registry: registry,
      providerAvailable: (provider) =>
          provider != CloudSourceKind.quark.id || quarkEnabled,
      factory: (record, bundle, session, save, repair) {
        if (record.provider != 'baidu') {
          return CloudAccounts.runtime(
            record,
            bundle,
            session,
            save,
            repair,
            onRepairRequired: () {
              if (session.active) registry.unregister(record.id);
              cloud.runtimeChanged();
            },
          );
        }
        final configured = _refreshProfile(record.authProfileId);
        final transport = HttpBaiduHttpTransport();
        final provider = RefreshingBaiduCredentialProvider(
          initial: bundle,
          exchange: configured ?? _UnavailableExchange(record.authProfileId),
          session: session,
          save: save,
          markRepair: repair,
        );
        final source = BaiduNetdiskStorageSource(
          id: record.id,
          displayName: record.displayName,
          credentials: provider,
          transport: transport,
          allowUpload:
              record.authProfileId != BaiduOpenListTokenExchange.authProfileId,
        );
        return AccountRuntime(
          _BaiduSessionStorageSource(source, session),
          () {
            source.dispose();
            provider.dispose();
            transport.dispose();
            if (identical(_providers[record.id], provider)) {
              _providers.remove(record.id);
            }
          },
          onRegister: () => _providers[record.id] = provider,
        );
      },
    );
    cloud = CloudAccounts(accounts, webAuthorization: webAuthorization);
  }
  late final SourceAccounts accounts;
  late final CloudAccounts cloud;
  late final HttpBaiduHttpTransport _authTransport;
  late BaiduTokenExchange? _exchange;
  final OpenListWebAuthorization? _webAuthorization;
  late final BaiduOpenListTokenExchange _openListExchange;
  CancellationController? _webOperation;
  BaiduTokenRefresh? _refreshProfile(String profileId) =>
      profileId == _openListExchange.profileId
      ? _openListExchange
      : _exchange?.profileId == profileId
      ? _exchange
      : null;
  BaiduAuthorization? _authorization;
  final bool _debug;
  bool _personal;
  AccountProblem? _configurationProblem;
  final Future<void> Function(Uri) _browser;
  final Map<SourceId, RefreshingBaiduCredentialProvider> _providers = {};
  AccountProblem? connectionProblemFor(SourceId id) =>
      _providers[id]?.problem ?? accounts.problems[id];
  final _profiles = <SourceId, ProviderIdentity>{};
  bool _refreshingProfiles = false;
  bool _disconnecting = false;
  final _profileCancellation = CancellationController();
  bool _alive = true;
  Iterable<SourceAccount> get _baiduRecords =>
      accounts.records.all().where((row) => row.provider == 'baidu');
  void _notify() {
    if (_alive) notifyListeners();
  }

  final Future<Uint8List> Function(Uri)? _qrLoader;
  Uint8List? _qr;
  String _qrStatus = tr('正在加载二维码…');
  @override
  Uint8List? get authorizationQr => _qr;
  @override
  String get qrStatus => _qrStatus;

  Future<void> _loadQr(AuthorizationDisplay display) async {
    try {
      final url = BaiduRequestPolicy.qrCode(display.qrCodeUrl?.toString());
      if (url == null) throw StateError('QR unavailable');
      final Uint8List bytes;
      if (_qrLoader != null) {
        bytes = await _qrLoader(url);
      } else {
        final response = await _authTransport.getJson(url);
        if (response.statusCode != 200 ||
            !(response.header('content-type') ?? '').startsWith('image/')) {
          throw StateError('QR image unavailable');
        }
        bytes = Uint8List.fromList(response.body);
      }
      if (_alive &&
          identical(_display, display) &&
          DateTime.now().isBefore(display.deadline)) {
        _qr = bytes;
        _notify();
      }
    } catch (_) {
      if (_alive && identical(_display, display)) {
        _qrStatus = tr('二维码暂不可用，请使用网页授权。');
        _notify();
      }
    }
  }

  bool restoring = true;
  bool _busy = false;
  String _status = tr('未连接');
  AuthorizationDisplay? _display;
  @override
  bool get needsRecovery =>
      _configurationProblem != null ||
      _baiduRecords.any((row) => accounts.problems.containsKey(row.id)) ||
      _providers.values.any((provider) => provider.problem != null) ||
      _baiduRecords.any(
        (record) =>
            record.lifecycle == SourceLifecycle.pending ||
            record.lifecycle == SourceLifecycle.disconnecting ||
            record.lifecycle == SourceLifecycle.repairRequired,
      );
  @override
  String get recoveryLabel =>
      _configurationProblem != null ||
          _baiduRecords.any(
            (row) =>
                accounts.problems[row.id] == AccountProblem.locked ||
                accounts.problems[row.id] == AccountProblem.denied,
          )
      ? defaultTargetPlatform == TargetPlatform.iOS
            ? tr('解锁后重试')
            : tr('允许读取本机登录信息')
      : tr('重试连接 / 保存');
  String get _restoredStatus => needsRecovery
      ? tr('登录信息需要处理，请查看下方提示')
      : _providers.isNotEmpty
      ? tr('已连接 · 登录状态会自动恢复与续期')
      : tr('未连接百度账号');
  @override
  bool get canUsePersonalAuthorization =>
      (_debug || _personal) && (_exchange?.configured ?? false);
  @override
  bool get canQuickAuthorize => _webAuthorization?.available == true;
  @override
  bool get canAuthorize => canQuickAuthorize || canUsePersonalAuthorization;
  @override
  bool canReconnect(String sourceId) {
    final row = _baiduRecords
        .where((row) => row.id.value == sourceId)
        .firstOrNull;
    if (row == null) return false;
    if (row.authProfileId == _openListExchange.profileId) {
      return canQuickAuthorize;
    }
    return canUsePersonalAuthorization &&
        row.authProfileId == _exchange?.profileId;
  }

  @override
  bool canUpgradeAuthorization(String sourceId) =>
      canQuickAuthorize &&
      _baiduRecords.any(
        (row) =>
            row.id.value == sourceId &&
            row.authProfileId != _openListExchange.profileId,
      );
  @override
  bool get busy => _busy;
  @override
  bool get authorizing =>
      _webOperation != null || (_authorization?.running ?? false);
  @override
  String get mode => _personal
      ? tr('已配置本机百度登录')
      : canQuickAuthorize
      ? tr('可通过 OpenList 登录百度网盘')
      : _configurationProblem != null
      ? _problem(_configurationProblem)!
      : !_debug
      ? tr('当前构建未启用百度网盘授权')
      : canAuthorize
      ? tr('开发授权模式')
      : tr('开发授权未启用或配置缺失');
  @override
  String get configurationHelp => _configurationProblem != null
      ? tr('本机登录配置暂时无法读取。点击「允许读取本机登录信息」，按 macOS 提示允许漫笺访问 Keychain 后重试。')
      : super.configurationHelp;
  @override
  String get status => _status;
  @override
  AuthorizationDisplay? get authorization => _display;
  @override
  List<AccountRow> get rows => [
    for (final row in _baiduRecords)
      AccountRow(
        row.id.value,
        row.displayName.trim().isEmpty
            ? trf('百度账号 {accountId}', {'accountId': row.accountId})
            : row.displayName,
        _problem(connectionProblemFor(row.id)) ??
            switch (row.lifecycle) {
              SourceLifecycle.pending => tr('连接保存待完成'),
              SourceLifecycle.configured => tr('已连接'),
              SourceLifecycle.disconnecting => tr('已禁用，凭据清理待完成'),
              SourceLifecycle.disconnected => tr('已断开'),
              SourceLifecycle.repairRequired => tr('需要修复或重新授权'),
            },
        accountId: row.accountId,
        avatarUrl: _profiles[row.id]?.avatarUrl,
      ),
  ];
  @override
  Future<void> refreshProfiles() async {
    if (!_alive || _refreshingProfiles || _busy || _disconnecting) return;
    _refreshingProfiles = true;
    try {
      for (final record in _baiduRecords) {
        if (!_alive) return;
        final provider = _providers[record.id];
        final identity = record.authProfileId == _openListExchange.profileId
            ? _openListExchange.identityFor
            : record.authProfileId == _exchange?.profileId
            ? _exchange?.identity
            : null;
        if (!record.enabled || provider == null || identity == null) continue;
        try {
          final token = await provider.accessToken();
          final profile = await identity(token, _profileCancellation.token);
          if (!_alive) return;
          final current = accounts.records
              .all()
              .where((r) => r.id == record.id)
              .firstOrNull;
          if (current == null ||
              !current.enabled ||
              current.generation != record.generation ||
              profile.id != current.accountId) {
            continue;
          }
          _profiles[record.id] = profile;
          accounts.records.save(current.change(displayName: profile.name));
        } catch (_) {
          // A profile lookup is optional: preserve the saved identity and login.
        }
      }
    } finally {
      _refreshingProfiles = false;
      _notify();
    }
  }

  static String? _problem(AccountProblem? p) => p == null
      ? null
      : switch (p) {
          AccountProblem.configurationRequired => tr('开发授权配置缺失，请检查启动配置'),
          AccountProblem.needsReauth => tr('需要重新授权'),
          AccountProblem.missing => tr('凭据不存在，请重新授权'),
          AccountProblem.locked => tr('Keychain 已锁定，请解锁后重试'),
          AccountProblem.denied => tr('授权或 Keychain 访问被拒绝'),
          AccountProblem.writeFailed => tr('Keychain 写入失败，请重试保存'),
          AccountProblem.deleteFailed => tr('已禁用，凭据尚未完全清除'),
          AccountProblem.corrupt => tr('凭据记录损坏，请重新授权'),
          AccountProblem.offline => tr('网络离线，凭据已保留'),
          AccountProblem.timeout => tr('网络超时，凭据已保留'),
          AccountProblem.accountMismatch => tr('账号不匹配，请登录原账号或另建来源'),
          AccountProblem.cancelled => tr('已取消'),
          AccountProblem.repairRequired => tr('刷新结果不确定，需要重新授权'),
          _ => tr('来源暂不可用，请重试'),
        };
  Future<void> restore() async {
    restoring = true;
    _status = tr('正在恢复来源');
    _notify();
    try {
      await accounts.restore();
      _status = _restoredStatus;
    } catch (_) {
      _status = tr('来源恢复暂不可用，本地资料库可继续使用');
    }
    restoring = false;
    cloud.runtimeChanged();
    _notify();
  }

  @override
  Future<void> connect({String? sourceId}) {
    if (sourceId == null) {
      return canQuickAuthorize ? _connectWeb() : _connectPersonal();
    }
    if (!canReconnect(sourceId)) return Future.value();
    final record = _baiduRecords.firstWhere((row) => row.id.value == sourceId);
    return record.authProfileId == _openListExchange.profileId
        ? _connectWeb(sourceId: sourceId)
        : _connectPersonal(sourceId: sourceId);
  }

  @override
  Future<void> connectPersonal() => _connectPersonal();

  @override
  Future<void> upgradeAuthorization(String sourceId) =>
      canUpgradeAuthorization(sourceId)
      ? _connectWeb(sourceId: sourceId, replaceProfile: true)
      : Future.value();

  Future<void> _connectWeb({
    String? sourceId,
    bool replaceProfile = false,
  }) async {
    if (_busy || !canQuickAuthorize) return;
    final operation = _webOperation = CancellationController();
    _busy = true;
    _status = tr('正在等待百度网页授权');
    _notify();
    try {
      final result = await _webAuthorization!.authorize(
        OpenListProvider.baidu,
        operation.token,
      );
      final identity = await _openListExchange.verify(
        result.accessToken,
        operation.token,
      );
      final row = await accounts.connect(
        provider: 'baidu',
        name: identity.name,
        bundle: CredentialBundle(
          accessToken: result.accessToken,
          refreshToken: result.refreshToken,
          receivedAt: result.receivedAt,
          expiresAt: result.expiresAt,
          scope: '',
          accountId: identity.id,
          authProfileId: _openListExchange.profileId,
          revision: 1,
        ),
        operation: operation.token,
        reconnect: sourceId == null ? null : SourceId(sourceId),
        replaceVerifiedBaiduProfile: replaceProfile,
      );
      _profiles[row.id] = identity;
      _status = tr('已连接，可以浏览百度网盘');
    } on AccountException catch (error) {
      _status = _problem(error.problem)!;
    } on SourceException catch (error) {
      _status = _problem(accountNetworkError(error).problem)!;
    } catch (_) {
      _status = tr('授权未完成，请稍后重试');
    } finally {
      _webOperation = null;
      _busy = false;
      _notify();
    }
  }

  Future<void> _connectPersonal({String? sourceId}) async {
    if (_busy || !canUsePersonalAuthorization) return;
    _busy = true;
    _status = tr('正在请求授权');
    _notify();
    try {
      await _authorization!.start(
        display: (display) {
          _display = AuthorizationDisplay(
            display.url,
            display.userCode,
            display.deadline,
            qrCodeUrl: display.qrCodeUrl,
          );
          _qr = null;
          _qrStatus = tr('正在加载二维码…');
          _status = tr('请扫码并在手机上确认百度授权');
          _notify();
          unawaited(_loadQr(_display!));
        },
        commit: (identity, bundle, operation) async {
          await accounts.connect(
            provider: 'baidu',
            name: identity.name,
            bundle: bundle,
            operation: operation,
            reconnect: sourceId == null ? null : SourceId(sourceId),
          );
        },
      );
      _status = tr('连接成功');
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } on SourceException catch (e) {
      _status = _problem(accountNetworkError(e).problem)!;
    } catch (_) {
      _status = tr('授权未完成，请重试');
    } finally {
      _busy = false;
      if (_alive) unawaited(refreshProfiles());
      _display = null;
      _qr = null;
      unawaited(_closeBrowser());
      _notify();
    }
  }

  @override
  void cancel() {
    if (!_busy) return;
    _webOperation?.cancel();
    _authorization?.cancel();
    unawaited(_closeBrowser());
    _display = null;
    _qr = null;
    _status = tr('已取消');
    _notify();
  }

  @override
  Future<void> disconnect(String sourceId) async {
    if (_disconnecting) return;
    _disconnecting = true;
    cancel();
    try {
      await accounts.disconnect(SourceId(sourceId));
      _profiles.remove(SourceId(sourceId));
      _status = tr('已从漫笺本地断开，资料保留');
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } catch (_) {
      _status = tr('断开尚未完成，请重试');
    } finally {
      _disconnecting = false;
      _notify();
    }
  }

  @override
  Future<void> retry() async {
    if (_busy) return;
    _busy = true;
    _notify();
    try {
      final reloadPersonalConfiguration = _configurationProblem != null;
      if (reloadPersonalConfiguration) {
        _busy = true;
        _status = tr('请在 macOS 提示中允许漫笺读取登录配置');
        _notify();
        final config = await PersonalBaiduConfiguration.load(
          allowInteraction: true,
        );
        if (config == null) {
          throw const AccountException(AccountProblem.configurationRequired);
        }
        _exchange = DevelopmentDirectTokenExchange(
          clientId: config.clientId,
          secret: config.secret,
          scope: 'basic netdisk',
          transport: _authTransport,
        );
        _personal = true;
        _configurationProblem = null;
        _authorization = BaiduAuthorization(_exchange!);
      }
      final deniedRecords = _baiduRecords
          .where(
            (record) =>
                record.enabled &&
                {
                  AccountProblem.locked,
                  AccountProblem.denied,
                }.contains(accounts.problems[record.id]),
          )
          .toList();
      if (deniedRecords.isNotEmpty &&
          defaultTargetPlatform == TargetPlatform.macOS) {
        _busy = true;
        _status = tr('请在 macOS 提示中允许读取已保存的百度账号');
        _notify();
        await const MethodChannel('comicnotes/platform').invokeMethod<void>(
          'authorizeAccountCredentials',
          {'keys': deniedRecords.map((r) => r.credentialRef).toList()},
        );
      }
      if (_providers.values.any((p) => p.problem != null)) {
        for (final p in _providers.values.toList()) {
          if (p.problem != null) await p.accessToken();
        }
      } else {
        for (final record in _baiduRecords) {
          if (!accounts.registry.contains(record.id) ||
              (reloadPersonalConfiguration &&
                  record.authProfileId == _exchange?.profileId)) {
            await accounts.restore(sourceId: record.id);
          }
        }
      }
      _status = _restoredStatus;
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } catch (_) {
      _status = tr('来源暂不可用');
    } finally {
      _busy = false;
    }
    _notify();
  }

  @override
  Future<void> openBrowser() async {
    final display = _display;
    if (display == null || !DateTime.now().isBefore(display.deadline)) return;
    try {
      BaiduRequestPolicy.browser(display.url);
      await _browser(display.url);
    } catch (_) {
      if (!_alive || !identical(_display, display)) return;
      _status = tr('无法打开百度登录窗口，请重试打开授权页面');
      _notify();
    }
  }

  static Future<void> _closeBrowser() async {
    try {
      await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<void>('closeAuthorization');
    } on MissingPluginException {
      // Non-macOS widget tests do not provide the native login window.
    } on PlatformException {
      // Closing a login window must not undo an already saved authorization.
    }
  }

  static Future<void> _openBrowser(Uri uri) async {
    final opened = await const MethodChannel(
      'comicnotes/platform',
    ).invokeMethod<bool>('openAuthorization', {'url': uri.toString()});
    if (opened != true) {
      throw const AccountException(AccountProblem.unavailable);
    }
  }

  @override
  void dispose() {
    cancel();
    _alive = false;
    _profileCancellation.cancel();
    accounts.dispose();
    cloud.dispose();
    _authTransport.dispose();
    super.dispose();
  }
}
