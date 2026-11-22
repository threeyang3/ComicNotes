import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/account_model.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes/platform/openlist_web_authorization.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class UiModel extends AccountModel {
  int connects = 0, cancels = 0, disconnects = 0, browsers = 0, retries = 0;
  int profileRefreshes = 0;
  String? connectedSourceId, disconnectedSourceId;
  @override
  bool canAuthorize = true;
  @override
  bool needsRecovery = true;
  @override
  bool busy = false;
  @override
  String mode = '开发授权模式';
  @override
  String status = '等待授权';
  @override
  List<AccountRow> rows = [
    const AccountRow('id', 'Synthetic', '已配置', accountId: '100'),
  ];
  @override
  AuthorizationDisplay? authorization = AuthorizationDisplay(
    Uri.parse('https://openapi.baidu.com/device'),
    'USER-CODE',
    DateTime.now().add(const Duration(minutes: 5)),
  );
  @override
  Future<void> connect({String? sourceId}) async {
    connects++;
    connectedSourceId = sourceId;
    busy = true;
    notifyListeners();
  }

  @override
  void cancel() {
    cancels++;
    busy = false;
    authorization = null;
    notifyListeners();
  }

  @override
  Future<void> disconnect(String sourceId) async {
    disconnects++;
    disconnectedSourceId = sourceId;
  }

  @override
  Future<void> retry() async {
    retries++;
  }

  @override
  Future<void> openBrowser() async {
    browsers++;
  }

  @override
  Future<void> refreshProfiles() async {
    profileRefreshes++;
  }
}

const _nutstoreSource = SourceId('nutstore-existing');
const _nutstoreEmail = 'reader@example.test';

AccountController _configuredNutstore() {
  final database = sqlite3.openInMemory();
  addTearDown(database.dispose);
  final records = SqliteSourceAccountStore(database);
  final now = DateTime.utc(2026);
  records.save(
    SourceAccount(
      id: _nutstoreSource,
      provider: 'nutstore',
      accountId: _nutstoreEmail,
      authProfileId: WebDavStorageSource.nutstoreEndpoint.toString(),
      displayName: '测试坚果云',
      credentialRef: 'comicnotes/test/nutstore',
      createdAt: now,
      updatedAt: now,
      lifecycle: SourceLifecycle.configured,
      enabled: true,
    ),
  );
  final accounts = AccountController(
    records: records,
    credentials: const KeychainCredentialStore(),
    registry: SourceRegistry(),
    debug: false,
  );
  addTearDown(accounts.dispose);
  return accounts;
}

