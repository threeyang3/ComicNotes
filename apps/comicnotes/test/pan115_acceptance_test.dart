import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/platform/openlist_web_authorization.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_source_115/comicnotes_source_115.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';

const _access = 'synthetic-access';
const _replacementAccess = 'synthetic-replacement-access';
const _otherAccess = 'synthetic-other-access';
const _refresh = 'synthetic-refresh';
const _replacementRefresh = 'synthetic-replacement-refresh';
const _rotatedAccess = 'synthetic-rotated-access';
const _rotatedRefresh = 'synthetic-rotated-refresh';
const _restoredAccess = 'synthetic-restored-access';
const _restoredRefresh = 'synthetic-restored-refresh';
const _uid = '734';
const _otherUid = '735';
const _directory = '18';
const _fid = '820154327934792423';
const _book = '卷 01 ＋.cbz';
const _accountName = '测试 115 账号';
const _contentHost = 'content.115.test';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const authorization = OpenListWebAuthorization();
  test(
    '115 preserves an annotated CBZ through reauthorization and restart',
    () async {
      final temporary = await Directory.systemTemp.createTemp('manjian-115-');
      addTearDown(() => temporary.delete(recursive: true));
      final workspace = Directory(await temporary.resolveSymbolicLinks());
      final fixture = await _Pan115Fixture.start(remoteArchive(count: 3));
      addTearDown(fixture.close);

      final messenger = binding.defaultBinaryMessenger;
      const web = MethodChannel('comicnotes/web-authorization');
      const platform = MethodChannel('comicnotes/platform');
      final credentials = <String, String>{};
      var access = _access;
      var starts = 0;
      var writes = 0;
      addTearDown(() {
        messenger.setMockMethodCallHandler(web, null);
        messenger.setMockMethodCallHandler(platform, null);
      });
      messenger.setMockMethodCallHandler(web, (call) async {
        if (call.method == 'cancel') return null;
        expect(call.method, 'start');
        expect(call.arguments['provider'], '115');
        starts++;
        final fragment = base64Encode(
          utf8.encode(
            jsonEncode({
              'driver_txt': '115cloud_go',
              'server_use': true,
              'access_token': access,
              'refresh_token': access == _replacementAccess
                  ? _replacementRefresh
                  : _refresh,
            }),
          ),
        );
        return 'https://api.oplist.org/#$fragment';
      });
      messenger.setMockMethodCallHandler(platform, (call) async {
        final key = call.arguments['key'] as String;
        switch (call.method) {
          case 'read':
            return credentials[key];
          case 'write':
            writes++;
            credentials[key] = call.arguments['value'] as String;
          case 'delete':
            credentials.remove(key);
          default:
            fail('Unexpected platform method ${call.method}');
        }
        return null;
      });

      AppDependencies? opened;
      Future<void> close() async {
        final deps = opened;
        if (deps == null) return;
        opened = null;
        deps.downloadQueue.stop();
        if (deps.offline.active case final id?) {
          final stopped = deps.offline.changes.firstWhere(
            (_) => deps.offline.active == null,
          );
          deps.offline.cancel(id);
          await stopped.timeout(const Duration(seconds: 5));
        }
        deps.sources.dispose();
        deps.downloadQueue.dispose();
        deps.preparations.dispose();
        deps.readingProgressSync.dispose();
        deps.nutstoreSync.dispose();
        deps.baiduImportUpload.dispose();
        deps.accounts.dispose();
        deps.agentSettings.dispose();
        for (final source
            in deps.sources.registry.sources
                .whereType<Pan115StorageSource>()
                .toList()) {
          source.session.revoke();
          deps.sources.registry.unregister(source.id);
        }
        fixture.closeClients();
        deps.readingStatistics.dispose();
        deps.personalReviews.dispose();
        deps.contentSearch?.dispose();
        await deps.personalData?.store.dispose();
        deps.database.dispose();
      }

      addTearDown(close);
      Future<AppDependencies> launch() async {
        final deps = opened = await openAppDependencies(
          isolatedTestDirectory: workspace,
        );
        deps.preparations.setWindowHidden(true);
        await _waitFor(deps.accounts, () => !deps.accounts.restoring);
        return deps;
      }

      await HttpOverrides.runWithHttpOverrides(() async {
        final first = await launch();
        final cloud = first.accounts.cloud;
        final records = first.accounts.accounts.records;
        expect(await cloud.connect115(), isFalse);
        expect(cloud.canRetry115Verification(null), isTrue);
        expect(cloud.status, contains('根目录验证失败（115 错误码 424242）'));
        expect(cloud.status, isNot(contains('private fixture response')));
        expect(fixture.requests, ['/open/user/info', '/open/ufile/files']);
        expect(records.all(), isEmpty);
        expect(credentials, isEmpty);
        expect(writes, 0);

        expect(await cloud.retry115Verification(), isFalse);
        expect(cloud.canRetry115Verification(null), isTrue);
        expect(cloud.status, contains('暂时无法验证'));
        expect(records.all(), isEmpty);
        expect(writes, 0);

        expect(await cloud.retry115Verification(), isTrue);
        expect(starts, 1);
        expect(cloud.canRetry115Verification(null), isFalse);
        expect(fixture.requests, [
          '/open/user/info',
          '/open/ufile/files',
          '/open/user/info',
          '/open/ufile/files',
          '/open/user/info',
          '/open/ufile/files',
        ]);
        final account = records.all().single;
        expect(account.provider, '115');
        expect(account.accountId, _uid);
        expect(account.lifecycle, SourceLifecycle.configured);
        expect(
          first.sources.registry.require(account.id),
          isA<Pan115StorageSource>(),
        );
        expect(writes, 1);
        final bundle = CredentialBundle.decode(
          credentials[account.credentialRef]!,
        );
        expect(bundle.accountId, _uid);
        expect(bundle.authProfileId, pan115OpenListAuthProfileId);

        final sources = first.sources;
        final browserSource = sources.sources.single;
        expect(browserSource.root, Pan115Locator.root);
        await sources.select(browserSource);
        expect(sources.state, DirectoryState.ready);
        await sources.enter(sources.entries.single);
        expect(sources.state, DirectoryState.ready);
        final candidate = sources.entries.single;
        expect(candidate.name, _book);
        expect(candidate.locator, Pan115Locator.file(_fid));
        final added = await sources.add(
          candidate,
          title: '第 1 卷',
          newSeriesTitle: '验收漫画',
        );
        final id = added!.entry.document.id;
        final originalReplica = added.entry.replica!;
        expect(added.entry.document.needsPreparation, isTrue);

        final reader = await first.preparations.open(id);
        final Digest pageDigest;
        final Annotation note;
        try {
          expect(reader.pageCount, 3);
          final page = await reader.readPage(1);
          await checkImage(page);
          pageDigest = sha256.convert(page);
          final now = DateTime.now().toUtc();
          final pageId = reader.pageAt(1).id;
          first.catalog.updateProgress(
            DocumentProgress(
              documentId: id,
              pageId: pageId,
              pageIndex: 1,
              updatedAt: now,
            ),
          );
          note = await NoteService(first.annotationStore).save(
            Annotation(
              id: 'renewal-note',
              documentId: id,
              pageId: pageId,
              kind: AnnotationKind.bookmark,
              body: '授权更新后仍保留',
              createdAt: now,
              updatedAt: now,
            ),
          );
        } finally {
          await reader.close();
        }
        expect(fixture.rangeReads, greaterThan(0));
        expect(fixture.wholeDownloads, 0);

        fixture.expiredBearers.add('Bearer $_access');
        await sources.refresh();
        expect(fixture.requests.reversed.take(2), [
          '/open/refreshToken',
          '/open/ufile/files',
        ]);
        expect(records.all().single.lifecycle, SourceLifecycle.repairRequired);
        expect(sources.registry.contains(account.id), isFalse);
        expect(sources.browsingBinding, isNull);
        expect(sources.entries, isEmpty);
        expect(sources.selected, account.id);
        expect(sources.path.last.locator, Pan115Locator.directory(_directory));
        expect(sources.directoryNeedsAuthorization, isTrue);

        access = _replacementAccess;
        expect(await cloud.connect115(reconnect: account.id), isTrue);
        expect(sources.selected, account.id);
        expect(sources.path.last.locator, Pan115Locator.directory(_directory));
        await _waitFor(sources, () => sources.state == DirectoryState.ready);
        expect(sources.entries.single.locator, candidate.locator);
        final replacement = records.all().single;
        expect(replacement.id, account.id);
        expect(replacement.credentialRef, isNot(account.credentialRef));
        expect(credentials.keys, [replacement.credentialRef]);
        expect(
          CredentialBundle.decode(credentials.values.single).accessToken,
          _replacementAccess,
        );

        access = _otherAccess;
        final renewedSource = sources.registry.require(account.id);
        expect(await cloud.connect115(reconnect: account.id), isFalse);
        expect(cloud.status, contains('请添加新来源'));
        expect(records.all().single.credentialRef, replacement.credentialRef);
        expect(sources.registry.require(account.id), same(renewedSource));
        expect(credentials.keys, [replacement.credentialRef]);
        expect(writes, 2);
        expect(await cloud.connect115(), isTrue);
        final other = records.all().singleWhere(
          (record) => record.accountId == _otherUid,
        );
        expect(other.id, isNot(account.id));
        expect(sources.registry.require(account.id), same(renewedSource));
        expect(sources.registry.contains(other.id), isTrue);
        await cloud.disconnect(other.id);

        final kept = first.catalog.entries.single;
        expect(kept.document.id, id);
        expect(kept.replica!.id, originalReplica.id);
        expect(kept.replica!.sourceId, account.id);
        expect(kept.replica!.locator, candidate.locator);
        expect(kept.progress?.pageId, note.pageId);
        expect(kept.progress?.pageIndex, 1);
        expect(
          first.annotationStore.forDocument(id).single.toJson(),
          note.toJson(),
        );
        final readsBeforeReopen = fixture.rangeReads;
        final linksBeforeReopen = fixture.downloadLinkBearers.length;
        final requestsBeforeReopen = fixture.requests.length;
        final renewedReader = await first.preparations.open(id);
        try {
          expect(sha256.convert(await renewedReader.readPage(1)), pageDigest);
        } finally {
          await renewedReader.close();
        }
        expect(
          fixture.requests.skip(requestsBeforeReopen),
          contains('/open/folder/get_info'),
        );
        expect(fixture.lastFileApiBearer, 'Bearer $_replacementAccess');
        expect(fixture.rangeReads, readsBeforeReopen);
        expect(fixture.downloadLinkBearers, hasLength(linksBeforeReopen));

        expect(
          await first.localStorage.clearCache(StorageCacheKind.remoteRanges),
          CacheCleanupResult.cleared,
        );
        final uncachedReader = await first.preparations.open(id);
        try {
          expect(sha256.convert(await uncachedReader.readPage(1)), pageDigest);
        } finally {
          await uncachedReader.close();
        }
        expect(fixture.rangeReads, greaterThan(readsBeforeReopen));
        expect(
          fixture.downloadLinkBearers.length,
          greaterThan(linksBeforeReopen),
        );
        expect(fixture.downloadLinkBearers.last, 'Bearer $_replacementAccess');
        expect(fixture.wholeDownloads, 0);

        fixture.expiredBearers.add('Bearer $_replacementAccess');
        final writesBeforeRotation = writes;
        await Future.wait([
          renewedSource.stat(candidate.locator),
          renewedSource.list(Pan115Locator.directory(_directory)),
        ]);
        expect(fixture.refreshTokens, [_refresh, _replacementRefresh]);
        expect(writes, writesBeforeRotation + 1);
        final rotated = CredentialBundle.decode(
          credentials[replacement.credentialRef]!,
        );
        expect(rotated.accessToken, _rotatedAccess);
        expect(rotated.refreshToken, _rotatedRefresh);
        expect(rotated.revision, 2);
        expect(rotated.accountId, account.accountId);
        final saved = records.all().singleWhere((row) => row.id == account.id);
        expect(saved.credentialRef, replacement.credentialRef);
        expect(saved.lifecycle, SourceLifecycle.configured);

        final queue = first.downloadQueue;
        expect(queue.enqueue(id), DownloadEnqueueResult.added);
        queue.start();
        await _waitFor(
          queue,
          () => switch (queue.itemFor(id)?.state) {
            DownloadQueueState.completed ||
            DownloadQueueState.needsAttention => true,
            _ => false,
          },
        );
        expect(
          queue.itemFor(id)?.state,
          DownloadQueueState.completed,
          reason: first.offline.status(id)?.error ?? queue.itemFor(id)?.reason,
        );
        expect(fixture.wholeDownloads, 1);
        await close();

        final requestCount = fixture.requests.length;
        final reopened = await launch();
        expect(
          reopened.sources.sources
              .singleWhere((source) => !source.disconnected)
              .id,
          account.id,
        );
        expect(reopened.sources.registry.contains(other.id), isFalse);
        final restoredSource = reopened.sources.registry.require(account.id);
        expect(restoredSource, isA<Pan115StorageSource>());
        expect(reopened.catalog.entries.single.document.id, id);
        expect(reopened.catalog.entries.single.progress?.pageIndex, 1);
        expect(
          reopened.annotationStore.forDocument(id).single.toJson(),
          note.toJson(),
        );
        expect(
          reopened.downloadQueue.itemFor(id)?.state,
          DownloadQueueState.completed,
        );
        expect(fixture.requests, hasLength(requestCount));

        expect((await restoredSource.stat(candidate.locator)).name, _book);
        expect(fixture.requests.skip(requestCount), ['/open/folder/get_info']);
        expect(fixture.lastFileApiBearer, 'Bearer $_rotatedAccess');
        expect(writes, writesBeforeRotation + 1);

        // Requiring a second rotation proves the cold runtime restored the
        // new refresh token as well as the new access token.
        fixture.expiredBearers.add('Bearer $_rotatedAccess');
        expect((await restoredSource.stat(candidate.locator)).name, _book);
        expect(fixture.refreshTokens, [
          _refresh,
          _replacementRefresh,
          _rotatedRefresh,
        ]);
        expect(fixture.lastFileApiBearer, 'Bearer $_restoredAccess');
        expect(writes, writesBeforeRotation + 2);
        final renewedAgain = CredentialBundle.decode(
          credentials[replacement.credentialRef]!,
        );
        expect(renewedAgain.accessToken, _restoredAccess);
        expect(renewedAgain.refreshToken, _restoredRefresh);
        expect(renewedAgain.revision, 3);
        expect(starts, 4);

        final offlineRequestCount = fixture.requests.length;
        await fixture.disconnectNetwork();
        await expectLater(
          reopened.sources.registry
              .require(account.id)
              .stat(Pan115Locator.root),
          throwsA(
            isA<SourceException>().having(
              (error) => error.kind,
              'kind',
              SourceErrorKind.offline,
            ),
          ),
        );
        final localReader = await reopened.preparations.open(id);
        try {
          expect(localReader.id, id);
          expect(
            localReader.pageAt(1).id,
            reopened.catalog.entries.single.progress?.pageId,
          );
          expect(sha256.convert(await localReader.readPage(1)), pageDigest);
        } finally {
          await localReader.close();
        }
        expect(reopened.sources.registry.contains(account.id), isTrue);
        await reopened.accounts.cloud.disconnect(account.id);
        expect(credentials, isEmpty);
        expect(reopened.sources.registry.contains(account.id), isFalse);
        expect(fixture.requests, hasLength(offlineRequestCount));
        expect(starts, 4);
      }, fixture);
    },
    skip: !authorization.available,
  );
}

