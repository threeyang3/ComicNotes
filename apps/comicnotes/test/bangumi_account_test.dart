import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/bangumi_account.dart';
import 'package:comicnotes/features/reviews/bangumi_personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/settings/account_settings_status.dart';
import 'package:comicnotes/features/settings/settings_status.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'collection refresh notifies tag-only changes without notifying unchanged tags',
    () async {
      var tags = ['自选'];
      var collectionRequests = 0;
      final api = await _serve((request) {
        if (request.uri.path == '/v0/me') {
          _reply(request, _profile(1, 'reader'));
        } else {
          collectionRequests++;
          _reply(request, {'subject_id': 101, 'tags': tags});
        }
      });
      final account = BangumiAccount(credentials: _Credentials(), apiBase: api);
      addTearDown(account.dispose);
      await account.signIn('test-token');
      var changes = 0;
      account.addListener(() => changes++);

      await account.collection(101);
      expect(changes, 1);
      expect(account.cachedCollection(101)?.rating, isNull);
      expect(account.cachedCollection(101)?.tags, ['自选']);
      await account.collection(101);
      expect(collectionRequests, 1);
      expect(changes, 1);

      tags = ['新标签'];
      await account.collection(101, refresh: true);
      expect(changes, 2);
      expect(account.cachedCollection(101)?.tags, ['新标签']);
      tags = [' 新标签 ', '新标签'];
      await account.collection(101, refresh: true);
      expect(changes, 2);
      tags = [];
      await account.collection(101, refresh: true);
      expect(changes, 3);
      expect(account.cachedCollection(101)?.tags, isEmpty);
      await account.collection(101, refresh: true);
      expect(changes, 3);
      expect(collectionRequests, 5);
    },
  );

  test(
    'review snapshots preserve missing fields, explicit clears and exact account identity',
    () async {
      var data = <String, Object?>{
        'subject_id': 101,
        'rate': 8,
        'comment': '自己的短评',
      };
      final api = await _serve((request) {
        if (request.uri.path == '/v0/me') {
          _reply(request, _profile(7, 'reader'));
        } else {
          expect(request.method, 'GET');
          expect(request.uri.path, '/v0/users/reader/collections/101');
          _reply(request, data);
        }
      });
      final account = BangumiAccount(credentials: _Credentials(), apiBase: api);
      addTearDown(account.dispose);
      await account.signIn('test-token');
      Future<ReviewSourceSnapshot?> snapshot() => loadBangumiPersonalReview(
        account: account,
        subjectId: 101,
        isCurrent: () => true,
      );
      final first = (await snapshot())!;
      expect(first.source.accountScope, '7');
      expect(first.source.entityId, '101');
      expect(first.rating, 8.0);
      expect(first.comment, '自己的短评');
      expect(first.sourceRevision, (await snapshot())!.sourceRevision);
      data = {'subject_id': 101};
      final absent = (await snapshot())!;
      expect(absent.hasRating, isFalse);
      expect(absent.hasComment, isFalse);
      data = {'subject_id': 101, 'rate': 0, 'comment': ''};
      final cleared = (await snapshot())!;
      expect(cleared.hasRating, isTrue);
      expect(cleared.rating, isNull);
      expect(cleared.hasComment, isTrue);
      expect(cleared.comment, '');
      expect(cleared.sourceRevision, isNot(absent.sourceRevision));
      data = {'subject_id': 101, 'rate': 11};
      await expectLater(snapshot(), throwsA(isA<FormatException>()));
      data = {'subject_id': 101, 'comment': <String>[]};
      await expectLater(snapshot(), throwsA(isA<FormatException>()));
    },
  );

  test(
    'late personal reviews cannot cross account or changed subject associations',
    () async {
      final started = Completer<void>();
      final finish = Completer<void>();
      final api = await _serve((request) async {
        if (request.uri.path == '/v0/me') {
          final first =
              request.headers.value(HttpHeaders.authorizationHeader) ==
              'Bearer first';
          _reply(request, _profile(first ? 1 : 2, first ? 'first' : 'second'));
        } else if (request.uri.path.contains('/first/')) {
          started.complete();
          await finish.future;
          _reply(request, {'subject_id': 101, 'rate': 9, 'comment': '旧账号'});
        } else {
          _reply(request, {'subject_id': 101, 'rate': 6, 'comment': '新账号'});
        }
      });
      final account = BangumiAccount(credentials: _Credentials(), apiBase: api);
      addTearDown(account.dispose);
      await account.signIn('first');
      final old = loadBangumiPersonalReview(
        account: account,
        subjectId: 101,
        isCurrent: () => true,
      );
      final rejected = expectLater(old, throwsA(isA<FormatException>()));
      await started.future;
      await account.signIn('second');
      finish.complete();
      await rejected;
      await expectLater(
        loadBangumiPersonalReview(
          account: account,
          subjectId: 101,
          isCurrent: () => false,
        ),
        throwsA(isA<FormatException>()),
      );
      await account.signOut();
      await expectLater(
        loadBangumiPersonalReview(
          account: account,
          subjectId: 101,
          isCurrent: () => true,
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'verified credentials restore, and personal collection stays in session',
    () async {
      var collectionRequests = 0;
      var collectedOnBangumi = false;
      final api = await _serve((request) {
        expect(request.method, 'GET');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer test-token',
        );
        expect(
          request.headers.value(HttpHeaders.userAgentHeader),
          contains('threeyang3/Manjian/'),
        );
        switch (request.uri.path) {
          case '/v0/me':
            _reply(request, _profile(1, 'reader'));
          case '/v0/users/reader/collections/101':
            collectionRequests++;
            _reply(request, {
              'subject_id': 101,
              'type': 3,
              'tags': ['自用标签', '自用标签', ''],
              'vol_status': 4,
              'ep_status': 38,
              'private': true,
            });
          case '/v0/users/reader/collections/102':
            _reply(request, {'subject_id': 102, 'type': 1});
          case '/v0/users/reader/collections/103' when collectedOnBangumi:
            _reply(request, {'subject_id': 103, 'type': 3});
          default:
            request.response.statusCode = HttpStatus.notFound;
        }
      });
      final credentials = _Credentials();
      final account = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(account.dispose);

      expect(bangumiSettingsStatus(account).text, '未连接');
      final signingIn = account.signIn(' test-token\n');
      expect(bangumiSettingsStatus(account).tone, SettingsStatusTone.busy);
      await signingIn;
      expect(account.profile?.id, 1);
      expect(account.profile?.nickname, 'reader昵称');
      expect(credentials.value?.accessToken, 'test-token');
      expect(bangumiSettingsStatus(account).text, '已连接');
      expect(bangumiSettingsStatus(account).accountNames, ['@reader']);

      final result = (await Future.wait([
        account.collection(101),
        account.collection(101),
      ])).first!;
      expect(result.tags, ['自用标签']);
      expect(result.volumes, 4);
      expect(result.chapters, 38);
      expect(result.statusLabel, '在读');
      expect(collectionRequests, 1);
      await account.collection(101, refresh: true);
      expect(collectionRequests, 2);
      final wish = (await account.collection(102))!;
      expect(wish.statusLabel, '想读');
      expect(wish.volumes, isNull);
      expect(wish.chapters, isNull);
      expect(await account.collection(103), isNull);
      collectedOnBangumi = true;
      expect((await account.collection(103))?.statusLabel, '在读');

      final reopened = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(reopened.dispose);
      await reopened.restore();
      expect(reopened.profile?.username, 'reader');
      expect(reopened.hasSavedCredentials, isTrue);
      expect(reopened.restoreError, isNull);
      await reopened.signOut();
      expect(reopened.profile, isNull);
      expect(credentials.value, isNull);
      expect(await reopened.collection(101), isNull);
    },
  );

  test(
    'invalid, redirected, and unsaved login cannot replace a working account',
    () async {
      var redirectedRequests = 0;
      final api = await _serve((request) {
        if (request.uri.path == '/redirect-target') {
          redirectedRequests++;
          _reply(request, _profile(2, 'other'));
          return;
        }
        switch (request.headers.value(HttpHeaders.authorizationHeader)) {
          case 'Bearer first':
            _reply(request, _profile(1, 'reader'));
          case 'Bearer second':
            _reply(request, _profile(2, 'other'));
          case 'Bearer redirect':
            request.response.statusCode = HttpStatus.temporaryRedirect;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/redirect-target',
            );
          default:
            request.response.statusCode = HttpStatus.unauthorized;
            request.response.write('untrusted upstream error text');
        }
      });
      final credentials = _Credentials();
      final account = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(account.dispose);
      final authError = throwsA(isA<BangumiAccountException>());

      await expectLater(account.signIn('invalid'), authError);
      expect(credentials.value, isNull);
      expect(account.profile, isNull);
      await account.signIn('first');
      await expectLater(account.signIn('redirect'), authError);
      expect(redirectedRequests, 0);
      credentials.problem = AccountProblem.locked;
      await expectLater(account.signIn('second'), authError);
      await expectLater(account.signOut(), authError);
      expect(account.profile?.username, 'reader');
      expect(credentials.value?.accessToken, 'first');
    },
  );

  test(
    'late results cannot cross accounts and rejected authorization clears personal data',
    () async {
      final oldStarted = Completer<void>();
      final finishOld = Completer<void>();
      var revoke = false;
      final api = await _serve((request) async {
        final first =
            request.headers.value(HttpHeaders.authorizationHeader) ==
            'Bearer first';
        if (request.uri.path == '/v0/me') {
          _reply(request, first ? _profile(1, 'reader') : _profile(2, 'other'));
        } else if (first) {
          oldStarted.complete();
          await finishOld.future;
          _reply(request, {
            'subject_id': 101,
            'tags': ['旧账号'],
          });
        } else if (revoke) {
          request.response.statusCode = HttpStatus.unauthorized;
        } else {
          _reply(request, {
            'subject_id': 101,
            'tags': ['新账号'],
          });
        }
      });
      final credentials = _Credentials();
      final account = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(account.dispose);

      await account.signIn('first');
      final old = account.collection(101);
      await oldStarted.future;
      await account.signIn('second');
      finishOld.complete();
      expect(await old, isNull);
      expect((await account.collection(101))?.tags, ['新账号']);

      revoke = true;
      await expectLater(
        account.collection(101, refresh: true),
        throwsA(isA<BangumiAccountException>()),
      );
      expect(account.profile, isNull);
      expect(account.hasSavedCredentials, isTrue);
      expect(account.restoreError, contains('重新连接'));
      expect(bangumiSettingsStatus(account).tone, SettingsStatusTone.caution);
      expect(await account.collection(101), isNull);
    },
  );

  test(
    'a failed startup restore can be retried without another token',
    () async {
      final api = await _serve((request) => _reply(request, _profile(1, '')));
      final credentials = _Credentials();
      final initial = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(initial.dispose);
      await initial.signIn('test-token');
      final reopened = BangumiAccount(credentials: credentials, apiBase: api);
      addTearDown(reopened.dispose);
      credentials.problem = AccountProblem.locked;
      await reopened.restore();
      expect(reopened.profile, isNull);
      expect(reopened.restoreError, contains('钥匙串已锁定'));
      credentials.problem = null;
      await reopened.restore();
      expect(reopened.profile?.id, 1);
      expect(reopened.profile?.username, '1');
      expect(reopened.restoreError, isNull);
    },
  );
}

Future<Uri> _serve(FutureOr<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await handler(request);
    await request.response.close();
  });
  return Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
}

Map<String, Object> _profile(int id, String username) => {
  'id': id,
  'username': username,
  'nickname': '$username昵称',
};

void _reply(HttpRequest request, Map<String, Object?> data) {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(data));
}

class _Credentials implements CredentialStore {
  CredentialBundle? value;
  AccountProblem? problem;

  void _check(String reference) {
    expect(reference, 'comicnotes/bangumi/personal');
    if (problem != null) throw AccountException(problem!);
  }

  @override
  Future<CredentialBundle?> read(String reference) async {
    _check(reference);
    return value;
  }

  @override
  Future<void> write(String reference, CredentialBundle bundle) async {
    _check(reference);
    value = CredentialBundle.decode(bundle.encode());
  }

  @override
  Future<void> delete(String reference) async {
    _check(reference);
    value = null;
  }
}
