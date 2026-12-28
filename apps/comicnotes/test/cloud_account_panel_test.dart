import 'dart:async';

import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_account_panel.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _password = ' example pass ';
const _invite = '0123456789abcdef0123456789abcdef';
const _email = 'reader@example.test';
const _replacement = 'other@example.test';
const _code = '012345';
const _here = (
  id: 'local',
  platform: 'macos',
  createdAt: 1,
  expiresAt: 500,
  current: true,
);
const _other = (
  id: 'remote',
  platform: 'ios',
  createdAt: 1,
  expiresAt: 500,
  current: false,
);

class _Account extends ChangeNotifier implements CloudAccount {
  @override
  bool libraryAvailable = false;
  @override
  bool autoLibrary = false;
  @override
  bool needsLibraryConsent = false;
  @override
  String? libraryUsage;
  @override
  DateTime? lastLibrarySync;
  @override
  Future<void> setAutoLibrary(
    bool enabled, {
    bool useLocalSettings = false,
  }) async {
    autoLibrary = enabled;
    notifyListeners();
  }

  final libraryCalls = <bool>[];
  @override
  Future<void> syncLibrary({required bool useLocalSettings}) async {
    libraryCalls.add(useLocalSettings);
  }

  @override
  CloudSyncReport? syncReport;
  @override
  String? username;
  @override
  bool get signedIn => username != null;
  @override
  bool busy = false;
  @override
  String? error;
  @override
  bool autoSync = false;
  @override
  bool canRetryRestore = false;
  @override
  DateTime? lastSync;
  int deletions = 0;
  @override
  bool emailEnabled = false;
  @override
  bool inviteRequired = true;
  @override
  String? email;
  @override
  List<CloudDevice> devices = [];
  int options = 0;
  int security = 0;
  int resets = 0;
  final requests = <String>[];
  final revoked = <String>[];
  Completer<String?>? sending;

  @override
  Future<void> loadOptions() async {
    options++;
  }

  @override
  Future<void> loadSecurity() async {
    if (security++ == 0) devices = [_here, _other];
    notifyListeners();
  }

  @override
  Future<void> requestCode(
    String purpose,
    String email, {
    String? invite,
    String? password,
  }) async {
    expect(
      email,
      purpose == 'bind' && this.email != null ? _replacement : _email,
    );
    expect(invite, purpose == 'register' && inviteRequired ? _invite : null);
    expect(password, purpose == 'bind' ? _password : null);
    requests.add(purpose);
    busy = true;
    error = null;
    notifyListeners();
    error = await sending?.future;
    busy = false;
    notifyListeners();
  }

  @override
  Future<void> registerEmail(
    String name,
    String password,
    String invite,
    String address,
    String code,
  ) async {
    expect(invite, inviteRequired ? _invite : '');
    expect((address, code), (_email, _code));
    email = address;
    await signIn(name, password);
  }

  @override
  Future<void> signInWithCode(String address, String code) async {
    expect((address, code), (_email, _code));
    username = 'reader_1';
    email = address;
    notifyListeners();
  }

  @override
  Future<void> resetPassword(
    String address,
    String code,
    String password,
  ) async {
    expect((address, code, password), (_email, _code, _password));
    resets++;
    notifyListeners();
  }

  @override
  Future<void> bindEmail(String address, String code, String password) async {
    expect(
      (address, code, password),
      (email == null ? _email : _replacement, _code, _password),
    );
    email = address;
    devices = [_here];
    notifyListeners();
  }

  @override
  Future<void> revokeDevice(String id) async {
    revoked.add(id);
    devices.removeWhere((device) => device.id == id);
    notifyListeners();
  }

  void updateOptions(bool enabled) {
    emailEnabled = enabled;
    notifyListeners();
  }

  @override
  Future<void> restore() async {
    canRetryRestore = false;
    error = null;
    username = 'restored-user';
    notifyListeners();
  }

  @override
  Future<void> register(String name, String password, String invite) async {
    expect(invite, _invite);
    await signIn(name, password);
  }

  @override
  Future<void> signIn(String name, String password) async {
    expect(name, anyOf('reader_1', _email));
    expect(password, _password);
    username = 'reader_1';
    if (name == _email) email = name;
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    username = null;
    email = null;
    devices = [];
    canRetryRestore = false;
    error = null;
    autoSync = false;
    lastSync = null;
    notifyListeners();
  }

