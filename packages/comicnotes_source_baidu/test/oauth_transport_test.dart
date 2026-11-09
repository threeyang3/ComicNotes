import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';
import 'auth_lifecycle_test.dart' show problem;
import 'http_server_helpers.dart';
import 'http_transport_test.dart' show SpyClient;

void main() {
  test('QR rejects non-official destinations without breaking fallback', () {
    for (final url in [
      'https://evil.example/device/qrcode/a/b',
      'https://openapi.baidu.com.evil.example/device/qrcode/a/b',
      'file:///device/qrcode/a/b',
      'https://openapi.baidu.com/device/qrcode/a/b?token=x',
    ]) {
      expect(BaiduRequestPolicy.qrCode(url), isNull);
    }
    expect(BaiduRequestPolicy.qrCode(null), isNull);
  });
  late HttpServer server;
  late HttpBaiduHttpTransport transport;
  late DevelopmentDirectTokenExchange exchange;
  Object payload = {};
  int status = 200;
  Map<String, String>? form;
  final requests = <HttpRequest>[];
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    transport = HttpBaiduHttpTransport(
      policy: BaiduRequestPolicy.loopback(server.port),
    );
    final origin = 'http://127.0.0.1:${server.port}';
    exchange = DevelopmentDirectTokenExchange(
      clientId: 'synthetic-app',
      secret: 'synthetic-secret',
      scope: 'basic netdisk',
      transport: transport,
      oauthOrigin: origin,
      apiOrigin: origin,
      clock: () => DateTime.utc(2026),
    );
    payload = {};
    status = 200;
    form = null;
    requests.clear();
    server.listen((r) async {
      requests.add(r);
      await runServerHandler(() async {
        final text = await utf8.decoder.bind(r).join();
        form = text.isNotEmpty
            ? Uri.splitQueryString(text)
            : r.uri.queryParameters;
        r.response.statusCode = status;
        if (status == 302)
          r.response.headers.set('location', 'https://attacker.test/token');
        r.response.write(jsonEncode(payload));
        await r.response.close();
      });
    });
  });
  tearDown(() async {
    transport.dispose();
    await server.close(force: true);
  });
  DeviceChallenge challenge() => DeviceChallenge(
    code: 'synthetic-device-secret',
    userCode: 'USER',
    url: Uri.parse('https://openapi.baidu.com/device'),
    deadline: DateTime.utc(2026, 1, 2),
    interval: const Duration(seconds: 5),
  );
  Map<String, Object> valid() => {
    'access_token': 'opaque-not-jwt',
    'refresh_token': 'rotated',
    'scope': 'basic netdisk',
    'expires_in': 31,
  };
  for (final (failure, expected) in [
    (const SocketException('fixture offline'), AccountProblem.offline),
    (TimeoutException('fixture connection timeout'), AccountProblem.timeout),
  ]) {
    for (final quick in [true, false]) {
      test(
        '${quick ? 'OpenList' : 'personal'} renews after pre-dispatch $expected',
        () async {
          payload = valid();
          final client = _RenewalClient(HttpClient(), server.port)
            ..openingError = failure;
          final credentials = _renewal(client, quick: quick);
          await expectLater(
            credentials.provider.rejectRevision(1),
            problem(expected),
          );
          expect(requests, isEmpty);
          client.openingError = null;
          expect(await credentials.provider.accessToken(), 'opaque-not-jwt');
          expect(requests, hasLength(1));
          expect(credentials.persisted.map((pair) => pair.revision), [1, 2]);
          expect(credentials.provider.problem, isNull);
          expect(
            client.lastUri?.host,
            quick ? 'api.oplist.org' : 'openapi.baidu.com',
          );
        },
      );
    }
  }
  for (final quick in [true, false]) {
    test(
      '${quick ? 'OpenList' : 'personal'} source list exposes repair after dispatched renewal loses its reply',
      () async {
        payload = {'errno': 110};
        final client = _RenewalClient(HttpClient(), server.port)
          ..loseResponse = true;
        final credentials = _renewal(client, quick: quick);
        final adapter = BaiduNetdiskStorageSource(
          credentials: credentials.provider,
          transport: transport,
          api: BaiduApiClient(
            credentials: credentials.provider,
            transport: transport,
            apiBase: Uri.http('127.0.0.1:${server.port}'),
          ),
        );
        addTearDown(adapter.dispose);
        final source = SessionStorageSource(
          adapter,
          credentials.provider.session,
        );
        final root = BaiduLocator.directory('/');

        await expectLater(
          source.list(root),
          problem(AccountProblem.repairRequired),
        );
        await expectLater(
          source.list(root),
          problem(AccountProblem.repairRequired),
        );

        expect(credentials.provider.problem, AccountProblem.repairRequired);
        expect(requests, hasLength(1));
        expect(client.dispatches, 1);
        expect(credentials.persisted, isEmpty);
      },
    );
  }
  test(
    'C03 provider-specific device_token GET; opaque strict token fields',
    () async {
      payload = valid();
      final result = await exchange.poll(
        challenge(),
        CancellationController().token,
      );
      expect(form?['grant_type'], 'device_token');
      expect(form?['code'], 'synthetic-device-secret');
      expect(form?['client_secret'], 'synthetic-secret');
      expect(requests.single.method, 'GET');
      expect(result.access, 'opaque-not-jwt');
      expect(result.expires, result.received.add(const Duration(seconds: 31)));
      expect(result.toString(), isNot(contains('opaque-not-jwt')));
    },
  );
  for (final code in [
    'authorization_pending',
    'slow_down',
    'authorization_declined',
    'invalid_client',
    'invalid_grant',
  ]) {
    test(
      'C03 non-2xx structured OAuth $code is preserved without raw error text',
      () async {
        status = 400;
        payload = {'error': code, 'error_description': 'synthetic-secret'};
        if (code == 'authorization_pending' || code == 'slow_down') {
          await expectLater(
            exchange.poll(challenge(), CancellationController().token),
            throwsA(
              isA<PollAgain>().having(
                (e) => e.slow,
                'slow',
                code == 'slow_down',
              ),
            ),
          );
        } else {
          try {
            await exchange.poll(challenge(), CancellationController().token);
            fail('must fail');
          } on AccountException catch (e) {
            expect(e.toString(), isNot(contains('synthetic-secret')));
            expect(
              e.problem,
              code == 'invalid_client'
                  ? AccountProblem.configurationRequired
                  : code == 'invalid_grant'
                  ? AccountProblem.needsReauth
                  : AccountProblem.denied,
            );
          }
        }
      },
    );
  }
  for (final bad in [0, -1, '30', null]) {
    test('C03 invalid TTL $bad fails without credential publication', () async {
      payload = {...valid(), 'expires_in': bad};
      await expectLater(
        exchange.refresh('old', CancellationController().token),
        problem(AccountProblem.protocol),
      );
    });
  }
  test('C03 missing rotated refresh token is rejected, not guessed', () async {
    payload = valid()..remove('refresh_token');
    await expectLater(
      exchange.refresh('old', CancellationController().token),
      problem(AccountProblem.protocol),
    );
  });
  test(
    'C01 device expiry is fixed at response reception and interval retained',
    () async {
      payload = {
        'device_code': 'device',
        'user_code': 'USER',
        'qrcode_url': 'http://openapi.baidu.com/device/qrcode/fixture/USER',
        'verification_url': 'https://openapi.baidu.com/device',
        'expires_in': 60,
        'interval': 7,
      };
      final device = await exchange.begin(CancellationController().token);
      expect(
        device.deadline,
        DateTime.utc(2026).add(const Duration(seconds: 60)),
      );
      expect(device.interval.inSeconds, 7);
      expect(
        device.qrCodeUrl.toString(),
        'https://openapi.baidu.com/device/qrcode/fixture/USER',
      );
    },
  );
  test('identity falls back to Baidu name and accepts HTTPS avatar', () async {
    payload = {
      'errno': 0,
      'uk': 100,
      'netdisk_name': ' ',
      'baidu_name': '测试账号',
      'avatar_url': 'https://example.com/avatar.png',
    };
    final identity = await exchange.identity(
      'fake',
      CancellationController().token,
    );
    expect(identity.name, '测试账号');
    expect(identity.avatarUrl?.scheme, 'https');
  });
  test('C10 verified numeric uk is preserved as decimal string', () async {
    payload = {'errno': 0, 'uk': 9007199254740993, 'netdisk_name': 'Synthetic'};
    final identity = await exchange.identity(
      'fake',
      CancellationController().token,
    );
    expect(identity.id, '9007199254740993');
    expect(requests.single.uri.path, '/rest/2.0/xpan/nas');
  });
  test(
    'C18 OAuth redirect is refused without a second credential request',
    () async {
      status = 302;
      await expectLater(
        exchange.refresh('old', CancellationController().token),
        throwsA(isA<AccountException>()),
      );
      expect(requests, hasLength(1));
    },
  );
  for (final target in [
    'http://d.pcs.baidu.com/x',
    'https://d.pcs.baidu.com.attacker.test/x',
    'https://user:password@d.pcs.baidu.com/x',
    'https://d.pcs.baidu.com/x#secret',
    'https://attacker.test/baidu',
  ]) {
    test('C18 untrusted CDN target $target is rejected', () {
      expect(
        () => const BaiduRequestPolicy().check(Uri.parse(target), cdn: true),
        throwsA(isA<SourceException>()),
      );
    });
  }
  test('C18 API and CDN origin policies are separate', () {
    const policy = BaiduRequestPolicy();
    policy.check(Uri.parse('https://d.pcs.baidu.com/file'), cdn: true);
    expect(
      () =>
          policy.check(Uri.parse('https://d.pcs.baidu.com/token'), cdn: false),
      throwsA(isA<SourceException>()),
    );
    expect(
      () => BaiduRequestPolicy.browser(
        Uri.parse('https://openapi.baidu.com/device?token=x'),
      ),
      throwsA(isA<SourceException>()),
    );
  });
  test('C21 unexpected handler and assertion failures propagate', () async {
    await expectLater(
      runServerHandler(() => throw StateError('unexpected')),
      throwsStateError,
    );
    await expectLater(
      runServerHandler(() => expect(1, 2)),
      throwsA(isA<TestFailure>()),
    );
    await expectLater(
      runServerHandler(
        () =>
            throw const SocketException('other', osError: OSError('other', 13)),
      ),
      throwsA(isA<SocketException>()),
    );
    await runServerHandler(
      () => throw const SocketException('reset', osError: OSError('reset', 54)),
    );
  });
}

