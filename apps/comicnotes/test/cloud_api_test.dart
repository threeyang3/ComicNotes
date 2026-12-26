import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_chapter_images.dart';

const _host = 'account.example.invalid';
const _user = 'Reader_1';
const _id = '8edf9e29-2212-457f-ad70-ab111f050d89';
const _password = '测试密码 with spaces ';
const _email = 'reader+tag@example.invalid';
const _code = '001234';
final _invite = 'a' * 32;
final _token = 'b' * 64;
final _current = {
  'id': 'c' * 32,
  'platform': 'unknown',
  'createdAt': 10,
  'expiresAt': 20,
  'current': true,
};
final _session = {
  'accountId': _id,
  'username': 'reader_1',
  'expiresAt': DateTime.now()
      .add(const Duration(days: 1))
      .millisecondsSinceEpoch,
};

Matcher _error(String code) => throwsA(
  isA<CloudApiException>().having((error) => error.code, 'code', code),
);

String _digest(String text) => sha256.convert(utf8.encode(text)).toString();

Future<void> _withServer(
  Future<void> Function(CloudApi, HttpServer) check,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  await HttpOverrides.runWithHttpOverrides(() async {
    final api = CloudApi(Uri.https(_host));
    addTearDown(api.close);
    await check(api, server);
  }, ChapterImageFixture(server.port, host: _host));
}

Future<void> _reply(HttpRequest req, Object result, {int status = 200}) async {
  req.response.statusCode = status;
  req.response.headers.contentType = ContentType.json;
  req.response.add(utf8.encode(jsonEncode(result)));
  await req.response.close();
}

Map<String, Object> _row(int index) => {
  'id': index.toRadixString(16).padLeft(64, '0'),
  'page': index,
  'completed': index.isEven,
  'updated': 1750000000000000 + index,
};