Future<void> _selectTab(WidgetTester tester, String id) async {
  final tab = find.byKey(ValueKey('account-tab-$id'));
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'iPhone account route supports provider switching and a keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final accounts = _configuredNutstore();
      final model = UiModel()..authorization = null;
      addTearDown(model.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAccountPanel(
                  context,
                  model,
                  cloud: accounts.cloud,
                  phone: true,
                ),
                child: const Text('打开网盘账号'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开网盘账号'));
      await tester.pumpAndSettle();
      expect(find.text('网盘账号'), findsOneWidget);
      await tester.tap(find.byTooltip('选择网盘服务'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('坚果云'));
      await tester.pumpAndSettle();
      expect(find.text('测试坚果云'), findsOneWidget);

      await tester.tap(find.byTooltip('选择网盘服务'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('WebDAV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加账号'));
      await tester.pumpAndSettle();
      final address = find.widgetWithText(TextFormField, '服务器地址');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      await tester.ensureVisible(address);
      await tester.enterText(address, 'https://example.test/dav/');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('打开网盘账号'), findsOneWidget);
    },
  );

  test('C20 Release/Profile gate never reads process environment', () {
    final transport = HttpBaiduHttpTransport();
    addTearDown(transport.dispose);
    final result = developmentExchange(
      debug: false,
      environment: () => throw StateError('must not read'),
      transport: transport,
    );
    expect(result, isNull);
    expect(
      developmentExchange(
        debug: true,
        environment: () => {},
        transport: transport,
      ),
      isNull,
    );
    final configured = developmentExchange(
      debug: true,
      environment: () => {
        'COMICNOTES_DEVELOPMENT_AUTH': '1',
        'BAIDU_CLIENT_ID': 'test',
        'BAIDU_CLIENT_SECRET': 'synthetic',
        'BAIDU_SCOPE': 'basic netdisk',
      },
      transport: transport,
    );
    expect(configured?.configured, isTrue);
  });
  testWidgets(
    'C20 minimal account UI dispatches commands and sheet close cancels',
    (tester) async {
      final model = UiModel();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AccountSheet(model: model),
                ),
                child: const Text('accounts'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('accounts'));
      await tester.pumpAndSettle();
      expect(find.text('开发授权模式'), findsNothing);
      expect(find.text('授权码：USER-CODE'), findsOneWidget);
      await tester.tap(find.text('使用网页授权'));
      expect(model.browsers, 1);
      await tester.ensureVisible(find.text('重新授权'));
      await tester.tap(find.text('重新授权'));
      await tester.pump();
      expect(model.connects, 1);
      expect(model.connectedSourceId, 'id');
      await tester.ensureVisible(find.text('取消授权'));
      await tester.tap(find.text('取消授权'));
      await tester.pump();
      expect(model.cancels, 1);
      await tester.ensureVisible(find.text('断开连接'));
      await tester.tap(find.text('断开连接'));
      expect(model.disconnects, 1);
      expect(model.disconnectedSourceId, 'id');
      await tester.ensureVisible(find.text('关闭'));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(model.cancels, 2);
      model.dispose();
    },
  );
  testWidgets('healthy account does not offer recovery', (tester) async {
    final model = UiModel()
      ..authorization = null
      ..needsRecovery = false;
    await tester.pumpWidget(MaterialApp(home: AccountSheet(model: model)));
    expect(find.text('重试恢复 / 保存'), findsNothing);
    expect(find.text('百度账号 ID：100'), findsOneWidget);
    expect(find.text('开发授权模式'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  });
  testWidgets('targeted Flutter panel requires an explicit original login', (
    tester,
  ) async {
    final model = UiModel()
      ..authorization = null
      ..rows.add(
        const AccountRow('other', 'Synthetic', '已配置', accountId: '200'),
      );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                for (final id in ['id', 'missing'])
                  TextButton(
                    onPressed: () => showAccountPanel(
                      context,
                      model,
                      reconnectSource: SourceId(id),
                    ),
                    child: Text(id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('id'));
    await tester.pumpAndSettle();
    expect(model.connects, 0);
    expect(model.profileRefreshes, 0);
    expect(find.text('百度账号 ID：100'), findsOneWidget);
    expect(find.text('百度账号 ID：200'), findsNothing);
    expect(find.text('添加其他账号'), findsNothing);
    await tester.tap(find.text('重新授权'));
    await tester.pump();
    expect(model.connects, 1);
    expect(model.connectedSourceId, 'id');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('missing'));
    await tester.pumpAndSettle();
    expect(find.text('找不到这条已保存的来源，无法更新原账号的授权。'), findsOneWidget);
    expect(find.text('重新授权'), findsNothing);
    expect(find.text('添加其他账号'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(model.connects, 1);
    expect(model.profileRefreshes, 0);
    model.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets(
    'targeted native panel accepts only the original account action',
    (tester) async {
      final model = UiModel()
        ..authorization = null
        ..rows.add(
          const AccountRow('other', 'Synthetic', '已配置', accountId: '200'),
        );
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('comicnotes/panel');
      final messenger = tester.binding.defaultBinaryMessenger;
      final closed = Completer<String?>();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? closed.future : null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (current) {
              context = current;
              return const SizedBox();
            },
          ),
        ),
      );
      final showing = showAccountPanel(
        context,
        model,
        reconnectSource: const SourceId('id'),
      );
      await tester.pump();
      final items = calls.first.arguments['items'] as List<dynamic>;
      expect(items.where((item) => item['type'] == 'providerTabs'), isEmpty);
      final row = items.singleWhere((item) => item['type'] == 'account');
      expect(row['subtitle'], '百度账号 ID：100');
      expect(model.connects, 0);
      expect(model.profileRefreshes, 0);

      for (final id in ['connect', 'connect:other', 'connect:id']) {
        final dispatched = Completer<void>();
        // ignore: deprecated_member_use
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('action', {'id': id}),
          ),
          (_) => dispatched.complete(),
        );
        await tester.pump();
        await dispatched.future;
        expect(model.connects, id == 'connect:id' ? 1 : 0);
      }
      expect(model.connectedSourceId, 'id');
      closed.complete(null);
      await tester.pump();
      await showing;
      model.dispose();
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets('each new source shows the right connection fields', (
    tester,
  ) async {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final accounts = AccountController(
      records: SqliteSourceAccountStore(database),
      credentials: const KeychainCredentialStore(),
      registry: SourceRegistry(),
      debug: false,
    );
    addTearDown(accounts.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AccountSheet(model: accounts, cloud: accounts.cloud),
      ),
    );

    Future<void> addAccount(String providerId) async {
      await _selectTab(tester, providerId);
      expect(find.text('尚未连接'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.text('添加账号'));
      await tester.pumpAndSettle();
    }

    await addAccount('nutstore');
    expect(find.text('https://dav.jianguoyun.com/dav/'), findsOneWidget);
    expect(find.text('坚果云邮箱'), findsOneWidget);
    expect(find.text('服务器地址'), findsNothing);
    final password = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '应用密码',
    );
    expect(tester.widget<TextField>(password).obscureText, isTrue);

    await addAccount('onedrive');
    expect(find.text('应用 Client ID'), findsOneWidget);
    expect(find.text('应用密码'), findsNothing);
    final clientId = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == '应用 Client ID',
    );
    await tester.enterText(clientId, 'invalid-id');
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, '连接 OneDrive'),
    );
    await tester.tap(find.widgetWithText(FilledButton, '连接 OneDrive'));
    await tester.pumpAndSettle();
    expect(find.text('请填写有效的应用 Client ID。'), findsOneWidget);
    expect(accounts.accounts.records.all(), isEmpty);

    await addAccount('webdav');
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('应用 Client ID'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  const webAuthorization = OpenListWebAuthorization();
  testWidgets(
    '115 retries verification without reopening login and expires the grant',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final records = SqliteSourceAccountStore(database);
      final accounts = AccountController(
        records: records,
        credentials: const KeychainCredentialStore(),
        registry: SourceRegistry(),
        debug: false,
        webAuthorization: webAuthorization,
      );
      addTearDown(accounts.dispose);
      const channel = MethodChannel('comicnotes/web-authorization');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var authorizations = 0;
      var requests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        authorizations++;
        final fragment = base64Encode(
          utf8.encode(
            jsonEncode({
              'driver_txt': '115cloud_go',
              'access_token': 'fixture-access',
              'refresh_token': 'fixture-refresh',
            }),
          ),
        );
        return 'https://api.oplist.org/#$fragment';
      });

      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: AccountSheet(model: accounts, cloud: accounts.cloud),
          ),
        );
        await _selectTab(tester, '115');
        await tester.tap(find.text('添加账号'));
        await tester.pumpAndSettle();
        final submit = find.text('继续到115网盘');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(authorizations, 1);
        expect(requests, 1);
        expect(submit, findsNothing);
        expect(records.all(), isEmpty);

        await tester.pump(const Duration(minutes: 4));
        final retry = find.widgetWithText(FilledButton, '重试验证');
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(authorizations, 1);
        expect(requests, 2);
        expect(records.all(), isEmpty);

        final lateRetry = tester.widget<FilledButton>(retry).onPressed!;
        await tester.pump(const Duration(minutes: 1));
        expect(retry, findsNothing);
        lateRetry();
        await tester.pumpAndSettle();
        expect(find.text('这次 115 授权的验证已超时。'), findsOneWidget);
        expect(authorizations, 1);
        expect(requests, 2);
        await tester.pumpWidget(const SizedBox());
      }, createHttpClient: (_) => _Offline115Client(() => requests++));
    },
    skip: !webAuthorization.available,
  );
  testWidgets(
    '115 distinguishes a rejected callback from a failed exchange',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final records = SqliteSourceAccountStore(database);
      final accounts = AccountController(
        records: records,
        credentials: const KeychainCredentialStore(),
        registry: SourceRegistry(),
        debug: false,
        webAuthorization: webAuthorization,
      );
      addTearDown(accounts.dispose);
      const channel = MethodChannel('comicnotes/web-authorization');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var rejectCallback = true;
      const privateDetails = 'untrusted provider response';
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        if (rejectCallback) {
          throw PlatformException(
            code: 'callback_invalid',
            details: privateDetails,
          );
        }
        final fragment = base64Encode(
          utf8.encode(jsonEncode({'message_err': privateDetails})),
        );
        return 'https://api.oplist.org/#$fragment';
      });

      await tester.pumpWidget(
        MaterialApp(
          home: AccountSheet(model: accounts, cloud: accounts.cloud),
        ),
      );
      await _selectTab(tester, '115');
      await tester.tap(find.text('添加账号'));
      await tester.pumpAndSettle();
      final submit = find.text('继续到115网盘');

      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('未能接收有效的 115 授权结果。'), findsOneWidget);
      expect(records.all(), isEmpty);

      rejectCallback = false;
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('OpenList 未能交换 115 登录凭据，请稍后再试。'), findsOneWidget);
      expect(find.textContaining(privateDetails), findsNothing);
      expect(records.all(), isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
    skip: !webAuthorization.available,
  );
  testWidgets(
    'connected Nutstore opens add and reconnect drafts only on demand',
    (tester) async {
      final accounts = _configuredNutstore();
      await tester.pumpWidget(
        MaterialApp(
          home: AccountSheet(model: accounts, cloud: accounts.cloud),
        ),
      );
      await _selectTab(tester, 'nutstore');

      final username = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '坚果云邮箱',
      );
      final password = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == '应用密码',
      );
      expect(find.text('测试坚果云'), findsOneWidget);
      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('断开连接'), findsOneWidget);
      expect(username, findsNothing);
      expect(password, findsNothing);

      await tester.tap(find.text('重新连接'));
      await tester.pumpAndSettle();
      final existingUser = tester.widget<TextField>(username);
      expect(existingUser.controller!.text, _nutstoreEmail);
      expect(existingUser.readOnly, isTrue);
      await tester.enterText(password, 'discarded-draft');
      final cancel = find.widgetWithText(TextButton, '取消');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(password, findsNothing);
      expect(find.text('测试坚果云'), findsOneWidget);

      await tester.tap(find.text('添加账号'));
      await tester.pumpAndSettle();
      final newUser = tester.widget<TextField>(username);
      expect(newUser.controller!.text, isEmpty);
      expect(newUser.readOnly, isFalse);
      expect(tester.widget<TextField>(password).controller!.text, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    '115 preparation switches independently and preserves Baidu accounts',
    (tester) async {
      final model = UiModel()..busy = true;
      final rows = model.rows.toList();
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(MaterialApp(home: AccountSheet(model: model)));
      await _selectTab(tester, '115');
      expect(find.text('接入准备中'), findsOneWidget);
      expect(find.textContaining('尚未接通'), findsOneWidget);
      expect(find.text('重新授权'), findsNothing);
      expect(find.text('断开连接'), findsNothing);
      expect(find.text('授权码：USER-CODE'), findsNothing);
      expect(model.cancels, 1);
      expect(model.rows, rows);
      expect(model.connects, 0);
      expect(model.disconnects, 0);
      for (final link in {
        '复制开放平台地址': 'https://open.115.com/',
        '复制开放文档地址': 'https://open.115.com/developer-doc',
      }.entries) {
        await tester.ensureVisible(find.text(link.key));
        await tester.tap(find.text(link.key));
        await tester.pump();
        expect(copied, link.value);
        expect(find.text('已复制链接'), findsOneWidget);
      }
      await _selectTab(tester, 'baidu');
      expect(find.text('接入准备中'), findsNothing);
      expect(find.text('百度账号 ID：100'), findsOneWidget);
      await tester.ensureVisible(find.text('重新授权'));
      await tester.tap(find.text('重新授权'));
      await tester.pump();
      expect(model.connects, 1);
      expect(model.rows, rows);
      await tester.pumpWidget(const SizedBox());
      expect(model.cancels, 2);
      model.dispose();
    },
  );

  testWidgets(
    'native provider switch keeps account actions and drafts in one panel',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final closed = Completer<String?>();
      final calls = <MethodCall>[];
      String? copied;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'show') return closed.future;
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final model = UiModel()..busy = true;
      final accounts = _configuredNutstore();
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final result = showAccountPanel(context, model, cloud: accounts.cloud);
      await tester.pump();
      Future<void> action(String id, [Object? value]) async {
        final dispatched = Completer<void>();
        // ignore: deprecated_member_use
        messenger.handlePlatformMessage(
          'comicnotes/panel',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('action', {'id': id, 'value': value}),
          ),
          (_) => dispatched.complete(),
        );
        await tester.pump();
        await dispatched.future;
        await tester.pump();
      }

      List<dynamic> items() => calls.last.arguments['items'] as List<dynamic>;
      Iterable<dynamic> actions() =>
          items().expand((item) => item['buttons'] as List<dynamic>? ?? [item]);
      List<dynamic> accountActions() {
        final account = items().singleWhere(
          (item) => item['type'] == 'account',
        );
        return account['buttons'] as List<dynamic>;
      }

      final tabs = items().first;
      expect(tabs['type'], 'providerTabs');
      expect(tabs['value'], 'baidu');
      expect(
        (tabs['options'] as List).map((item) => item['value']),
        containsAll(['baidu', 'nutstore', 'onedrive', 'webdav', '115']),
      );

      await action('provider', '115');
      expect(items().first['value'], '115');
      expect(items().any((item) => item['label'] == '接入准备中'), isTrue);
      expect(
        actions().any(
          (item) => item['id'] == 'connect' || item['id'] == 'disconnect:id',
        ),
        isFalse,
      );
      expect(model.cancels, 1);
      await action('connect');
      await action('disconnect:id');
      expect(model.connects, 0);
      expect(model.disconnects, 0);
      await action('115:platform');
      expect(copied, 'https://open.115.com/');
      await action('115:docs');
      expect(copied, 'https://open.115.com/developer-doc');
      await action('provider', 'baidu');
      expect(accountActions().map((item) => item['id']), [
        'connect:id',
        'disconnect:id',
      ]);
      expect(items().any((item) => item['label'] == '接入准备中'), isFalse);
      await action('connect:id');
      expect(model.connectedSourceId, 'id');
      await action('cancel');
      expect(model.cancels, 2);
      await action('disconnect:id');
      expect(model.disconnectedSourceId, 'id');

      await action('provider', 'nutstore');
      final account = items().singleWhere((item) => item['type'] == 'account');
      expect(account['label'], '测试坚果云');
      expect(account['status'], '已连接');
      expect(accountActions().map((item) => item['id']), [
        'cloud:edit:${_nutstoreSource.value}',
        'cloud:disconnect:${_nutstoreSource.value}',
      ]);
      bool hasItem(String id) => actions().any((item) => item['id'] == id);
      expect(hasItem('cloud:new'), isTrue);
      expect(hasItem('password'), isFalse);
      await action('cloud:edit:${_nutstoreSource.value}');
      final user = items().singleWhere((item) => item['id'] == 'username');
      expect(user['value'], _nutstoreEmail);
      expect(user['enabled'], isFalse);
      expect(
        actions().singleWhere(
          (item) => item['id'] == 'cloud:submit',
        )['submitFields'],
        isTrue,
      );
      await action('cloud:cancel');
      expect(hasItem('password'), isFalse);
      await action('cloud:new');
      expect(
        items().singleWhere((item) => item['id'] == 'username')['value'],
        isEmpty,
      );

      expect(calls.where((call) => call.method == 'show'), hasLength(1));
      expect(model.rows.single.accountId, '100');
      closed.complete(null);
      await tester.pump();
      await result;
      expect(model.cancels, 3);
      model.dispose();
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets('C20 release mode explains disabled authorization', (
    tester,
  ) async {
    final model = UiModel()
      ..canAuthorize = false
      ..authorization = null
      ..mode = '发行认证方案尚未配置，授权入口关闭';
    await tester.pumpWidget(MaterialApp(home: AccountSheet(model: model)));
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '添加其他账号'),
    );
    expect(button.onPressed, isNull);
    expect(find.textContaining('发行认证方案'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  });
  testWidgets('authorization code copy and expired actions', (tester) async {
    final model = UiModel()..rows = [];
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(MaterialApp(home: AccountSheet(model: model)));
    await tester.tap(find.text('复制授权码'));
    await tester.pump();
    expect(copied, 'USER-CODE');
    expect(find.text('已复制授权码'), findsOneWidget);
    model.authorization = AuthorizationDisplay(
      Uri.parse('https://openapi.baidu.com/device'),
      'EXPIRED',
      DateTime.now().subtract(const Duration(seconds: 1)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('授权码已过期，请重新连接。'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '使用网页授权'))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  });
  const channel = MethodChannel('comicnotes/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  for (final code in [
    'locked',
    'denied',
    'corrupt',
    'writeFailed',
    'deleteFailed',
  ]) {
    test(
      'C16 Keychain platform $code is typed and no raw details escape',
      () async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => throw PlatformException(
            code: code,
            message: 'synthetic-secret',
            details: 'private',
          ),
        );
        try {
          await const KeychainCredentialStore().read('comicnotes/test');
          fail('must fail');
        } on AccountException catch (e) {
          expect(e.problem.name, code);
          expect(e.toString(), isNot(contains('synthetic-secret')));
        }
      },
    );
  }
  test('C16 Keychain absent differs from corrupt record', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(
      await const KeychainCredentialStore().read('comicnotes/test'),
      isNull,
    );
    messenger.setMockMethodCallHandler(channel, (_) async => 'not-json');
    await expectLater(
      const KeychainCredentialStore().read('comicnotes/test'),
      throwsA(
        isA<AccountException>().having(
          (e) => e.problem,
          'problem',
          AccountProblem.corrupt,
        ),
      ),
    );
  });
}

final class _Offline115Client implements HttpClient {
  _Offline115Client(this.recordRequest);

  final void Function() recordRequest;

  @override
  set autoUncompress(bool value) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    expect(url.host, 'proapi.115.com');
    recordRequest();
    throw const SocketException('fixture offline');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
