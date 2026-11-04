import 'dart:async';

import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/account_model.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class UiModel extends AccountModel {
  int connects = 0, cancels = 0, disconnects = 0, browsers = 0, retries = 0;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      await tester.ensureVisible(find.text('断开'));
      await tester.tap(find.text('断开'));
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

    Future<void> select(String name) async {
      final dropdown = find.byWidgetPredicate(
        (widget) => widget is DropdownButtonFormField,
      );
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    await select('坚果云');
    expect(find.text('https://dav.jianguoyun.com/dav/'), findsOneWidget);
    expect(find.text('坚果云邮箱'), findsOneWidget);
    expect(find.text('服务器地址'), findsNothing);
    final password = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '应用密码',
    );
    expect(tester.widget<TextField>(password).obscureText, isTrue);

    await select('OneDrive');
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

    await select('WebDAV');
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('应用 Client ID'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'connected Nutstore opens add and reconnect drafts only on demand',
    (tester) async {
      final accounts = _configuredNutstore();
      await tester.pumpWidget(
        MaterialApp(
          home: AccountSheet(model: accounts, cloud: accounts.cloud),
        ),
      );
      await tester.tap(
        find.byWidgetPredicate((widget) => widget is DropdownButtonFormField),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('坚果云').last);
      await tester.pumpAndSettle();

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
      expect(find.text('断开此连接'), findsOneWidget);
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
      Future<void> select(String name) async {
        final dropdown = find.byWidgetPredicate(
          (widget) => widget is DropdownButtonFormField,
        );
        await tester.ensureVisible(dropdown);
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      await select('115网盘');
      expect(find.text('接入准备中'), findsOneWidget);
      expect(find.textContaining('尚未接通'), findsOneWidget);
      expect(find.text('重新授权'), findsNothing);
      expect(find.text('断开'), findsNothing);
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
      await select('百度网盘');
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
      Iterable<dynamic> actions() => items().expand(
        (item) => item['type'] == 'buttonRow'
            ? item['buttons'] as List<dynamic>
            : [item],
      );
      List<dynamic> buttonsAfterAccount() {
        final contents = items();
        final account = contents.indexWhere(
          (item) => item['type'] == 'account',
        );
        expect(account, isNonNegative);
        final row = contents[account + 1];
        expect(row['type'], 'buttonRow');
        return row['buttons'] as List<dynamic>;
      }

      await action('provider', '115');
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
      expect(buttonsAfterAccount().map((item) => item['id']), [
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
      expect(buttonsAfterAccount().map((item) => item['id']), [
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