void main() {
  test(
    'cover requests carry the revision and only account credentials',
    () => _withServer((api, server) async {
      final digest = 'c' * 64;
      final bytes = Uint8List(1048576);
      server.listen((req) async {
        expect(req.uri.path, '/v1/covers');
        expect(req.headers.value('Authorization'), 'Bearer $_token');
        final row = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        expect(row['revision'], 5);
        if (row.containsKey('keep')) {
          expect(row['keep'], [digest]);
          return _reply(req, {
            'stored': [digest],
            'used': bytes.length,
          });
        }
        expect(row['digest'], digest);
        if (row.containsKey('image')) {
          expect(base64Decode(row['image']).length, bytes.length);
          return _reply(req, {'ok': true});
        }
        return _reply(req, {'image': base64Encode(bytes)});
      });
      await api.exchangeCover(_token, 5, digest, upload: bytes);
      expect(
        (await api.reconcileCovers(_token, 5, {digest})).used,
        bytes.length,
      );
      expect(
        (await api.exchangeCover(_token, 5, digest))?.length,
        bytes.length,
      );
    }),
  );

  test(
    'authenticated library supports large payloads and surfaces stale revisions',
    () => _withServer((api, server) async {
      final payload = 'H4sI${'a' * 1200000}';
      server.listen((req) async {
        expect(req.uri.path, '/v1/library');
        expect(req.headers.value('Authorization'), 'Bearer $_token');
        if (req.method == 'GET') {
          await _reply(req, {'revision': 3, 'payload': payload});
        } else {
          expect(jsonDecode(await utf8.decoder.bind(req).join()), {
            'revision': 3,
            'payload': payload,
          });
          await _reply(req, {'error': 'libraryConflict'}, status: 409);
        }
      });
      final snapshot = await api.readLibrary(_token);
      expect(snapshot.payload, payload);
      await expectLater(
        api.writeLibrary(_token, snapshot.revision, payload),
        _error('libraryConflict'),
      );
    }),
  );

  test(
    'privacy changes during encoding or connection abort full and patch uploads before sending',
    () => _withServer((api, server) async {
      final payload = 'H4sI${'A' * 150000}';
      final patch = (
        start: 200,
        end: 204,
        replacement: 'AAAA',
        digest: _digest(payload),
      );
      final uploads = <Map>[];
      server.listen((req) async {
        expect(req.uri.path, '/v1/library');
        expect(req.method, 'POST');
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        uploads.add(body);
        await _reply(req, {'revision': (body['revision'] as int) + 1});
      });
      var active = true;
      void guard() {
        if (!active) throw const CloudApiException('privacy');
      }

      for (final change in [null, patch]) {
        active = true;
        final pending = publishLibrary(
          api,
          _token,
          3,
          payload,
          guard,
          patch: change,
        );
        active = false;
        await expectLater(pending, _error('privacy'));
      }
      // The next authorized writes use the same client. Only those writes
      // should reach the service, with no retry of either aborted request.
      active = true;
      await publishLibrary(api, _token, 4, payload, guard);
      await publishLibrary(api, _token, 5, payload, guard, patch: patch);
      expect(uploads, [
        {'revision': 4, 'payload': payload},
        {
          'revision': 5,
          'patch': 'splice-v1',
          'start': patch.start,
          'end': patch.end,
          'replacement': patch.replacement,
          'digest': patch.digest,
        },
      ]);
    }),
  );

  test(
    'conditional library reads accept compact hits only for an exact negotiated revision',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final payload = 'H4sI${'B' * 24}';
      final answers = [
        {'revision': 0, 'payload': '', 'patch': 'splice-v1'},
        {'revision': 3, 'payload': payload, 'patch': 'splice-v1'},
        {'revision': 3, 'payload': null, 'patch': 'splice-v1'},
        {'revision': 3, 'payload': payload}, // Old service ignores the offer.
        {'revision': 4, 'payload': null, 'patch': 'splice-v1'},
        {'revision': 3, 'payload': null},
        {'revision': 3, 'payload': payload, 'patch': 'unknown'},
        {'revision': 3, 'payload': null, 'patch': 'splice-v1', 'extra': 0},
        {'revision': 0, 'payload': null, 'patch': 'splice-v1'},
      ];
      var calls = 0;
      server.listen((req) async {
        expect(req.uri.toString(), '/v1/library');
        expect(req.method, 'GET');
        expect(req.headers.value('Authorization'), 'Bearer $_token');
        expect(
          req.headers.value('X-Manjian-Library'),
          calls == 0
              ? 'splice-v1'
              : calls == 1
              ? 'splice-v1/2'
              : 'splice-v1/3',
        );
        await _reply(req, answers[calls++]);
      });
      expect(await client.readLibrarySince(_token, null), (
        revision: 0,
        payload: '',
        canPatch: true,
      ));
      expect(await client.readLibrarySince(_token, 2), (
        revision: 3,
        payload: payload,
        canPatch: true,
      ));
      expect(await client.readLibrarySince(_token, 3), (
        revision: 3,
        payload: null,
        canPatch: true,
      ));
      expect(await client.readLibrarySince(_token, 3), (
        revision: 3,
        payload: payload,
        canPatch: false,
      ));
      for (var i = 4; i < answers.length; i++) {
        await expectLater(
          client.readLibrarySince(_token, 3),
          _error('unavailable'),
        );
      }
      expect(calls, answers.length);
    }),
  );

  test(
    'the cached catalog and a verified tail reconstruct the new multi-member gzip snapshot',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final books = List.generate(100, (i) => _digest('book$i'));
      final catalog = gzip.encode(utf8.encode('{"books":${jsonEncode(books)}'));
      String encode(String note) => base64Encode([
        ...catalog,
        ...gzip.encode(utf8.encode(',"notes":["$note"]}')),
      ]);
      final before = encode('one'), after = encode('two');
      final length = (catalog.length ~/ 3) * 4;
      final proof = _digest(before.substring(0, length));
      final changed = {
        'revision': 8,
        'patch': 'splice-v1',
        'prefixLength': length,
        'suffix': after.substring(length),
        'digest': _digest(after),
      };
      expect(jsonEncode(changed).length, lessThan(after.length ~/ 10));
      final responses = [
        changed,
        {'revision': 8, 'patch': 'splice-v1', 'payload': after},
        {'revision': 8, 'payload': after},
      ];
      var calls = 0;
      server.listen((req) async {
        expect(req.uri.toString(), '/v1/library');
        expect(req.method, 'GET');
        expect(req.headers.value('X-Manjian-Library'), 'splice-v1/7');
        expect(req.headers.value('X-Manjian-Library-Prefix'), '$length/$proof');
        await _reply(req, responses[calls++]);
      });
      for (var i = 0; i < responses.length; i++) {
        final next = await client.readLibrarySince(
          _token,
          7,
          basePayload: before,
          prefixLength: length,
          prefixDigest: proof,
        );
        expect(next.payload, after);
        expect(next.revision, 8);
        expect(next.canPatch, i < 2);
        expect(
          jsonDecode(utf8.decode(gzip.decode(base64Decode(next.payload!)))),
          {
            'books': books,
            'notes': ['two'],
          },
        );
      }
      expect(calls, responses.length);
    }),
  );

  test(
    'rejects unsolicited, mismatched or ambiguous suffixes before merging',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final prefix = 'H4sI${'A' * 508}';
      final proof = _digest(prefix);
      final changed = {
        'revision': 8,
        'patch': 'splice-v1',
        'prefixLength': prefix.length,
        'suffix': 'BBBB',
        'digest': _digest('${prefix}BBBB'),
      };
      final responses = [
        changed, // No cached snapshot.
        changed, // Local header does not describe the cached bytes.
        {...changed, 'digest': '0' * 64},
        {...changed, 'prefixLength': prefix.length - 4},
        {...changed, 'revision': 7},
        {...changed, 'revision': 6},
        {...changed, 'payload': null},
        {...changed, 'suffix': '!!!=', 'digest': _digest('$prefix!!!=')},
        {...changed, 'suffix': 'A===', 'digest': _digest('${prefix}A===')},
        {...changed, 'suffix': 'A=A=', 'digest': _digest('${prefix}A=A=')},
        {...changed, 'suffix': 'BB'},
        {...changed}..remove('patch'),
      ];
      var calls = 0;
      server.listen((req) async {
        if (calls == 0) {
          expect(req.headers.value('X-Manjian-Library-Prefix'), isNull);
        }
        await _reply(req, responses[calls++]);
      });
      for (var i = 0; i < responses.length; i++) {
        await expectLater(
          client.readLibrarySince(
            _token,
            7,
            basePayload: i == 0 ? null : '${prefix}AAAA',
            prefixLength: prefix.length,
            prefixDigest: i == 1 ? '0' * 64 : proof,
          ),
          _error('unavailable'),
        );
      }
      expect(calls, responses.length);
    }),
  );

  test(
    'a small tail must fit inside the full 4 MiB limit after reconstruction',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final prefix = 'H4sI${'A' * (4194304 - 8)}';
      final base = '${prefix}AAAA';
      final proof = _digest(prefix);
      var calls = 0;
      server.listen((req) async {
        final suffix = calls++ == 0 ? 'BBBB' : 'BBBBCCCC';
        await _reply(req, {
          'revision': 2,
          'patch': 'splice-v1',
          'prefixLength': prefix.length,
          'suffix': suffix,
          'digest': _digest('$prefix$suffix'),
        });
      });
      Future<String?> read() async => (await client.readLibrarySince(
        _token,
        1,
        basePayload: base,
        prefixLength: prefix.length,
        prefixDigest: proof,
      )).payload;
      expect((await read())?.length, 4194304);
      await expectLater(read(), _error('unavailable'));
      expect(calls, 2);
    }),
  );

  test(
    'a legacy worker ignoring the offer still exchanges a complete 4 MiB snapshot',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final payload = 'H4sI${'A' * (4194304 - 4)}';
      var calls = 0;
      server.listen((req) async {
        calls++;
        if (req.method == 'GET') {
          expect(req.headers.value('X-Manjian-Library'), 'splice-v1/7');
          return _reply(req, {'revision': 7, 'payload': payload});
        }
        expect(req.headers.value('X-Manjian-Library'), isNull);
        expect(jsonDecode(await utf8.decoder.bind(req).join()), {
          'revision': 7,
          'payload': payload,
        });
        await _reply(req, {'revision': 8});
      });
      final old = await client.readLibrarySince(_token, 7);
      expect(old.canPatch, isFalse);
      expect(old.payload, payload);
      await api.writeLibrary(_token, old.revision, old.payload!);
      expect(calls, 2);
    }),
  );

  test(
    'invalid revisions and malformed large library envelopes never count as a hit',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      var calls = 0;
      server.listen((req) async {
        expect(req.method, 'GET');
        switch (calls++) {
          case 0:
            req.response.write('{"revision":1,"payload":"${'A' * 150000}');
            await req.response.close();
            return;
          case 1:
            return _reply(req, {'revision': 1, 'payload': 'A' * 4194305});
          default:
            return _reply(req, {'revision': 9007199254740992, 'payload': 'x'});
        }
      });
      for (final revision in [-1, 9007199254740992]) {
        await expectLater(
          client.readLibrarySince(_token, revision),
          _error('invalid'),
        );
      }
      await expectLater(
        api.writeLibrary(_token, 1, 'A' * 4194305),
        _error('libraryCapacity'),
      );
      for (var i = 0; i < 3; i++) {
        await expectLater(
          client.readLibrarySince(_token, 1),
          _error('unavailable'),
        );
      }
      expect(calls, 3);
    }),
  );

  test(
    'splices carry only the changed segment and digest and never retry ambiguous writes',
    () => _withServer((api, server) async {
      final client = api as IncrementalLibraryApi;
      final digest = 'c' * 64;
      var calls = 0;
      server.listen((req) async {
        expect(req.uri.toString(), '/v1/library');
        expect(req.method, 'POST');
        expect(req.headers.value('Authorization'), 'Bearer $_token');
        expect(jsonDecode(await utf8.decoder.bind(req).join()), {
          'revision': 3,
          'patch': 'splice-v1',
          'start': 1200000,
          'end': 1200004,
          'replacement': 'AAAA',
          'digest': digest,
        });
        switch (calls++) {
          case 0:
            return _reply(req, {'revision': 4});
          case 1:
            return _reply(req, {'error': 'libraryConflict'}, status: 409);
          case 2:
            return _reply(req, {'error': 'invalid'}, status: 400);
          case 3:
            return _reply(req, {'error': 'libraryCapacity'}, status: 409);
          case 4:
            return _reply(req, {'revision': 4, 'unknown': true});
          default:
            return _reply(req, {'revision': 5});
        }
      });
      Future<void> write({int start = 1200000}) => client.writeLibraryPatch(
        _token,
        3,
        start: start,
        end: 1200004,
        replacement: 'AAAA',
        digest: digest,
      );
      await expectLater(write(start: 1200005), _error('invalid'));
      await write();
      await expectLater(write(), _error('libraryConflict'));
      await expectLater(write(), _error('invalid'));
      await expectLater(write(), _error('libraryCapacity'));
      await expectLater(write(), _error('unavailable'));
      await expectLater(write(), _error('unavailable'));
      expect(calls, 6);
    }),
  );
  test('only a bare HTTPS origin can receive credentials', () {
    for (final invalid in [
      'http://$_host',
      'https:missing-authority',
      'https://x:y@$_host',
      'https://$_host:0',
      'https://$_host:65536',
      'https://$_host/some-path',
      'https://$_host/?',
      'https://$_host#section',
    ]) {
      expect(() => CloudApi(Uri.parse(invalid)), throwsArgumentError);
    }
    for (final port in [443, 8443]) {
      final api = CloudApi(Uri.parse('https://${_host.toUpperCase()}:$port/'));
      addTearDown(api.close);
      expect(
        api.origin,
        port == 443 ? 'https://$_host' : 'https://$_host:8443',
      );
    }
  });

  test(
    'credentials and invites go only to the intended routes',
    () => _withServer((api, server) async {
      final calls = <String>[];
      server.listen((req) async {
        final route = '${req.method} ${req.uri}';
        calls.add(route);
        final text = await utf8.decoder.bind(req).join();
        final body = text.isEmpty ? null : jsonDecode(text);
        final auth = req.headers.value('authorization');
        if (req.method == 'POST') {
          expect(req.headers.contentType?.mimeType, 'application/json');
        }
        switch (route) {
          case 'POST /v1/login':
          case 'POST /v1/register':
            expect(auth, isNull);
            final register = route.endsWith('/register');
            expect(body, {
              'username': _user,
              'password': _password,
              if (register) 'invite': _invite,
            });
            await _reply(req, {
              ..._session,
              'token': _token,
            }, status: register ? 201 : 200);
          case 'GET /v1/session':
            expect(auth, 'Bearer $_token');
            expect(body, isNull);
            await _reply(req, _session);
          case 'POST /v1/logout':
          case 'POST /v1/delete':
            expect(auth, 'Bearer $_token');
            expect(
              body,
              route.endsWith('/delete') ? {'password': _password} : {},
            );
            await _reply(req, {'ok': true});
          default:
            fail('Unexpected request');
        }
      });
      final user = await api.register(_user, _password, _invite);
      expect(user.accountId, _id);
      expect(user.username, 'reader_1');
      expect(user.expiresAt, _session['expiresAt']);
      expect(user.token, _token);
      expect(await api.restore(_token), user);
      await api.signOut(_token);
      expect(await api.signIn(_user, _password), user);
      await api.deleteAccount(_token, _password);
      expect(calls, [
        'POST /v1/register',
        'GET /v1/session',
        'POST /v1/logout',
        'POST /v1/login',
        'POST /v1/delete',
      ]);
    }),
  );

  test(
    'code purposes, credentials and device metadata stay scoped to each action',
    () => _withServer((api, server) async {
      final calls = <(String, Object?)>[];
      final otherId = 'e' * 32;
      server.listen((req) async {
        final path = req.uri.toString();
        final text = await utf8.decoder.bind(req).join();
        final body = text.isEmpty ? null : jsonDecode(text);
        calls.add((path, body));
        expect(req.method, body == null ? 'GET' : 'POST');
        final authorized = switch (path) {
          '/v1/security' || '/v1/devices/revoke' || '/v1/email/bind' => true,
          '/v1/email/code' => body['purpose'] == 'bind',
          _ => false,
        };
        expect(
          req.headers.value('authorization'),
          authorized ? 'Bearer $_token' : null,
        );
        final issuesSession = const {
          '/v1/register',
          '/v1/login',
          '/v1/email/login',
        }.contains(path);
        expect(
          req.headers.value('x-manjian-platform'),
          issuesSession ? Platform.operatingSystem : null,
        );
        if (issuesSession) {
          await _reply(req, {..._session, 'token': _token});
        } else if (path == '/v1/options') {
          await _reply(req, {'emailEnabled': true, 'inviteRequired': false});
        } else if (path == '/v1/security') {
          await _reply(req, {
            'email': _email,
            'devices': [
              _current,
              {..._current, 'id': otherId, 'platform': 'ios', 'current': false},
            ],
          });
        } else {
          await _reply(req, {'ok': true});
        }
      });

      const mixed = ' Reader+Tag@EXAMPLE.invalid ';
      expect(await api.loadOptions(), (
        emailEnabled: true,
        inviteRequired: false,
      ));
      await api.requestCode('register', mixed);
      for (final purpose in ['register', 'login', 'reset', 'bind']) {
        await api.requestCode(
          purpose,
          mixed,
          invite: _invite,
          password: _password,
          token: _token,
        );
      }
      final user = await api.registerEmail(
        _user,
        _password,
        _invite,
        mixed,
        ' $_code ',
      );
      expect(user.username, 'reader_1');
      expect(await api.signIn(mixed, _password), user);
      expect(await api.signInWithCode(mixed, _code), user);
      await api.resetPassword(mixed, _code, _password);
      await api.bindEmail(_token, mixed, _code, _password);
      final security = await api.loadSecurity(_token);
      expect(security.email, _email);
      expect(security.devices.first.current, isTrue);
      expect(security.devices.last.platform, 'ios');
      expect(() => security.devices.clear(), throwsUnsupportedError);
      await api.revokeDevice(_token, security.devices.last.id);

      const proof = {'email': _email, 'code': _code};
      expect(calls.map((call) => call.$1), [
        '/v1/options',
        ...List.filled(5, '/v1/email/code'),
        '/v1/register',
        '/v1/login',
        '/v1/email/login',
        '/v1/email/reset',
        '/v1/email/bind',
        '/v1/security',
        '/v1/devices/revoke',
      ]);
      expect(calls.map((call) => call.$2), [
        null,
        {'email': _email, 'purpose': 'register', 'invite': ''},
        {'email': _email, 'purpose': 'register', 'invite': _invite},
        {'email': _email, 'purpose': 'login'},
        {'email': _email, 'purpose': 'reset'},
        {'email': _email, 'purpose': 'bind', 'password': _password},
        {...proof, 'username': _user, 'password': _password, 'invite': _invite},
        {'username': _email, 'password': _password},
        proof,
        {...proof, 'password': _password},
        {...proof, 'password': _password},
        null,
        {'id': otherId},
      ]);
    }),
  );

  test(
    'invalid emails, codes, purposes and session references stay local',
    () => _withServer((api, server) async {
      server.listen((req) => fail('Unexpected request'));
      for (final email in [
        'bad',
        '.x@example.org',
        'x..y@example.org',
        'x@-example.org',
        'x@localhost',
        'x@example.org\ny@example.org',
        'x@.org',
        'x@@example.org',
        '${'x' * 65}@example.org',
        'x@${'y' * 64}.org',
      ]) {
        await expectLater(
          api.requestCode('login', email),
          _error('invalidEmail'),
        );
      }
      for (final code in ['12345', '1234567', '12 456', '１２３４５６']) {
        await expectLater(
          api.signInWithCode(_email, code),
          _error('invalidCode'),
        );
      }
      await expectLater(api.requestCode('bind', _email), _error('invalid'));
      await expectLater(api.requestCode('other', _email), _error('invalid'));
      await expectLater(api.revokeDevice(_token, _token), _error('invalid'));
    }),
  );

  test(
    'malformed or ambiguous security responses are discarded as a whole',
    () => _withServer((api, server) async {
      final invalid = [
        {
          'email': 'bad',
          'devices': [_current],
        },
        {'email': null, 'devices': []},
        {
          'email': null,
          'devices': [
            _current,
            {..._current, 'current': false},
          ],
        },
        {
          'email': null,
          'devices': [
            _current,
            {..._current, 'id': 'f' * 32},
          ],
        },
        for (final patch in [
          {'current': false},
          {'platform': 'arbitrary'},
          {'id': _token},
          {'createdAt': 20},
          {'expiresAt': 8640000000000001},
          {'extra': _password},
        ])
          {
            'email': null,
            'devices': [
              {..._current, ...patch},
            ],
          },
      ];
      var n = 0;
      server.listen((req) async {
        if (req.uri.path == '/v1/options') {
          return _reply(req, {'emailEnabled': true, 'inviteRequired': 'false'});
        }
        await _reply(
          req,
          n < invalid.length
              ? invalid[n++]
              : {
                  'email': null,
                  'devices': [_current],
                },
        );
      });
      await expectLater(api.loadOptions(), _error('unavailable'));
      for (final _ in invalid) {
        await expectLater(api.loadSecurity(_token), _error('unavailable'));
      }
      expect((await api.loadSecurity(_token)).email, isNull);
    }),
  );

  test(
    'failed options discovery never closes an in-flight restore',
    () => _withServer((api, server) async {
      final waiting = Completer<HttpRequest>();
      server.listen((req) async {
        if (req.uri.path == '/v1/session') {
          waiting.complete(req);
        } else {
          req.response.write('malformed');
          await req.response.close();
        }
      });
      final restoring = api.restore(_token);
      final request = await waiting.future;
      await expectLater(api.loadOptions(), _error('unavailable'));
      await _reply(request, _session);
      expect((await restoring).accountId, _id);
    }),
  );

  test(
    'only known error codes can reach the controller',
    () => _withServer((api, server) async {
      final codes = [
        'invalid',
        'invalidCredentials',
        'invalidInvite',
        'usernameTaken',
        'invalidEmail',
        'invalidCode',
        'emailTaken',
        'emailRequired',
        'emailUnavailable',
        'expired',
        'limited',
        'capacity',
        'unavailable',
        _password,
        _token,
      ];
      var index = 0;
      server.listen((req) async {
        await req.drain<void>();
        await _reply(req, {
          'error': codes[index++],
          'message': _password,
        }, status: 401);
      });
      for (final code in codes) {
        await expectLater(
          api.restore(_token),
          _error(code == _password || code == _token ? 'unavailable' : code),
        );
      }
    }),
  );

  test(
    'invalid sessions are rejected without substituting another account',
    () => _withServer((api, server) async {
      final patches = <Map<String, Object?>>[
        {'username': 'other_user'},
        {'username': 'Reader_1'},
        {'accountId': 'not-an-id'},
        {'expiresAt': 1.25},
        {'token': 'a' * 63},
        {'extra': 'private'},
      ];
      var index = 0;
      server.listen((req) async {
        await req.drain<void>();
        final patch = index < patches.length
            ? patches[index++]
            : {'expiresAt': 1};
        await _reply(req, {..._session, 'token': _token, ...patch});
      });
      await expectLater(api.restore('$_token\r\n'), _error('expired'));
      for (final _ in patches) {
        await expectLater(api.signIn(_user, _password), _error('unavailable'));
      }
      await expectLater(api.signIn(_user, _password), _error('expired'));
    }),
  );

  test(
    'redirects, oversized responses and malformed JSON fail safely',
    () => _withServer((api, server) async {
      var attempts = 0;
      server.listen((req) async {
        await req.drain<void>();
        final response = req.response;
        expect(req.uri.path, '/v1/session');
        switch (attempts++) {
          case 0:
            response.statusCode = HttpStatus.temporaryRedirect;
            response.headers.set('Location', '/unsafe');
          case 1:
            response.contentLength = 8192;
            response.write('x' * 8192);
          case 2:
            response.write('x' * 8192);
          case 3:
            response.write('malformed $_password');
          default:
            return _reply(req, _session);
        }
        await response.close();
      });
      for (var i = 0; i < 4; i++) {
        await expectLater(api.restore(_token), _error('unavailable'));
      }
      expect((await api.restore(_token)).accountId, _id);
      expect(attempts, 5);
    }),
  );

  test(
    'upload validates the batch before sending and takes a snapshot',
    () => _withServer((api, server) async {
      var calls = 0;
      server.listen((req) async {
        calls++;
        expect(req.uri.toString(), '/v1/progress');
        expect(req.method, 'POST');
        expect(req.headers.value('authorization'), 'Bearer $_token');
        expect(jsonDecode(await utf8.decoder.bind(req).join()), {
          'rows': [_row(1)],
        });
        await _reply(req, {'changed': calls});
      });
      for (final batch in [
        List.generate(501, _row),
        [_row(1), _row(1)],
        [
          {..._row(1), 'cover': 'private'},
        ],
        [
          {..._row(1), 'page': -1},
        ],
        [
          {..._row(1), 'updated': 0},
        ],
      ]) {
        await expectLater(api.writeProgress(_token, batch), _error('invalid'));
      }
      final row = _row(1);
      final writing = api.writeProgress(_token, [row]);
      row['cover'] = 'must not appear';
      await writing;
      await expectLater(
        api.writeProgress(_token, [_row(1)]),
        _error('unavailable'),
      );
      expect(calls, 2);
    }),
  );

  test(
    'ordered pages use exclusive cursors, malformed lists and cycles fail',
    () => _withServer((api, server) async {
      final page = List.generate(500, _row);
      final last = page.last['id'];
      final responses = [
        {'rows': page, 'next': last},
        {
          'rows': [_row(500)],
          'next': null,
        },
        {'rows': page, 'next': last},
        {'rows': page, 'next': last},
        {'rows': [], 'next': last},
        {'rows': page, 'next': _row(1)['id']},
        {
          'rows': [_row(3), _row(2)],
          'next': null,
        },
        {
          'rows': [
            {..._row(1), 'title': 'secret'},
          ],
          'next': null,
        },
        {'rows': List.generate(501, _row), 'next': null},
      ];
      var calls = 0;
      server.listen((req) async {
        expect(req.method, 'GET');
        expect(req.headers.value('authorization'), 'Bearer $_token');
        expect(
          req.uri.toString(),
          calls == 1 || calls == 3
              ? '/v1/progress?after=$last'
              : '/v1/progress',
        );
        await _reply(req, responses[calls++]);
      });
      expect(await api.readProgress(_token), [...page, _row(500)]);
      for (var i = 0; i < 6; i++) {
        await expectLater(api.readProgress(_token), _error('unavailable'));
      }
      expect(calls, responses.length);
    }),
  );

  test(
    'pausing between pages discards the partial download before another GET',
    () => _withServer((api, server) async {
      final page = List.generate(500, _row);
      final last = page.last['id'];
      final calls = <String>[];
      var paused = false;
      server.listen((req) async {
        calls.add(req.uri.toString());
        if (req.uri.hasQuery) {
          await _reply(req, {
            'rows': [_row(500)],
            'next': null,
          });
        } else {
          paused = true;
          await _reply(req, {'rows': page, 'next': last});
        }
      });
      await expectLater(
        api.readProgress(_token, shouldPause: () => paused),
        _error('paused'),
      );
      expect(calls, ['/v1/progress']);
      // A manual sync still reads the whole collection, starting anew.
      expect(await api.readProgress(_token), [...page, _row(500)]);
      expect(calls, [
        '/v1/progress',
        '/v1/progress',
        '/v1/progress?after=$last',
      ]);
    }),
  );

  test(
    'read stops after 20,000 records even if a server advertises more',
    () => _withServer((api, server) async {
      var calls = 0;
      server.listen((req) async {
        final page = List.generate(500, (i) => _row(calls * 500 + i));
        calls++;
        await _reply(req, {'rows': page, 'next': page.last['id']});
      });
      await expectLater(api.readProgress(_token), _error('capacity'));
      expect(calls, 40);
    }),
  );

  test(
    'closing aborts in-flight requests and disallows further calls',
    () => _withServer((api, server) async {
      final started = Completer<void>();
      server.listen((req) {
        started.complete();
      });
      final result = expectLater(api.restore(_token), _error('unavailable'));
      await started.future;
      api.close();
      await result;
      await expectLater(api.signOut(_token), _error('unavailable'));
    }),
  );

  testWidgets('a stalled connection is closed at the total request deadline', (
    tester,
  ) async {
    final client = _StalledClient();
    await HttpOverrides.runZoned(() async {
      final api = CloudApi(Uri.https(_host));
      addTearDown(api.close);
      final result = expectLater(api.restore(_token), _error('unavailable'));
      await tester.pump(const Duration(seconds: 21));
      await result;
      expect(client.closed, isTrue);
    }, createHttpClient: (_) => client);
  });
}

class _StalledClient extends Fake implements HttpClient {
  final _response = Completer<HttpClientRequest>();
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = Duration.zero;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => _response.future;
  @override
  void close({bool force = false}) {
    closed = force;
    _response.completeError(const HttpException('Connection closed'));
  }
}
