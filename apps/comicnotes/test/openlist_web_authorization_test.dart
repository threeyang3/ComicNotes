import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comicnotes/platform/openlist_web_authorization.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026);
  final fields = {
    'driver_txt': 'baiduyun_go',
    'access_token': 'sample-access',
    'refresh_token': 'sample-refresh',
  };

  OpenListAuthorizationResult parse(
    Map<String, Object> payload, {
    OpenListProvider provider = OpenListProvider.baidu,
    String callback = 'https://api.oplist.org/',
  }) => OpenListWebAuthorization.parseCallback(
    '$callback#${base64Encode(utf8.encode(jsonEncode(payload)))}',
    provider,
    receivedAt: now,
  );

  test('parses service tokens and only records a supplied lifetime', () {
    expect(parse(fields).expiresAt, isNull);
    expect(
      parse({...fields, 'expires_in': 60}).expiresAt,
      now.add(const Duration(minutes: 1)),
    );
    expect(
      parse({
        ...fields,
        'driver_txt': '115cloud_go',
        'server_use': 'true',
      }, provider: OpenListProvider.cloud115).refreshToken,
      'sample-refresh',
    );
  });

  test(
    'rejects a different provider, callback origin, and custom app keys',
    () {
      final badCallback = throwsA(
        isA<AccountException>().having(
          (error) => error.problem,
          'problem',
          AccountProblem.protocol,
        ),
      );
      expect(
        () => parse(fields, provider: OpenListProvider.cloud115),
        badCallback,
      );
      for (final origin in [
        'http://api.oplist.org/',
        'https://api.oplist.org:444/',
        'https://api.oplist.org.example.invalid/',
        'https://api.oplist.org/baiduyun/callback',
        'https://api.oplist.org/?unexpected=1',
      ]) {
        expect(() => parse(fields, callback: origin), badCallback);
      }
      expect(() => parse({...fields, 'server_use': 'false'}), badCallback);
      expect(() => parse({...fields, 'secret_key': 'unexpected'}), badCallback);
      expect(() => parse({...fields, 'refresh_token': ''}), badCallback);
      expect(() => parse({...fields, 'expires_in': -1}), badCallback);
    },
  );

  test('does not report the broker error body', () {
    expect(
      () => parse({'message_err': 'sensitive upstream response'}),
      throwsA(
        isA<AccountException>().having(
          (error) => error.toString(),
          'message',
          'AccountException(unavailable)',
        ),
      ),
    );
  });

  test(
    'the signed Mac beta capability enables both quick login providers',
    () async {
      const platform = MethodChannel('comicnotes/platform');
      const web = MethodChannel('comicnotes/web-authorization');
      final messenger = binding.defaultBinaryMessenger;
      var signedBeta = false;
      final providers = <String>[];
      messenger.setMockMethodCallHandler(platform, (call) async {
        return call.method == 'cloudAuthBetaAvailable' && signedBeta;
      });
      messenger.setMockMethodCallHandler(web, (call) async {
        if (call.method == 'cancel') return null;
        expect(call.method, 'start');
        final provider = OpenListProvider.values.firstWhere(
          (provider) => provider.provider == call.arguments['provider'],
        );
        providers.add(provider.provider);
        final callback = base64Encode(
          utf8.encode(jsonEncode({...fields, 'driver_txt': provider.driver})),
        );
        return 'https://api.oplist.org/#$callback';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(platform, null);
        messenger.setMockMethodCallHandler(web, null);
      });
      expect(await OpenListWebAuthorization.forMacInstall(), isNull);
      signedBeta = true;
      final auth = await OpenListWebAuthorization.forMacInstall();
      if (!Platform.isMacOS) {
        expect(auth, isNull);
        return;
      }
      expect(auth?.available, isTrue);
      for (final provider in OpenListProvider.values) {
        final result = await auth!.authorize(
          provider,
          CancellationController().token,
        );
        expect(result.accessToken, 'sample-access');
      }
      expect(providers, ['baidu', '115']);
    },
  );

  test('daily authorization requires Dart and macOS opt-ins', () async {
    const platform = MethodChannel('comicnotes/platform');
    const web = MethodChannel('comicnotes/web-authorization');
    final messenger = binding.defaultBinaryMessenger;
    final requested =
        Platform.isMacOS &&
        const bool.fromEnvironment('MANJIAN_CLOUD_AUTH_LOCAL_INSTALL');
    var nativeEnabled = false;
    var nativeAvailable = false;
    var checks = 0;
    messenger.setMockMethodCallHandler(platform, (call) async {
      expect(call.method, 'cloudAuthLocalInstallAvailable');
      checks++;
      if (!nativeAvailable) throw MissingPluginException();
      return nativeEnabled;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
    expect(await OpenListWebAuthorization.forLocalInstall(), isNull);
    nativeAvailable = true;
    expect(await OpenListWebAuthorization.forLocalInstall(), isNull);
    nativeEnabled = true;
    final local = await OpenListWebAuthorization.forLocalInstall();
    expect(checks, requested ? 3 : 0);
    if (!requested) {
      expect(local, isNull);
      return;
    }
    expect(local?.available, isTrue);

    final starts = <String>[];
    messenger.setMockMethodCallHandler(web, (call) async {
      if (call.method == 'cancel') return null;
      expect(call.method, 'start');
      final provider = OpenListProvider.values.firstWhere(
        (provider) => provider.provider == call.arguments['provider'],
      );
      starts.add(provider.provider);
      final callback = base64Encode(
        utf8.encode(jsonEncode({...fields, 'driver_txt': provider.driver})),
      );
      return 'https://api.oplist.org/#$callback';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(web, null));
    for (final provider in OpenListProvider.values) {
      final result = await local!.authorize(
        provider,
        CancellationController().token,
      );
      expect(result.accessToken, 'sample-access');
    }
    expect(starts, ['baidu', '115']);
  });

  const authorization = OpenListWebAuthorization();
  testWidgets(
    'timeout and cancellation close their session and discard late results',
    (tester) async {
      const channel = MethodChannel('comicnotes/web-authorization');
      final messenger = tester.binding.defaultBinaryMessenger;
      final starts = <String>[];
      final closed = <String>[];
      final replies = <Completer<String?>>[];
      messenger.setMockMethodCallHandler(channel, (call) {
        final arguments = call.arguments as Map<Object?, Object?>;
        final session = arguments['sessionId'] as String;
        switch (call.method) {
          case 'start':
            starts.add(session);
            final reply = Completer<String?>();
            replies.add(reply);
            return reply.future;
          case 'cancel':
            closed.add(session);
            return Future.value();
          default:
            fail('Unexpected authorization channel method: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final timedOut = expectLater(
        authorization.authorize(
          OpenListProvider.baidu,
          CancellationController().token,
        ),
        throwsA(
          isA<AccountException>().having(
            (error) => error.problem,
            'problem',
            AccountProblem.timeout,
          ),
        ),
      );
      await tester.pump(const Duration(minutes: 5));
      await timedOut;
      expect(closed, [starts.single]);

      final cancellation = CancellationController();
      final cancelled = expectLater(
        authorization.authorize(OpenListProvider.cloud115, cancellation.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      cancellation.cancel();
      await cancelled;
      expect(closed, starts);

      var completed = false;
      final fresh = authorization
          .authorize(OpenListProvider.cloud115, CancellationController().token)
          .then((result) {
            completed = true;
            return result;
          });
      final callback = base64Encode(
        utf8.encode(jsonEncode({...fields, 'driver_txt': '115cloud_go'})),
      );
      replies[0].complete('https://api.oplist.org/#$callback');
      replies[1].complete('https://api.oplist.org/#$callback');
      await tester.pump();
      expect(completed, isFalse);
      expect(starts.toSet(), hasLength(3));
      expect(closed, starts.take(2));

      replies[2].complete('https://api.oplist.org/#$callback');
      expect((await fresh).accessToken, 'sample-access');
      expect(closed, starts);
    },
    skip: !authorization.available,
  );
}
