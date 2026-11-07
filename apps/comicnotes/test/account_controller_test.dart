import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:flutter_test/flutter_test.dart';

class Records implements SourceAccountStore {
  final rows = <SourceId, SourceAccount>{};
  @override
  List<SourceAccount> all() => rows.values.toList();
  @override
  void save(SourceAccount a) {
    rows[a.id] = a;
  }
}

class Credentials implements CredentialStore {
  final data = <String, CredentialBundle>{};
  AccountProblem? error;
  @override
  Future<CredentialBundle?> read(String ref) async {
    if (error != null) throw AccountException(error!);
    return data[ref];
  }

  @override
  Future<void> write(String ref, CredentialBundle value) async {
    data[ref] = value;
  }

  @override
  Future<void> delete(String ref) async {
    data.remove(ref);
  }
}

class Exchange implements BaiduTokenExchange {
  @override
  bool get configured => true;
  @override
  String get profileId => 'development:fixture';
  int begins = 0;
  ProviderIdentity profile = const ProviderIdentity('100', 'Fixture');
  bool profileFails = false;
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async {
    begins++;
    return DeviceChallenge(
      code: 'private-device',
      userCode: 'PUBLIC-CODE',
      url: Uri.parse('https://openapi.baidu.com/oauth/2.0/device'),
      deadline: DateTime.now().add(const Duration(minutes: 1)),
      interval: Duration.zero,
    );
  }

  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) async => TokenResult(
    'private-access',
    'private-refresh',
    'basic netdisk',
    DateTime.now(),
    DateTime.now().add(const Duration(hours: 1)),
  );
  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async => throw StateError('unexpected refresh');
  @override
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  ) async {
    if (profileFails) throw StateError('offline');
    return profile;
  }
}

class QrExchange extends Exchange {
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async =>
      DeviceChallenge(
        code: 'private-device',
        userCode: 'PUBLIC-CODE',
        url: Uri.parse('https://openapi.baidu.com/device'),
        qrCodeUrl: Uri.parse(
          'https://openapi.baidu.com/device/qrcode/fixture/code',
        ),
        deadline: DateTime.now().add(const Duration(minutes: 1)),
        interval: Duration.zero,
      );
  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) => token.wait(Completer<TokenResult>().future);
}

