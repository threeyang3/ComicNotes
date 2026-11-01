import 'dart:convert';
import 'package:comicnotes/platform/personal_baidu_configuration.dart';
import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'account_controller_test.dart' show Records, Credentials;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'personal configuration enables login without environment even outside Debug',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'read');
        expect(call.arguments['key'], PersonalBaiduConfiguration.key);
        return jsonEncode({
          'version': 1,
          'clientId': 'syntheticClient12345',
          'secret': 'syntheticSecret12345',
        });
      });
      final config = await PersonalBaiduConfiguration.load();
      expect(config.toString(), isNot(contains('syntheticSecret')));
      final controller = AccountController(
        records: Records(),
        credentials: Credentials(),
        registry: SourceRegistry(),
        personalConfiguration: config,
        debug: false,
      );
      addTearDown(controller.dispose);
      expect(controller.canAuthorize, isTrue);
      expect(controller.mode, '已配置本机百度登录');
    },
  );
  test(
    'explicit retry requests system consent and enables personal login',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readPersonalConfiguration');
        expect(call.arguments, isNull);
        return jsonEncode({
          'version': 1,
          'clientId': 'syntheticClient12345',
          'secret': 'syntheticSecret12345',
        });
      });
      final controller = AccountController(
        records: Records(),
        credentials: Credentials(),
        registry: SourceRegistry(),
        debug: false,
        configurationProblem: AccountProblem.denied,
      );
      addTearDown(controller.dispose);
      expect(controller.canAuthorize, isFalse);
      expect(controller.configurationHelp, contains('Keychain'));
      await controller.retry();
      expect(controller.canAuthorize, isTrue);
      expect(controller.busy, isFalse);
      expect(controller.authorizing, isFalse);
      expect(controller.mode, '已配置本机百度登录');
    },
  );
  test('absent config leaves existing release gate closed', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await PersonalBaiduConfiguration.load(), isNull);
    final controller = AccountController(
      records: Records(),
      credentials: Credentials(),
      registry: SourceRegistry(),
      debug: false,
    );
    addTearDown(controller.dispose);
    expect(controller.canAuthorize, isFalse);
  });
  test(
    'corrupt and locked settings retain typed errors without raw values',
    () async {
      for (final raw in [
        'not-json',
        '{"version":1}',
        '{"version":2,"secret":"private"}',
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => raw);
        await expectLater(
          PersonalBaiduConfiguration.load(),
          throwsA(
            isA<AccountException>().having(
              (e) => e.problem,
              'problem',
              AccountProblem.corrupt,
            ),
          ),
        );
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'locked'),
      );
      await expectLater(
        PersonalBaiduConfiguration.load(),
        throwsA(
          isA<AccountException>().having(
            (e) => e.problem,
            'problem',
            AccountProblem.locked,
          ),
        ),
      );
    },
  );
}
