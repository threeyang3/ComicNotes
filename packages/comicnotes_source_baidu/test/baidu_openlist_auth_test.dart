import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

final class _Transport implements BaiduHttpTransport {
  _Transport(this.respond);

  final FutureOr<BaiduHttpResponse> Function(Uri) respond;

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async => respond(uri);

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) => throw UnimplementedError();
}

BaiduHttpResponse _json(Map<String, Object> body, {int status = 200}) =>
    BaiduHttpResponse(
      statusCode: status,
      headers: const {},
      body: Uint8List.fromList(utf8.encode(jsonEncode(body))),
    );

void main() {
  final now = DateTime.utc(2026);

  test(
    'verifies the account ID and performs a bounded Baidu directory read',
    () async {
      final requests = <Uri>[];
      var listStatus = 200;
      final exchange = BaiduOpenListTokenExchange(
        configured: true,
        transport: _Transport((uri) {
          requests.add(uri);
          expect(uri.host, 'pan.baidu.com');
          expect(uri.queryParameters['access_token'], 'preview-token');
          return switch (uri.queryParameters['method']) {
            'uinfo' => _json({'errno': 0, 'uk': 123, 'netdisk_name': '同名'}),
            'list' => _json({'errno': 0, 'list': []}, status: listStatus),
            _ => throw StateError('Unexpected verification request'),
          };
        }),
      );
      final token = CancellationController().token;
      final identity = await exchange.verify('preview-token', token);
      expect(identity.id, '123');
      expect(identity.name, '同名');
      expect(requests.last.queryParameters['dir'], '/');
      expect(requests.last.queryParameters['limit'], '1');

      listStatus = 403;
      await expectLater(
        exchange.verify('preview-token', token),
        throwsA(
          isA<AccountException>().having(
            (error) => error.problem,
            'problem',
            AccountProblem.denied,
          ),
        ),
      );
    },
  );

  test('restores unknown expiry and renews a rejected revision once', () async {
    final response = Completer<BaiduHttpResponse>();
    var refreshes = 0;
    final exchange = BaiduOpenListTokenExchange(
      configured: true,
      clock: () => now,
      transport: _Transport((uri) {
        expect(uri.host, 'api.oplist.org');
        expect(uri.path, '/baiduyun/renewapi');
        expect(uri.queryParameters, {
          'refresh_ui': 'old-refresh',
          'server_use': 'true',
          'driver_txt': 'baiduyun_go',
        });
        refreshes++;
        return response.future;
      }),
    );
    final initial = TokenResult(
      'old-access',
      'old-refresh',
      '',
      now,
      null,
    ).bind('123', exchange.profileId, 1);
    final restored = CredentialBundle.decode(initial.encode());
    expect(restored.expiresAt, isNull);
    final persisted = <CredentialBundle>[];
    final provider = RefreshingBaiduCredentialProvider(
      initial: restored,
      exchange: exchange,
      session: SourceSession(),
      save: (bundle) async => persisted.add(bundle),
      markRepair: () async {},
      clock: () => now.add(const Duration(days: 30)),
    );
    expect(await provider.accessToken(), 'old-access');
    expect(refreshes, 0);
    final rejections = [provider.rejectRevision(1), provider.rejectRevision(1)];
    response.complete(
      _json({'access_token': 'new-access', 'refresh_token': 'new-refresh'}),
    );
    await Future.wait(rejections);
    await provider.rejectRevision(1);
    expect(refreshes, 1);
    expect(persisted.single.expiresAt, isNull);
    expect(persisted.single.refreshToken, 'new-refresh');
    expect(persisted.single.revision, 2);
    expect(await provider.accessToken(), 'new-access');
  });

  test(
    'classifies explicit revocation without exposing refresh error bodies',
    () async {
      for (final (message, problem) in [
        ('refresh token has been used', AccountProblem.needsReauth),
        ('sensitive upstream response', AccountProblem.unavailable),
      ]) {
        final exchange = BaiduOpenListTokenExchange(
          configured: true,
          transport: _Transport((_) => _json({'text': message}, status: 500)),
        );
        await expectLater(
          exchange.refresh('sample', CancellationController().token),
          throwsA(
            isA<AccountException>().having(
              (error) => error.toString(),
              'message',
              'AccountException(${problem.name})',
            ),
          ),
        );
      }
    },
  );
}
