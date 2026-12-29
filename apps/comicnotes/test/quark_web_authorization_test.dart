import 'dart:async';

import 'package:comicnotes/features/accounts/quark_web_authorization.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _platform = MethodChannel('comicnotes/platform');
const _bridge = 'comicnotes/quark-authorization';
const _codec = StandardMethodCodec();
const _cookies = [
  {
    'name': 'auth',
    'value': 'fixture-cookie',
    'domain': '.quark.cn',
    'path': '/',
    'secure': true,
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<Object?> confirmInWebView() async {
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      _bridge,
      _codec.encodeMethodCall(
        const MethodCall('verifyQuarkAuthorization', _cookies),
      ),
      response.complete,
    );
    return _codec.decodeEnvelope((await response.future)!);
  }

  late Completer<MethodCall> opened;
  late Completer<bool> closed;

  setUp(() {
    opened = Completer<MethodCall>();
    closed = Completer<bool>();
    messenger.setMockMethodCallHandler(_platform, (call) async {
      if (call.method == 'openQuarkAuthorization') {
        opened.complete(call);
        return closed.future;
      }
      throw MissingPluginException();
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_platform, null));

  test(
    'retries verification in the same native authorization window',
    () async {
      var attempts = 0;
      final result = authorizeQuarkInWebView(
        cancellation: CancellationController().token,
        confirmAccountManually: true,
        connect: (_, _) async {
          if (++attempts == 1) {
            throw const SourceException(
              kind: SourceErrorKind.protocol,
              message: 'private provider payload',
              retryable: true,
              cause: (issue: QuarkAccountIssue.missingUid, profileShape: null),
            );
          }
        },
      );
      expect((await opened.future).arguments, {
        'language': 'zh',
        'confirmAccount': 'true',
      });
      final failure = await confirmInWebView();
      expect(failure, contains('未返回可核验的账号标识'));
      expect(failure, isNot(contains('private provider payload')));
      expect(closed.isCompleted, isFalse);
      expect(await confirmInWebView(), isNull);
      closed.complete(true);
      await result;
      expect(attempts, 2);
    },
  );

  test('closing the native window cancels pending verification', () async {
    final verifying = Completer<void>();
    final network = Completer<void>();
    var committed = false;
    final result = authorizeQuarkInWebView(
      cancellation: CancellationController().token,
      connect: (_, token) async {
        verifying.complete();
        await token.wait(network.future);
        token.throwIfCancelled();
        committed = true;
      },
    );
    final cancelled = expectLater(
      result,
      throwsA(
        isA<AccountException>().having(
          (e) => e.problem,
          'problem',
          AccountProblem.cancelled,
        ),
      ),
    );
    expect((await opened.future).arguments, {'language': 'zh'});
    final reply = confirmInWebView();
    await verifying.future;
    closed.complete(false);
    await cancelled;
    expect(await reply, '已取消连接。');
    network.complete();
    expect(committed, isFalse);
  });

  test(
    'uses the resolved app language for the login sheet and verification errors',
    () async {
      final original = AppLocale.current;
      addTearDown(() => AppLocale.current = original);
      AppLocale.current = AppLanguagePreference.ja.resolve(['zh-CN']);
      final result = authorizeQuarkInWebView(
        cancellation: CancellationController().token,
        connect: (_, _) async {
          throw const AccountException(AccountProblem.accountMismatch);
        },
      );
      expect((await opened.future).arguments, {'language': 'ja'});
      AppLocale.current = AppLanguage.zh;
      expect(await confirmInWebView(), contains('元のアカウントでログインしてください'));
      final cancelled = expectLater(result, throwsA(isA<AccountException>()));
      closed.complete(false);
      await cancelled;
    },
  );

  test(
    'provider identity mismatch keeps the same login sheet available',
    () async {
      final result = authorizeQuarkInWebView(
        cancellation: CancellationController().token,
        connect: (_, _) async {
          throw const AccountException(AccountProblem.accountMismatch);
        },
      );
      await opened.future;
      expect(await confirmInWebView(), '当前网页账号与原连接不同，请登录原账号。');
      expect(closed.isCompleted, isFalse);
      final cancelled = expectLater(result, throwsA(isA<AccountException>()));
      closed.complete(false);
      await cancelled;
    },
  );

  test(
    'cancelling the account form closes the native sheet before a late save',
    () async {
      final cancellation = CancellationController();
      final verifying = Completer<void>();
      final network = Completer<void>();
      var saved = false;
      var closes = 0;
      messenger.setMockMethodCallHandler(_platform, (call) async {
        if (call.method == 'openQuarkAuthorization') {
          opened.complete(call);
          return closed.future;
        }
        if (call.method == 'closeQuarkAuthorization') {
          closes++;
          closed.complete(false);
          return null;
        }
        throw MissingPluginException();
      });
      final result = authorizeQuarkInWebView(
        cancellation: cancellation.token,
        connect: (_, token) async {
          verifying.complete();
          await token.wait(network.future);
          token.throwIfCancelled();
          saved = true;
        },
      );
      final cancelled = expectLater(result, throwsA(anything));
      await opened.future;
      final reply = confirmInWebView();
      await verifying.future;
      cancellation.cancel();
      await cancelled;
      expect(await reply, '已取消连接。');
      expect(closes, 1);
      network.complete();
      expect(saved, isFalse);
    },
  );
}
