import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_sources/src/cancellation.dart';
import 'package:comicnotes_sources/src/onedrive_auth.dart';
import 'package:comicnotes_sources/src/source_account.dart';
import 'package:test/test.dart';

void main() {
  const clientId = '00000000-0000-4000-8000-000000000001';
  const tokenPath = '/common/oauth2/v2.0/token';
  const codePath = '/common/oauth2/v2.0/devicecode';
  const deviceGrant = 'urn:ietf:params:oauth:grant-type:device_code';
  const scope = 'https://graph.microsoft.com/Files.Read offline_access';

  Future<HttpServer> fixture(Future<void> Function(HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handler);
    addTearDown(() => server.close(force: true));
    return server;
  }

  void sendCode(HttpResponse response, {String? verificationUri}) =>
      sendJson(response, {
        'device_code': 'private-device-code',
        'user_code': 'ABC-123',
        'verification_uri': verificationUri ?? 'https://www.microsoft.com/link',
        'expires_in': 60,
        'interval': 1,
      });

  test(
    'device authorization, drive identity, and refresh token rotation',
    () async {
      final forms = <(String, Map<String, String>)>[];
      final graphAuthorization = <String?>[];
      var polls = 0;
      final server = await fixture((request) async {
        if (request.uri.path == '/v1.0/me/drive') {
          graphAuthorization.add(request.headers.value('authorization'));
          sendJson(request.response, {'id': 'b!my-drive'});
          return;
        }
        final form = Uri.splitQueryString(
          await utf8.decoder.bind(request).join(),
        );
        forms.add((request.uri.path, form));
        if (request.uri.path == codePath) {
          sendCode(request.response);
          return;
        }
        final refresh = form['grant_type'] == 'refresh_token';
        if (!refresh && ++polls == 1) {
          sendJson(request.response, {
            'error': 'authorization_pending',
          }, status: 400);
          return;
        }
        sendJson(request.response, {
          'access_token': refresh ? 'renewed-access' : 'initial-access',
          'refresh_token': refresh ? 'rotated-refresh' : 'initial-refresh',
          'token_type': 'Bearer',
          'scope': 'Files.Read',
          'expires_in': 3600,
        });
      });
      final auth = OneDriveAuth(clientId: clientId, loopbackPort: server.port);
      addTearDown(auth.dispose);

      final challenge = await auth.begin();
      expect(challenge.userCode, 'ABC-123');
      expect(
        challenge.verificationUri,
        Uri.https('www.microsoft.com', '/link'),
      );
      final bundle = await auth.complete(challenge);
      expect(bundle.accountId, 'b!my-drive');
      expect(bundle.authProfileId, clientId);
      expect(bundle.revision, 1);
      final renewed = await auth.refresh(bundle);
      expect(renewed.accountId, bundle.accountId);
      expect(renewed.accessToken, 'renewed-access');
      expect(renewed.refreshToken, 'rotated-refresh');
      expect(renewed.revision, 2);
      expect(graphAuthorization, ['Bearer initial-access']);
      expect(forms.map((entry) => [entry.$1, entry.$2]), [
        [
          codePath,
          {'client_id': clientId, 'scope': scope},
        ],
        for (var i = 0; i < 2; i++)
          [
            tokenPath,
            {
              'client_id': clientId,
              'grant_type': deviceGrant,
              'device_code': 'private-device-code',
            },
          ],
        [
          tokenPath,
          {
            'client_id': clientId,
            'grant_type': 'refresh_token',
            'refresh_token': 'initial-refresh',
            'scope': scope,
          },
        ],
      ]);
    },
  );

  test('cancellation while waiting prevents device token polling', () async {
    var requests = 0;
    final server = await fixture((request) async {
      await request.drain<void>();
      requests++;
      sendCode(request.response);
    });
    final auth = OneDriveAuth(clientId: clientId, loopbackPort: server.port);
    addTearDown(auth.dispose);
    final challenge = await auth.begin();
    final cancellation = CancellationController();
    final pending = auth.complete(challenge, cancellation: cancellation.token);
    cancellation.cancel();
    await expectLater(
      pending,
      throwsA(
        isA<AccountException>().having(
          (error) => error.problem,
          'problem',
          AccountProblem.cancelled,
        ),
      ),
    );
    expect(requests, 1);
  });

  test('rejects a non-Microsoft sign-in address', () async {
    final server = await fixture((request) async {
      await request.drain<void>();
      sendCode(
        request.response,
        verificationUri: 'https://www.microsoft.com.example.com/link',
      );
    });
    final auth = OneDriveAuth(clientId: clientId, loopbackPort: server.port);
    addTearDown(auth.dispose);
    await expectLater(
      auth.begin(),
      throwsA(
        isA<AccountException>().having(
          (error) => error.problem,
          'problem',
          AccountProblem.protocol,
        ),
      ),
    );
  });
}

void sendJson(HttpResponse response, Object json, {int status = 200}) {
  response.statusCode = status;
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(json));
  response.close();
}