({RefreshingBaiduCredentialProvider provider, List<CredentialBundle> persisted})
_renewal(_RenewalClient client, {required bool quick}) {
  addTearDown(() => client.close(force: true));
  final transport = HttpBaiduHttpTransport(client: client);
  addTearDown(transport.dispose);
  final now = DateTime.utc(2026);
  final BaiduTokenRefresh exchange = quick
      ? BaiduOpenListTokenExchange(
          configured: true,
          transport: transport,
          clock: () => now,
        )
      : DevelopmentDirectTokenExchange(
          clientId: 'synthetic-app',
          secret: 'synthetic-secret',
          scope: 'basic netdisk',
          transport: transport,
          clock: () => now,
        );
  final persisted = <CredentialBundle>[];
  final provider = RefreshingBaiduCredentialProvider(
    initial: TokenResult(
      'old-access',
      'old-refresh',
      '',
      now,
      null,
    ).bind('123', exchange.profileId, 1),
    exchange: exchange,
    session: SourceSession(),
    save: (pair) async => persisted.add(pair),
    markRepair: () async {},
    clock: () => now,
  );
  addTearDown(provider.dispose);
  return (provider: provider, persisted: persisted);
}

final class _RenewalClient extends SpyClient {
  _RenewalClient(super.delegate, this.fixturePort);

  final int fixturePort;
  Object? openingError;
  bool loseResponse = false;
  int dispatches = 0;
  Uri? lastUri;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    lastUri = uri;
    if (openingError case final error?) throw error;
    if (loseResponse) return _LostRenewalResponse(() => dispatches++);
    return super.openUrl(
      method,
      uri.replace(scheme: 'http', host: '127.0.0.1', port: fixturePort),
    );
  }
}

final class _LostRenewalResponse implements HttpClientRequest {
  _LostRenewalResponse(this.dispatched);

  final void Function() dispatched;

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async {
    dispatched();
    throw const SocketException('fixture response lost');
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