class _QuarkLoginTransport implements QuarkTransport {
  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    final cookie = headers['Cookie'];
    final Object data = switch (uri.path) {
      '/account/info' => {
        'success': true,
        'data': {
          'nickname': '同名读者',
          if (cookie == 'session=verified') 'uid': 'verified-fixture-account',
        },
      },
      '/1/clouddrive/file/sort' => {
        'code': 0,
        'data': {'list': []},
      },
      _ => throw StateError('Unexpected Quark request'),
    };
    return QuarkResponse(
      statusCode: 200,
      body: Stream.value(utf8.encode(jsonEncode(data))),
    );
  }

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Quark without a UID creates separate local sources and cannot replace one',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry();
      final accounts = SourceAccounts(
        records: records,
        credentials: credentials,
        registry: registry,
        factory: CloudAccounts.runtime,
      );
      final cloud = CloudAccounts(
        accounts,
        quarkTransport: _QuarkLoginTransport.new,
      );
      addTearDown(cloud.dispose);
      addTearDown(() async {
        for (final row in records.all()) {
          await accounts.disconnect(row.id);
        }
      });

      expect(await cloud.connectQuark(cookie: 'session=first'), isTrue);
      final first = records.all().single;
      final firstCredential = credentials.data[first.credentialRef];
      expect(isLocalQuarkSource(first), isTrue);
      expect(registry.contains(first.id), isTrue);
      expect(first.displayName, '同名读者');
      expect(
        await cloud.connectQuark(cookie: 'session=second', reconnect: first.id),
        isFalse,
      );
      expect(records.all(), [first]);
      expect(credentials.data[first.credentialRef], same(firstCredential));

      expect(await cloud.connectQuark(cookie: 'session=second'), isTrue);
      final second = records.all().singleWhere((row) => row.id != first.id);
      expect(second.displayName, first.displayName);
      expect(second.accountId, isNot(first.accountId));
      expect(second.credentialRef, isNot(first.credentialRef));
      expect(credentials.data[first.credentialRef], same(firstCredential));

      expect(await cloud.connectQuark(cookie: 'session=verified'), isTrue);
      final verified = records.all().singleWhere(
        (row) => !isLocalQuarkSource(row),
      );
      expect(
        await cloud.connectQuark(
          cookie: 'session=second',
          reconnect: verified.id,
        ),
        isFalse,
      );
      expect(
        await cloud.connectQuark(
          cookie: 'session=verified',
          reconnect: verified.id,
        ),
        isTrue,
      );
      expect(records.all(), hasLength(3));
    },
    skip: !quarkExperimentEnabled ? 'Requires MANJIAN_QUARK_EXPERIMENT' : false,
  );

  test(
    'restores WebDAV and OneDrive separately from Baidu and revokes a disconnected source',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry();
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        debug: false,
      );
      addTearDown(controller.dispose);
      final now = DateTime.now().toUtc();
      final nutstore = await controller.accounts.connect(
        provider: 'nutstore',
        name: '漫画目录',
        bundle: CredentialBundle(
          accessToken: 'test-app-password',
          refreshToken: 'webdav',
          scope: 'webdav.read',
          accountId: 'reader@example.test',
          authProfileId: 'https://dav.jianguoyun.com/dav/',
          revision: 1,
          receivedAt: now,
          expiresAt: now.add(const Duration(hours: 1)),
        ),
        operation: CancellationController().token,
      );
      final oneDrive = await controller.accounts.connect(
        provider: 'onedrive',
        name: 'OneDrive',
        bundle: CredentialBundle(
          accessToken: 'test-access',
          refreshToken: 'test-refresh',
          scope: 'Files.Read offline_access',
          accountId: 'fixture-drive',
          authProfileId: '12345678-1234-1234-1234-123456789abc',
          revision: 1,
          receivedAt: now,
          expiresAt: now.add(const Duration(hours: 1)),
        ),
        operation: CancellationController().token,
      );
      final previousSession = SourceBinding(
        registry,
        registry.require(nutstore.id),
      );
      await controller.restore();
      expect(previousSession.check, throwsA(isA<SourceException>()));
      expect(registry.require(nutstore.id), isA<WebDavStorageSource>());
      expect(registry.require(oneDrive.id), isA<SessionStorageSource>());
      expect(controller.rows, isEmpty);
      expect(
        controller.cloud.rows(CloudSourceKind.nutstore).single.id,
        nutstore.id,
      );
      expect(
        controller.cloud.rows(CloudSourceKind.oneDrive).single.id,
        oneDrive.id,
      );
      await controller.cloud.disconnect(nutstore.id);
      expect(registry.contains(nutstore.id), isFalse);
      expect(credentials.data.containsKey(nutstore.credentialRef), isFalse);
      expect(registry.contains(oneDrive.id), isTrue);
      expect(
        records.rows[nutstore.id]?.lifecycle,
        SourceLifecycle.disconnected,
      );
      await controller.cloud.disconnect(oneDrive.id);
    },
  );
  test(
    'QR loads in app, web is explicit, cancel clears image and pending login',
    () async {
      var browsers = 0;
      final controller = AccountController(
        records: Records(),
        credentials: Credentials(),
        registry: SourceRegistry(),
        exchange: QrExchange(),
        debug: true,
        browser: (_) async {
          browsers++;
        },
        qrLoader: (_) async => Uint8List.fromList([1, 2, 3]),
      );
      addTearDown(controller.dispose);
      final pending = controller.connect();
      await Future<void>.delayed(Duration.zero);
      expect(controller.authorizationQr, [1, 2, 3]);
      expect(browsers, 0);
      await controller.openBrowser();
      expect(browsers, 1);
      controller.cancel();
      await pending;
      expect(controller.authorizationQr, isNull);
      expect(controller.authorization, isNull);
      expect(controller.busy, isFalse);
    },
  );
  test(
    'profile refresh updates saved name, checks identity and tolerates offline',
    () async {
      final records = Records();
      final exchange = Exchange();
      final controller = AccountController(
        records: records,
        credentials: Credentials(),
        registry: SourceRegistry(),
        exchange: exchange,
        debug: true,
      );
      addTearDown(controller.dispose);
      await controller.connect();
      await Future<void>.delayed(Duration.zero);
      exchange.profile = const ProviderIdentity('100', '更新的昵称');
      await controller.refreshProfiles();
      expect(records.all().single.displayName, '更新的昵称');
      expect(controller.rows.single.accountId, '100');
      exchange.profile = const ProviderIdentity('200', '其他账号');
      await controller.refreshProfiles();
      expect(records.all().single.displayName, '更新的昵称');
      exchange.profileFails = true;
      await controller.refreshProfiles();
      expect(records.all().single.enabled, isTrue);
      expect(records.all().single.displayName, '更新的昵称');
    },
  );
  test(
    'explicit retry restores an account after Keychain access consent',
    () async {
      final records = Records(), credentials = Credentials();
      final registry = SourceRegistry();
      final exchange = Exchange();
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: exchange,
        debug: true,
      );
      addTearDown(controller.dispose);
      await controller.connect();
      credentials.error = AccountProblem.denied;
      await controller.restore();
      expect(registry.contains(records.all().single.id), isFalse);
      expect(controller.needsRecovery, isTrue);
      expect(controller.recoveryLabel, '允许读取本机登录信息');
      expect(controller.status, isNot(contains('恢复完成')));
      const channel = MethodChannel('comicnotes/platform');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'closeAuthorization') return null;
        expect(call.method, 'authorizeAccountCredentials');
        expect(call.arguments['keys'], [records.all().single.credentialRef]);
        credentials.error = null;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await controller.retry();
      expect(registry.contains(records.all().single.id), isTrue);
      expect(exchange.begins, 1);
      expect(controller.needsRecovery, isFalse);
      expect(controller.status, contains('已连接'));
    },
  );

  test(
    'C20 real controller connects restores and disconnects with safe presentation',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry([const LocalStorageSource()]);
      final exchange = Exchange();
      var browsers = 0;
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: exchange,
        debug: true,
        browser: (_) async {
          browsers++;
        },
      );
      addTearDown(controller.dispose);
      final snapshots = <String>[];
      controller.addListener(() {
        snapshots.add(
          '${controller.status} ${controller.rows.map((r) => r.status).join()} ${controller.authorization?.code}',
        );
      });
      await controller.connect();
      final row = records.all().single;
      expect(controller.status, '连接成功');
      controller.cancel(); // Closing an idle account sheet must retain success.
      expect(controller.status, '连接成功');
      expect(registry.contains(row.id), isTrue);
      expect(browsers, 0);
      expect(exchange.begins, 1);
      await controller.restore();
      expect(records.all().single.id, row.id);
      expect(registry.contains(row.id), isTrue);
      expect(exchange.begins, 1);
      await controller.disconnect(row.id.value);
      expect(registry.contains(row.id), isFalse);
      expect(credentials.data, isEmpty);
      await controller.restore();
      expect(registry.contains(row.id), isFalse);
      expect(registry.contains(const SourceId('local')), isTrue);
      for (final text in snapshots) {
        expect(text, isNot(contains('private-')));
      }
    },
  );
  test(
    'C17 controller startup locked store leaves local source available without browser',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry([const LocalStorageSource()]);
      var browsers = 0;
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: Exchange(),
        debug: true,
        browser: (_) async {
          browsers++;
        },
      );
      addTearDown(controller.dispose);
      await controller.connect();
      expect(browsers, 0);
      credentials.error = AccountProblem.locked;
      await controller.restore();
      expect(browsers, 0); // Restore never opens another login window.
      expect(controller.rows.single.status, contains('Keychain 已锁定'));
      expect(registry.contains(const SourceId('local')), isTrue);
      expect(credentials.data, isNotEmpty);
    },
  );
}