Future<void> _waitFor(Listenable model, bool Function() ready) async {
  final result = Completer<void>();
  void check() {
    if (ready() && !result.isCompleted) result.complete();
  }

  model.addListener(check);
  try {
    check();
    await result.future.timeout(const Duration(seconds: 10));
  } finally {
    model.removeListener(check);
  }
}

final class _Pan115Fixture extends HttpOverrides {
  _Pan115Fixture(this.server, this.bytes)
    : hash = sha1.convert(bytes).toString();

  static Future<_Pan115Fixture> start(Uint8List bytes) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _Pan115Fixture(server, bytes);
    server.listen(fixture._respond);
    return fixture;
  }

  final HttpServer server;
  final Uint8List bytes;
  final String hash;
  final requests = <String>[];
  final downloadLinkBearers = <String?>[];
  final expiredBearers = <String>{};
  final refreshTokens = <String?>[];
  String? lastFileApiBearer;
  final _clients = <HttpClient>[];
  Future<void>? _stopped;
  int rangeReads = 0, wholeDownloads = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    _clients.add(client);
    return _FixtureHttpClient(client, server.port);
  }

  void closeClients() {
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }

  Future<void> close() async {
    closeClients();
    await disconnectNetwork();
  }

  Future<void> disconnectNetwork() => _stopped ??= server.close(force: true);

  Future<void> _respond(HttpRequest request) async {
    requests.add(request.uri.path);
    final response = request.response;
    final upstream = request.headers.value('x-fixture-host');
    final bearer = request.headers.value(HttpHeaders.authorizationHeader);
    if (upstream == 'passportapi.115.com' &&
        request.method == 'POST' &&
        request.uri.path == '/open/refreshToken' &&
        bearer == null) {
      final form = await utf8.decoder.bind(request).join();
      final token = Uri.splitQueryString(form)['refresh_token'];
      refreshTokens.add(token);
      final replacement = switch (token) {
        _replacementRefresh => (_rotatedAccess, _rotatedRefresh),
        _rotatedRefresh => (_restoredAccess, _restoredRefresh),
        _ => null,
      };
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode(
          replacement == null
              ? {'state': false, 'code': 40140120}
              : {
                  'state': true,
                  'data': {
                    'access_token': replacement.$1,
                    'refresh_token': replacement.$2,
                    'expires_in': 3600,
                  },
                },
        ),
      );
    } else if (upstream == _contentHost && bearer == null) {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range == null) {
        wholeDownloads++;
        response.contentLength = bytes.length;
        response.add(bytes);
      } else {
        rangeReads++;
        final bounds = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
        final start = int.parse(bounds[1]!);
        final end = int.parse(bounds[2]!);
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${bytes.length}',
        );
        response.contentLength = end - start + 1;
        response.add(Uint8List.sublistView(bytes, start, end + 1));
      }
    } else if (upstream == 'proapi.115.com' &&
        const {
          'Bearer $_access',
          'Bearer $_replacementAccess',
          'Bearer $_otherAccess',
          'Bearer $_rotatedAccess',
          'Bearer $_restoredAccess',
        }.contains(bearer)) {
      lastFileApiBearer = bearer;
      final uri = request.uri;
      final query = uri.queryParameters;
      final body = switch ((request.method, uri.path, query['cid'])) {
        _ when expiredBearers.contains(bearer) => {'state': false, 'code': 99},
        ('GET', '/open/user/info', _) => {
          'state': true,
          'data': {
            'user_id': bearer == 'Bearer $_otherAccess' ? _otherUid : _uid,
            'user_name': _accountName,
          },
        },
        ('GET', '/open/ufile/files', '0') when requests.length == 2 => {
          'state': false,
          'code': 424242,
          'message': 'private fixture response',
        },
        ('GET', '/open/ufile/files', '0') when requests.length == 4 => {
          'state': false,
          'code': 770004,
        },
        ('GET', '/open/ufile/files', '0') => _listing('0', {
          'fid': _directory,
          'pid': '0',
          'fc': '0',
          'fn': '测试文件夹',
        }),
        ('GET', '/open/ufile/files', _directory) => _listing(_directory, {
          'fid': _fid,
          'pid': _directory,
          'fc': '1',
          'fn': _book,
          'fs': bytes.length,
          'sha1': hash,
          'pc': 'fixture-pick',
        }),
        ('GET', '/open/folder/get_info', _) when query['file_id'] == _fid => {
          'state': true,
          'data': {
            'file_id': _fid,
            'file_category': '1',
            'file_name': _book,
            'size_byte': bytes.length,
            'sha1': hash,
            'pick_code': 'fixture-pick',
          },
        },
        ('POST', '/open/ufile/downurl', _)
            when await utf8.decoder.bind(request).join() ==
                'pick_code=fixture-pick' =>
          {
            'state': true,
            'data': {
              _fid: {
                'file_size': bytes.length,
                'sha1': hash,
                'pick_code': 'fixture-pick',
                'url': {'url': 'https://$_contentHost/book'},
              },
            },
          },
        _ => null,
      };
      if (body == null) {
        response.statusCode = HttpStatus.notFound;
      } else {
        if (uri.path == '/open/ufile/downurl') downloadLinkBearers.add(bearer);
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(body));
      }
    } else {
      response.statusCode = HttpStatus.forbidden;
    }
    await response.close();
  }

  Map<String, Object> _listing(String cid, Map<String, Object> entry) => {
    'state': true,
    'count': 1,
    'offset': 0,
    'cid': cid,
    'data': [entry],
  };
}

final class _FixtureHttpClient implements HttpClient {
  _FixtureHttpClient(this._inner, this._port);

  final HttpClient _inner;
  final int _port;

  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (url.scheme != 'https' ||
        !{
          'proapi.115.com',
          'passportapi.115.com',
          _contentHost,
        }.contains(url.host)) {
      throw StateError('Unexpected outbound test request');
    }
    final target = url.replace(scheme: 'http', host: '127.0.0.1', port: _port);
    final request = await _inner.openUrl(method, target);
    request.headers.set('x-fixture-host', url.host);
    return request;
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
