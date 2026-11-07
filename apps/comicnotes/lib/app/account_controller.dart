import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import '../features/accounts/account_model.dart';
import '../features/accounts/cloud_accounts.dart';
import '../platform/personal_baidu_configuration.dart';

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
  }) : _personal = personalConfiguration != null,
       _configurationProblem = configurationProblem,
       _debug = debug ?? kDebugMode,
       _browser = browser ?? _openBrowser,
       _qrLoader = qrLoader {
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
          debug: _debug,
          environment: () => Platform.environment,
          transport: authTransport,
        );
    if (_exchange != null) _authorization = BaiduAuthorization(_exchange!);
    accounts = SourceAccounts(
      records: records,
      credentials: credentials,
      registry: registry,
      providerAvailable: (provider) =>
          provider != CloudSourceKind.quark.id || quarkExperimentEnabled,
      factory: (record, bundle, session, save, repair) {
        if (record.provider != 'baidu') {
          return CloudAccounts.runtime(record, bundle, session, save, () async {
            await repair();
            if (session.active) registry.unregister(record.id);
            cloud.runtimeChanged();
          });
        }
        final configured = _exchange;
        final transport = HttpBaiduHttpTransport();
        final provider = RefreshingBaiduCredentialProvider(
          initial: bundle,
          exchange: configured?.profileId == record.authProfileId
              ? configured!
              : _UnavailableExchange(record.authProfileId),
          session: session,
          save: save,
          markRepair: repair,
        );
        _providers[record.id] = provider;
        final source = BaiduNetdiskStorageSource(
          id: record.id,
          displayName: record.displayName,
          credentials: provider,
          transport: transport,
        );
        return AccountRuntime(SessionStorageSource(source, session), () {
          source.dispose();
          provider.dispose();
          transport.dispose();
          _providers.remove(record.id);
        });
      },
    );
    cloud = CloudAccounts(accounts);
  }
  late final SourceAccounts accounts;
  late final CloudAccounts cloud;
  late final HttpBaiduHttpTransport _authTransport;
  late BaiduTokenExchange? _exchange;
  BaiduAuthorization? _authorization;
  final bool _debug;
  bool _personal;
  AccountProblem? _configurationProblem;
  final Future<void> Function(Uri) _browser;
  final Map<SourceId, RefreshingBaiduCredentialProvider> _providers = {};
  final _profiles = <SourceId, ProviderIdentity>{};
  bool _refreshingProfiles = false;
  bool _alive = true;
  Iterable<SourceAccount> get _baiduRecords =>
      accounts.records.all().where((row) => row.provider == 'baidu');
  void _notify() {
    if (_alive) notifyListeners();
  }

  final Future<Uint8List> Function(Uri)? _qrLoader;
  Uint8List? _qr;
  String _qrStatus = '正在加载二维码…';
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
        _qrStatus = '二维码暂不可用，请使用网页授权。';
        _notify();
      }
    }
  }

  bool restoring = true;
  bool _busy = false;
  String _status = '未连接';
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
      ? '允许读取本机登录信息'
      : '重试连接 / 保存';
  String get _restoredStatus => needsRecovery
      ? '登录信息需要处理，请查看下方提示'
      : _providers.isNotEmpty
      ? '已连接 · 登录状态会自动恢复与续期'
      : '未连接百度账号';
  @override
  bool get canAuthorize =>
      (_debug || _personal) && (_exchange?.configured ?? false);
  @override
  bool get busy => _busy;
  @override
  bool get authorizing => _authorization?.running ?? false;
  @override
  String get mode => _personal
      ? '已配置本机百度登录'
      : _configurationProblem != null
      ? _problem(_configurationProblem)!
      : !_debug
      ? '发行认证方案尚未配置，授权入口关闭'
      : canAuthorize
      ? '开发授权模式'
      : '开发授权未启用或配置缺失';
  @override
  String get configurationHelp => _configurationProblem != null
      ? '本机登录配置暂时无法读取。点击「允许读取本机登录信息」，按 macOS 提示允许漫笺访问 Keychain 后重试。'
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
            ? '百度账号 ${row.accountId}'
            : row.displayName,
        _problem(_providers[row.id]?.problem ?? accounts.problems[row.id]) ??
            switch (row.lifecycle) {
              SourceLifecycle.pending => '连接保存待完成',
              SourceLifecycle.configured => '已连接',
              SourceLifecycle.disconnecting => '已禁用，凭据清理待完成',
              SourceLifecycle.disconnected => '已断开',
              SourceLifecycle.repairRequired => '需要修复或重新授权',
            },
        accountId: row.accountId,
        avatarUrl: _profiles[row.id]?.avatarUrl,
      ),
  ];
  @override
  Future<void> refreshProfiles() async {
    if (_refreshingProfiles || _busy || _exchange == null) return;
    _refreshingProfiles = true;
    try {
      for (final record in _baiduRecords) {
        final provider = _providers[record.id];
        if (!record.enabled || provider == null) continue;
        try {
          final token = await provider.accessToken();
          final profile = await _exchange!.identity(
            token,
            CancellationController().token,
          );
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
          AccountProblem.configurationRequired => '开发授权配置缺失，请检查启动配置',
          AccountProblem.needsReauth => '需要重新授权',
          AccountProblem.missing => '凭据不存在，请重新授权',
          AccountProblem.locked => 'Keychain 已锁定，请解锁后重试',
          AccountProblem.denied => '授权或 Keychain 访问被拒绝',
          AccountProblem.writeFailed => 'Keychain 写入失败，请重试保存',
          AccountProblem.deleteFailed => '已禁用，凭据尚未完全清除',
          AccountProblem.corrupt => '凭据记录损坏，请重新授权',
          AccountProblem.offline => '网络离线，凭据已保留',
          AccountProblem.timeout => '网络超时，凭据已保留',
          AccountProblem.accountMismatch => '账号不匹配，请登录原账号或另建来源',
          AccountProblem.cancelled => '已取消',
          AccountProblem.repairRequired => '刷新结果不确定，需要重新授权',
          _ => '来源暂不可用，请重试',
        };
  Future<void> restore() async {
    restoring = true;
    _status = '正在恢复来源';
    _notify();
    try {
      await accounts.restore();
      _status = _restoredStatus;
    } catch (_) {
      _status = '来源恢复暂不可用，本地资料库可继续使用';
    }
    restoring = false;
    cloud.runtimeChanged();
    _notify();
  }

  @override
  Future<void> connect({String? sourceId}) async {
    if (_busy || !canAuthorize) return;
    _busy = true;
    _status = '正在请求授权';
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
          _qrStatus = '正在加载二维码…';
          _status = '请扫码并在手机上确认百度授权';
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
      _status = '连接成功';
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } on SourceException catch (e) {
      _status = _problem(accountNetworkError(e).problem)!;
    } catch (_) {
      _status = '授权未完成，请重试';
    } finally {
      _busy = false;
      unawaited(refreshProfiles());
      _display = null;
      _qr = null;
      unawaited(_closeBrowser());
      _notify();
    }
  }

  @override
  void cancel() {
    if (!_busy) return;
    _authorization?.cancel();
    unawaited(_closeBrowser());
    _display = null;
    _qr = null;
    _status = '已取消';
    _notify();
  }

  @override
  Future<void> disconnect(String sourceId) async {
    cancel();
    try {
      await accounts.disconnect(SourceId(sourceId));
      _status = '已从漫笺本地断开，资料保留';
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } catch (_) {
      _status = '断开尚未完成，请重试';
    }
    _notify();
  }

  @override
  Future<void> retry() async {
    if (_busy) return;
    _busy = true;
    _notify();
    try {
      if (_configurationProblem != null) {
        _busy = true;
        _status = '请在 macOS 提示中允许漫笺读取登录配置';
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
      if (deniedRecords.isNotEmpty) {
        _busy = true;
        _status = '请在 macOS 提示中允许读取已保存的百度账号';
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
        await accounts.restore();
      }
      _status = _restoredStatus;
    } on AccountException catch (e) {
      _status = _problem(e.problem)!;
    } catch (_) {
      _status = '来源暂不可用';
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
      _status = '无法打开百度登录窗口，请重试打开授权页面';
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
    cloud.dispose();
    _authTransport.dispose();
    super.dispose();
  }
}