  @override
  Future<void> deleteAccount(String password) async {
    expect(password, _password);
    deletions++;
    await signOut();
  }

  @override
  Future<void> syncNow() async {
    lastSync = DateTime(2026, 12, 12, 17, 42);
    syncReport = const CloudSyncReport(
      phase: CloudSyncPhase.complete,
      total: 2,
      sent: 2,
      merged: 1,
    );
    notifyListeners();
  }

  @override
  Future<void> setAutoSync(bool enabled) async {
    autoSync = enabled;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<BuildContext> _home(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: CNTheme.light(), home: const Scaffold()),
  );
  return tester.element(find.byType(Scaffold));
}

extension on WidgetTester {
  Future<void> tapLabel(String label) async {
    final button = find.text(label);
    await ensureVisible(button);
    await tap(button);
    await pumpAndSettle();
  }

  Future<void> fill(int index, String value) async {
    final field = find.byType(TextField).at(index);
    await ensureVisible(field);
    await enterText(field, value);
    await pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'library data requires a separate confirmation and preference choice',
    (tester) async {
      final account = _Account()
        ..username = 'reader_1'
        ..libraryAvailable = true
        ..needsLibraryConsent = true;
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      expect(find.textContaining('原自动同步已暂停'), findsOneWidget);
      await tester.tapLabel('同步书库与个人资料…');
      expect(find.textContaining('在线收藏与历史'), findsOneWidget);
      expect(find.textContaining('OPDS 服务名称、目录地址'), findsOneWidget);
      expect(account.autoLibrary, isFalse);
      await tester.tapLabel('自动同步书库与个人资料');
      expect(account.autoLibrary, isTrue);
      expect(account.autoSync, isFalse);
      await tester.tapLabel('返回');
      expect(account.libraryCalls, isEmpty);
      await tester.tapLabel('同步书库与个人资料…');
      await tester.tapLabel('改用本机偏好…');
      await tester.tapLabel('合并并上传本机偏好');
      expect(account.libraryCalls, [true]);
      await tester.tapLabel('同步书库与个人资料…');
      await tester.tapLabel('合并并采用云端偏好');
      expect(account.libraryCalls, [true, false]);
      await tester.tapLabel('关闭');
      await closed;
    },
  );
  for (final retry in [true, false]) {
    testWidgets(
      'interrupted restore protects the saved session (retry = $retry)',
      (tester) async {
        final account = _Account()
          ..canRetryRestore = true
          ..error = 'offline';
        addTearDown(account.dispose);
        final closed = showCloudAccountPanel(await _home(tester), account);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(find.text('注册新账号'), findsNothing);
        expect(find.text('offline'), findsOneWidget);
        await tester.tap(find.text(retry ? '重试恢复登录' : '退出本机登录'));
        await tester.pumpAndSettle();
        expect(account.canRetryRestore, isFalse);
        expect(account.signedIn, retry);
        expect(find.text('offline'), findsNothing);
        expect(
          find.text('restored-user'),
          retry ? findsOneWidget : findsNothing,
        );
        expect(find.text('注册新账号'), retry ? findsNothing : findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        await closed;
      },
    );
  }

  testWidgets(
    'narrow dialog validates registration, syncs and requires a fresh password before deletion',
    (tester) async {
      tester.view.physicalSize = const Size(390, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final account = _Account();
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      final tap = tester.tapLabel;
      final enter = tester.fill;
      final fields = find.byType(TextField);
      expect(account.options, 1);
      expect(find.text('验证码登录'), findsNothing);
      expect(find.text('忘记密码？'), findsNothing);
      await tap('注册新账号');
      expect(find.text('使用邮箱注册'), findsNothing);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(fields, findsNWidgets(4));
      for (final i in [1, 2, 3]) {
        expect(tester.widget<TextField>(fields.at(i)).obscureText, isTrue);
      }
      await enter(0, '-Wrong');
      await tap('注册并登录');
      expect(find.textContaining('用户名须以'), findsOneWidget);
      await enter(0, 'Reader_1');
      await enter(1, 'short');
      await tap('注册并登录');
      expect(find.textContaining('密码长度应为'), findsOneWidget);
      await enter(1, 'e\u0301' * 6);
      await tap('注册并登录');
      expect(find.textContaining('密码长度应为'), findsOneWidget);
      await enter(1, _password);
      await tap('注册并登录');
      expect(find.text('两次输入的密码不一致。'), findsOneWidget);
      await enter(2, _password);
      await tap('注册并登录');
      expect(find.textContaining('请输入完整的'), findsOneWidget);
      expect(account.signedIn, isFalse);
      await enter(3, ' $_invite ');
      await tap('注册并登录');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(fields, findsNothing);
      expect(find.text('reader_1'), findsOneWidget);
      expect(find.textContaining('不上传书名'), findsOneWidget);
      expect(account.autoSync, isFalse);
      expect(account.lastSync, isNull);
      await tap('自动同步阅读进度');
      expect(account.autoSync, isTrue);
      await tap('立即同步');
      expect(find.text('上次同步发送 2 条，本机更新 1 条'), findsOneWidget);
      expect(find.text('上次成功：2026-12-12 17:42'), findsOneWidget);
      await tap('退出本机登录');
      expect(account.signedIn, isFalse);
      expect(fields, findsNWidgets(2));
      for (final field in tester.widgetList<TextField>(fields)) {
        expect(field.controller!.text, isEmpty);
      }
      await enter(0, 'READER_1');
      await enter(1, _password);
      await tap('登录');
      await tap('删除账号…');
      expect(fields, findsOneWidget);
      expect(tester.widget<TextField>(fields).controller!.text, isEmpty);
      await tap('永久删除账号');
      expect(account.deletions, 0);
      await enter(0, _password);
      await tap('取消删除');
      await tap('删除账号…');
      expect(tester.widget<TextField>(fields).controller!.text, isEmpty);
      await enter(0, _password);
      await tap('永久删除账号');
      expect(account.deletions, 1);
      expect(account.signedIn, isFalse);
      expect(find.textContaining('本机数据已保留'), findsOneWidget);
      await tap('关闭');
      await closed;
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'expiry during deletion never supplies a password to the new login form',
    (tester) async {
      final account = _Account()..username = 'reader_1';
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除账号…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), _password);
      await account.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        isEmpty,
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await closed;
    },
  );

  for (final invited in [false, true]) {
    testWidgets(
      'verified registration on a narrow screen (invite = $invited)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final account = _Account()
          ..emailEnabled = true
          ..inviteRequired = invited;
        addTearDown(account.dispose);
        final closed = showCloudAccountPanel(await _home(tester), account);
        await tester.pumpAndSettle();
        await tester.tapLabel('注册新账号');
        if (invited) await tester.tapLabel('使用邮箱注册');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(invited ? 6 : 5));
        expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
        await tester.fill(0, 'Reader_1');
        await tester.fill(1, _password);
        await tester.fill(2, _password);
        if (invited) {
          await tester.tapLabel('发送验证码');
          expect(find.textContaining('请输入完整的'), findsOneWidget);
          expect(account.requests, isEmpty);
          await tester.fill(3, _invite);
        }
        final mailIndex = invited ? 4 : 3;
        await tester.fill(mailIndex, ' READER@Example.test ');
        await tester.tapLabel('发送验证码');
        expect(account.requests, ['register']);
        expect(find.textContaining('10 分钟内有效'), findsOneWidget);
        expect(
          tester.widget<TextField>(fields.at(1)).controller!.text,
          _password,
        );
        if (invited) {
          expect(
            tester.widget<TextField>(fields.at(3)).controller!.text,
            _invite,
          );
        }
        await tester.fill(mailIndex + 1, '1234');
        await tester.tapLabel('注册并登录');
        expect(find.text('请输入 6 位数字验证码。'), findsOneWidget);
        await tester.fill(mailIndex + 1, _code);
        await tester.tapLabel('注册并登录');
        expect(account.email, _email);
        expect(account.signedIn, isTrue);
        expect(fields, findsNothing);
        await tester.tapLabel('关闭');
        await closed;
      },
    );
  }

  testWidgets('password reset, email password login and one-time code login', (
    tester,
  ) async {
    final account = _Account();
    addTearDown(account.dispose);
    final closed = showCloudAccountPanel(await _home(tester), account);
    await tester.pumpAndSettle();
    account.updateOptions(true);
    await tester.pumpAndSettle();
    await tester.tapLabel('忘记密码？');
    await tester.fill(0, 'invalid@');
    await tester.tapLabel('发送验证码');
    expect(account.requests, isEmpty);
    expect(find.text('请输入有效的邮箱地址。'), findsOneWidget);
    await tester.fill(0, _email);
    await tester.tapLabel('发送验证码');
    expect(account.requests, ['reset']);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 60));
    await tester.tapLabel('发送验证码');
    expect(account.requests, ['reset', 'reset']);
    await tester.fill(1, _code);
    await tester.fill(2, _password);
    await tester.fill(3, _password);
    await tester.tapLabel('重设密码');
    expect(account.resets, 1);
    expect(account.signedIn, isFalse);
    expect(find.textContaining('密码已重设'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    account.updateOptions(false);
    await tester.pumpAndSettle();
    await tester.fill(0, _email);
    await tester.fill(1, _password);
    await tester.tapLabel('登录');
    expect(account.email, _email);
    await tester.tapLabel('退出本机登录');
    account.updateOptions(true);
    await tester.pumpAndSettle();
    await tester.tapLabel('验证码登录');
    await tester.fill(0, _email);
    await tester.tapLabel('发送验证码');
    expect(account.requests, ['reset', 'reset']);
    expect(find.textContaining('同一邮箱每 60 秒'), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
    expect(find.textContaining('同一邮箱每 60 秒'), findsNothing);
    await tester.tapLabel('发送验证码');
    expect(account.requests.last, 'login');
    await tester.fill(1, _code);
    await tester.tapLabel('登录');
    expect(account.signedIn, isTrue);
    expect(fields, findsNothing);
    await tester.tapLabel('关闭');
    await closed;
  });

  testWidgets(
    'busy and failed code requests do not claim success or start the cooldown',
    (tester) async {
      final account = _Account()
        ..emailEnabled = true
        ..sending = Completer<String?>();
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      await tester.tapLabel('验证码登录');
      await tester.fill(0, _email);
      await tester.tap(find.text('发送验证码'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        isFalse,
      );
      account.sending!.complete('offline');
      await tester.pumpAndSettle();
      expect(find.text('offline'), findsOneWidget);
      expect(find.textContaining('检查收件箱'), findsNothing);
      account.sending = null;
      await tester.tapLabel('发送验证码');
      expect(account.requests, ['login', 'login']);
      expect(find.text('offline'), findsNothing);
      expect(find.textContaining('检查收件箱'), findsOneWidget);
      await tester.tapLabel('关闭');
      await closed;
      await tester.pump(const Duration(seconds: 61));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'session management works without email and can only revoke other devices',
    (tester) async {
      final account = _Account()..username = 'reader_1';
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      await tester.tapLabel('账号安全与登录设备');
      expect(account.security, 1);
      expect(find.text('绑定邮箱'), findsNothing);
      expect(find.text('macOS（本机）'), findsOneWidget);
      expect(find.text('退出此设备…'), findsOneWidget);
      await tester.tapLabel('退出此设备…');
      expect(find.text('iOS'), findsOneWidget);
      await tester.tapLabel('返回');
      expect(account.revoked, isEmpty);
      await tester.tapLabel('退出此设备…');
      await tester.tapLabel('确认退出');
      expect(account.revoked, ['remote']);
      expect(find.text('macOS（本机）'), findsOneWidget);
      expect(find.text('退出此设备…'), findsNothing);
      await tester.tapLabel('关闭');
      await closed;
    },
  );

  testWidgets(
    'binding email requires the current password and discards drafts on expiry',
    (tester) async {
      final account = _Account()
        ..username = 'reader_1'
        ..emailEnabled = true;
      addTearDown(account.dispose);
      final closed = showCloudAccountPanel(await _home(tester), account);
      await tester.pumpAndSettle();
      await tester.tapLabel('账号安全与登录设备');
      await tester.tapLabel('绑定邮箱');
      await tester.fill(1, _email);
      await tester.tapLabel('发送验证码');
      expect(account.requests, isEmpty);
      await tester.fill(0, _password);
      await tester.tapLabel('发送验证码');
      expect(account.requests, ['bind']);
      await tester.fill(2, _code);
      await tester.tapLabel('确认绑定');
      expect(account.email, _email);
      expect(find.text(_email), findsOneWidget);
      expect(find.text('退出此设备…'), findsNothing);
      await tester.tapLabel('更换邮箱');
      await tester.fill(0, _password);
      await account.signOut();
      await tester.pumpAndSettle();
      for (final field in tester.widgetList<TextField>(
        find.byType(TextField),
      )) {
        expect(field.controller!.text, isEmpty);
      }
      await tester.tapLabel('关闭');
      await closed;
    },
  );

  testWidgets(
    'AppKit receives no secrets and ignores hidden or stale actions',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('comicnotes/panel');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final done = Completer<String?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? done.future : null;
      });
      final account = _Account()..canRetryRestore = true;
      final closed = showCloudAccountPanel(
        await _home(tester),
        account,
        parentSettings: true,
      );
      Future<void> action(String id, [Object? value]) async {
        const codec = StandardMethodCodec();
        final reply = Completer<void>();
        // ignore: deprecated_member_use
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(
            MethodCall('action', {'id': id, 'value': value}),
          ),
          (bytes) {
            codec.decodeEnvelope(bytes!);
            reply.complete();
          },
        );
        await reply.future;
        await tester.pump();
      }

      List<Map> items() => (calls.last.arguments['items'] as List).cast<Map>();
      try {
        await tester.pump();
        expect(calls.single.arguments['parentSettings'], true);
        expect(items().where((item) => item['type'] == 'secureField'), isEmpty);
        await action('login', {'username': 'reader_1', 'password': _password});
        expect(account.signedIn, isFalse);
        await action('signOut');
        expect(
          items().where((item) => item['type'] == 'secureField'),
          hasLength(1),
        );
        await action('secondary');
        expect(
          items().where((item) => item['type'] == 'secureField'),
          hasLength(3),
        );
        final values = {
          'username': 'Reader_1',
          'password': _password,
          'repeat': _password,
          'invite': _invite,
        };
        await action('register', values);
        expect(account.signedIn, isTrue);
        await action('auto', true);
        expect(account.autoSync, isTrue);
        await action('sync');
        expect(account.lastSync, isNotNull);
        await action('delete', values);
        expect(account.deletions, 0);
        await action('remove');
        await action('login', values);
        expect(account.deletions, 0);
        await action('delete', values);
        expect(account.deletions, 0);
        await action('delete', {'deletePassword': _password});
        expect(account.deletions, 1);
        await action('go-loginCode');
        await action('send-loginCode', {'email': _email});
        expect(account.requests, isEmpty);
        account.updateOptions(true);
        await tester.pump();
        await action('go-loginCode');
        final send = items().singleWhere(
          (item) => item['id'] == 'send-loginCode',
        );
        expect(send['requestEmailCode'], isTrue);
        expect(send['submitFields'], isTrue);
        await action('send-loginCode', {'email': _email});
        await action('send-loginCode', {'email': _email});
        expect(account.requests, ['login']);
        await action('loginCode', {'email': _email, 'code': _code});
        expect(account.signedIn, isTrue);
        await action('go-security');
        await action('revoke-local');
        await action('revoke');
        expect(account.revoked, isEmpty);
        await action('go-bind');
        await action('send-loginCode', {'email': _email});
        await action('send-bind', {
          'email': _replacement,
          'currentPassword': _password,
        });
        expect(account.requests, ['login', 'bind']);
        await action('bind', {
          'email': _replacement,
          'currentPassword': _password,
          'code': _code,
        });
        expect(account.email, _replacement);
        expect(account.devices, [_here]);
        for (final call in calls) {
          expect(call.arguments.toString(), isNot(contains(_password)));
          expect(call.arguments.toString(), isNot(contains(_invite)));
          expect(call.arguments.toString(), isNot(contains(_code)));
        }
      } finally {
        done.complete();
        await closed;
        messenger.setMockMethodCallHandler(channel, null);
        account.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
