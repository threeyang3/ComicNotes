import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

import 'online_catalog_test_fixture.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGd8AAAAASUVORK5CYII=',
);

CatalogConnection _connection({
  Uri? uri,
  String username = '',
  bool? allowHttp,
}) => CatalogConnection(
  id: 'connection-one',
  name: 'My catalog',
  uri: uri ?? Uri.parse('https://catalog.example/opds'),
  accountScope: OnlineCatalogService.accountScope(username),
  allowInsecureHttp: allowHttp ?? uri?.scheme == 'http',
);

CatalogEntry _pse(
  CatalogConnection connection, {
  int count = 2,
  String token = 'old',
  Uri? detailUri,
  Uri? sourceUri,
  String title = '漫画',
  String? summary = '已经保存的完整简介',
}) => CatalogEntry(
  id: 'urn:book:1',
  title: title,
  summary: summary,
  sourceUri: sourceUri ?? connection.uri,
  detailUri: detailUri,
  pse: CatalogPseLink(
    template: '${connection.uri.origin}/pages/{pageNumber}?signature=$token',
    count: count,
    mediaType: 'image/png',
  ),
);

CatalogEntry _file(CatalogConnection connection, {String token = 'old'}) =>
    CatalogEntry(
      id: 'urn:book:file',
      title: 'CBZ',
      sourceUri: connection.uri,
      links: [
        CatalogLink(
          uri: connection.uri.resolve('/book.cbz?signature=$token'),
          rel: 'http://opds-spec.org/acquisition',
          mediaType: 'application/vnd.comicbook+zip',
        ),
      ],
    );

Matcher get _cancelled => throwsA(
  predicate(
    (error) =>
        error is CatalogException && error.kind == CatalogErrorKind.cancelled ||
        error is SourceException && error.kind == SourceErrorKind.cancelled,
  ),
);

Future<HttpServer> _serve(FutureOr<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    try {
      await handler(request);
    } on SocketException {
      /* Client cancelled. */
    } on HttpException {
      /* Client rejected a body before completion. */
    }
  });
  return server;
}

Uri _uri(HttpServer server, [String path = '/opds']) =>
    Uri.parse('http://127.0.0.1:${server.port}$path');

String _pseXml({
  required String token,
  int count = 2,
  bool standalone = false,
}) {
  final entry =
      '''<entry xmlns="$atomNamespace" xmlns:p="$pseNamespace">
    <id>urn:book:1</id><title>漫画</title>
    <link rel="$pseStreamRelation" type="image/png"
      href="/pages/{pageNumber}?signature=$token" p:count="$count"/>
    </entry>''';
  return standalone
      ? entry
      : '<feed xmlns="$atomNamespace">$entry'
            '<link rel="next" href="/never-scan-next"/></feed>';
}

String _fileXml(String token) =>
    '''<feed xmlns="$atomNamespace"><entry><id>urn:book:file</id><title>CBZ</title>
    <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip"
    href="/book.cbz?signature=$token"/></entry></feed>''';

void main() {
  late CatalogTestFixture f;
  setUp(() async {
    f = await CatalogTestFixture.create();
  });
  tearDown(() => f.close());

  test(
    'construction and inactive document checks perform no vault or network work',
    () {
      expect(f.secretReads, isEmpty);
      expect(f.secretWrites, isEmpty);
      expect(f.secretDeletes, isEmpty);
      expect(
        f.service.ownsDocument(const DocumentId('ordinary-local-document')),
        isFalse,
      );
      expect(f.catalog.entries, isEmpty);
      expect(f.secretReads, isEmpty);
    },
  );

  test(
    'built-in cloud reads only the account token on demand and revokes on logout',
    () async {
      const origin = 'https://cloud.invalid';
      String? token = 'fixture-token';
      var reads = 0;
      f.service.dispose();
      f.service = f.newService(
        readManjianBearerToken: () {
          reads++;
          return token;
        },
      )..attach();
      final connection = f.service.syncBuiltinCloudConnection(
        signedIn: true,
        origin: origin,
      )!;
      final source = OnlineCatalogService.sourceId(connection.id);
      expect(f.registry.contains(source), isTrue);
      final browser = f.service.browser(connection);
      addTearDown(browser.dispose);
      expect(reads, 0);
      expect(
        await browser.http.authorizationProvider!(),
        'Bearer fixture-token',
      );
      expect(reads, 1);

      token = null;
      final expired = f.service.browser(connection);
      addTearDown(expired.dispose);
      final unauthorized = throwsA(
        isA<CatalogException>().having(
          (e) => e.kind,
          'kind',
          CatalogErrorKind.unauthorized,
        ),
      );
      await expectLater(expired.client.browse(), unauthorized);
      expect(reads, 2);
      expect(f.secretReads, isEmpty);
      expect(f.secretWrites, isEmpty);

      f.service.syncBuiltinCloudConnection(signedIn: false, origin: origin);
      expect(f.service.store.isConnected(connection.id), isFalse);
      expect(f.registry.contains(source), isFalse);
      await expectLater(browser.client.browse(), _cancelled);
      expect(() => f.service.browser(connection), unauthorized);
    },
  );

  test(
    'synced built-in directories remain disconnected until Manjian signs in',
    () async {
      const origin = 'https://cloud.invalid';
      final connection = f.service.syncBuiltinCloudConnection(
        signedIn: true,
        origin: origin,
      )!;
      final directory = connection.uri
          .resolve('/v1/opds/browse')
          .replace(queryParameters: {'path': '漫画/第一卷'});
      final book = _pse(connection, sourceUri: directory);
      f.service.store.remember(connection, book, favorite: true);
      f.service.store.remember(
        connection,
        CatalogEntry(
          id: 'urn:book:2',
          title: '私有地址',
          sourceUri: directory.replace(
            queryParameters: {'path': '漫画', 'token': 'private'},
          ),
        ),
        favorite: true,
      );
      final payload = jsonEncode(f.service.store.syncSnapshot().toJson());
      expect(payload, isNot(contains('private')));
      expect(payload, isNot(contains('signature')));
      final receiver = await CatalogTestFixture.create();
      addTearDown(receiver.close);
      final service = receiver.service..attach();
      service.store.mergeSyncSnapshots([
        CatalogSyncSnapshot.decode(jsonDecode(payload)),
      ]);
      final restored = service.store.connections.single;
      expect(service.store.syncFeedUri(restored.id, book.id), directory);
      expect(service.store.syncFeedUri(restored.id, 'urn:book:2'), isNull);
      expect(service.store.isConnected(restored.id), isFalse);
      expect(() => service.browser(restored), throwsA(isA<CatalogException>()));
      expect(
        service.syncBuiltinCloudConnection(signedIn: true, origin: origin)?.id,
        restored.id,
      );
      expect(service.store.isConnected(restored.id), isTrue);
      expect(receiver.secretReads, isEmpty);
      expect(receiver.vault, isEmpty);
    },
  );

  test(
    'restored cloud connection waits for the matching account origin',
    () async {
      const id = OnlineCatalogService.builtinCloudConnectionId;
      final saved = CatalogConnection(
        id: id,
        name: 'Cloud',
        uri: Uri.parse('https://previous.invalid/v1/opds/catalog'),
        accountScope: OnlineCatalogService.builtinCloudAccountScope,
      );
      f.service.store.saveConnection(saved);
      f.service.dispose();
      var reads = 0;
      f.service = f.newService(
        readManjianBearerToken: () {
          reads++;
          return 'fixture-token';
        },
      )..attach();
      final source = OnlineCatalogService.sourceId(id);
      expect(f.registry.contains(source), isFalse);
      expect(() => f.service.browser(saved), throwsA(isA<CatalogException>()));
      for (final origin in [
        'https://other.invalid',
        'https://user@previous.invalid',
        'https://previous.invalid/extra',
        'https://previous.invalid?query',
      ]) {
        expect(
          f.service.syncBuiltinCloudConnection(signedIn: true, origin: origin),
          isNull,
        );
        expect(f.registry.contains(source), isFalse);
        expect(f.service.store.isConnected(id), isFalse);
      }
      expect(reads, 0);
      expect(f.service.store.connectionById(id)!.uri, saved.uri);
      final current = f.service.syncBuiltinCloudConnection(
        signedIn: true,
        origin: 'https://previous.invalid/',
      )!;
      final browser = f.service.browser(current);
      addTearDown(browser.dispose);
      expect(
        await browser.http.authorizationProvider!(),
        'Bearer fixture-token',
      );
      expect(
        f.service.syncBuiltinCloudConnection(
          signedIn: true,
          origin: 'https://other.invalid',
        ),
        isNull,
      );
      await expectLater(browser.client.browse(), _cancelled);
      expect(reads, 1);
    },
  );

  test('manual connections cannot register the built-in account id', () async {
    final reserved = CatalogConnection(
      id: OnlineCatalogService.builtinCloudConnectionId,
      name: 'Manual',
      uri: Uri.parse('https://other.invalid/opds'),
      accountScope: 'anonymous',
    );
    await expectLater(
      f.service.saveConnection(reserved, username: '', password: ''),
      throwsA(isA<CatalogException>()),
    );
    expect(f.service.store.connectionById(reserved.id), isNull);
  });

  test('cloud token reads track rotation and cannot cross logout', () async {
    const origin = 'https://cloud.invalid';
    final pending = Completer<String?>();
    FutureOr<String?> token = 'initial';
    f.service.dispose();
    f.service = f.newService(readManjianBearerToken: () => token)..attach();
    final connection = f.service.syncBuiltinCloudConnection(
      signedIn: true,
      origin: origin,
    )!;
    final browser = f.service.browser(connection);
    addTearDown(browser.dispose);
    final auth = browser.http.authorizationProvider!;
    expect(await auth(), 'Bearer initial');
    token = 'updated';
    expect(await auth(), 'Bearer updated');
    token = pending.future;
    final delayed = Future<String?>.sync(auth);
    f.service.syncBuiltinCloudConnection(signedIn: false, origin: origin);
    f.service.syncBuiltinCloudConnection(signedIn: true, origin: origin);
    pending.complete('stale');
    await expectLater(delayed, _cancelled);
    await expectLater(Future<String?>.sync(auth), _cancelled);
  });

  test(
    'simultaneous prepare is idempotent and does not create formal holdings',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(connection);
      final choice = f.service.choices(entry).single;
      final values = await Future.wait([
        f.service.prepare(connection, entry, choice),
        f.service.prepare(connection, entry, choice),
      ]);
      expect(values.first.documentId, values.last.documentId);
      expect(f.db.select('SELECT id FROM documents'), hasLength(1));
      expect(f.db.select('SELECT id FROM series'), isEmpty);
      expect(f.db.select('SELECT id FROM publications'), isEmpty);
      expect(f.catalog.entries, isEmpty);
      final repeated = await f.service.prepare(connection, entry, choice);
      expect(repeated.documentId, values.first.documentId);
      final versions = await Future.wait([
        f.service.prepare(connection, entry, choice, newVersion: true),
        f.service.prepare(connection, entry, choice, newVersion: true),
      ]);
      expect(versions.first.documentId, versions.last.documentId);
      expect(versions.first.documentId, isNot(values.first.documentId));
      expect(f.db.select('SELECT id FROM documents'), hasLength(2));
    },
  );

  test(
    'failed replica commit rolls back the technical document and can retry',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      f.db.execute(
        '''CREATE TRIGGER fail_catalog_replica BEFORE INSERT ON document_replicas
      BEGIN SELECT RAISE(ABORT, 'isolated fixture failure'); END''',
      );
      await expectLater(
        f.service.prepare(connection, entry, f.service.choices(entry).single),
        throwsA(isA<Exception>()),
      );
      expect(f.db.select('SELECT id FROM documents'), isEmpty);
      expect(f.db.select('SELECT document_id FROM catalog_resources'), isEmpty);
      f.db.execute('DROP TRIGGER fail_catalog_replica');
      await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      expect(f.db.select('SELECT id FROM documents'), hasLength(1));
      expect(f.db.select('SELECT id FROM document_replicas'), hasLength(1));
    },
  );

  test(
    'late credential write cannot revive a disconnected or newer login',
    () async {
      final connection = _connection(username: 'reader');
      await f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'old',
      );
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeWrite = (key, value) async {
        if (key.endsWith('/auth') && value.contains('stale')) {
          entered.complete();
          await release.future;
        }
      };
      final stale = f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'stale',
      );
      final failed = expectLater(stale, _cancelled);
      await entered.future;
      expect(f.service.store.isConnected(connection.id), isFalse);
      expect(
        () => f.service.browser(connection),
        throwsA(isA<CatalogException>()),
      );
      final disconnect = f.service.disconnect(connection);
      final reconnect = f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'newest',
      );
      release.complete();
      await failed;
      await disconnect;
      await reconnect;
      expect(f.service.store.isConnected(connection.id), isTrue);
      expect(
        jsonDecode(
          f.vault.entries.singleWhere((e) => e.key.endsWith('/auth')).value,
        )['password'],
        'newest',
      );
    },
  );

  test(
    'cancelled remember cannot erase a newer protected snapshot after reconnect',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeWrite = (key, value) async {
        if (value.contains('stale-title')) {
          entered.complete();
          await release.future;
        }
      };
      final stale = f.service.remember(
        connection,
        _pse(connection, title: 'stale-title'),
      );
      final failed = expectLater(stale, _cancelled);
      await entered.future;
      final disconnect = f.service.disconnect(connection);
      final reconnect = f.service.saveConnection(
        connection,
        username: '',
        password: '',
      );
      release.complete();
      await failed;
      await disconnect;
      await reconnect;
      final fresh = _pse(connection, token: 'new', title: 'fresh-title');
      await f.service.remember(connection, fresh, favorite: true);
      expect(
        (await f.service.accessEntry(connection, fresh.id)).title,
        'fresh-title',
      );
      expect(f.vault.values.single, contains('signature=new'));
      final stored = f.service.store.savedEntry(connection.id, fresh.id)!;
      expect(stored.entry.title, 'fresh-title');
      expect(stored.entry.pse, isNull);
      expect(stored.entry.toJson().toString(), isNot(contains('signature=')));
    },
  );

  test(
    'dispose revokes a pending first login even without an active session',
    () async {
      final connection = _connection(username: 'reader');
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeWrite = (_, _) async {
        entered.complete();
        await release.future;
      };
      final saving = f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'pending',
      );
      final failed = expectLater(saving, _cancelled);
      await entered.future;
      f.service.dispose();
      release.complete();
      await failed;
      expect(f.vault, isEmpty);
      expect(f.service.store.connections, isEmpty);
    },
  );

  test(
    'prepare cancelled during its vault write leaves no orphan document',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeWrite = (_, _) async {
        entered.complete();
        await release.future;
      };
      final entry = _pse(connection);
      final preparing = f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final failed = expectLater(preparing, _cancelled);
      await entered.future;
      final disconnect = f.service.disconnect(connection);
      release.complete();
      await failed;
      await disconnect;
      expect(f.db.select('SELECT id FROM documents'), isEmpty);
      expect(f.db.select('SELECT document_id FROM catalog_resources'), isEmpty);
    },
  );

  test(
    'failed initial metadata commit removes its otherwise orphaned access secret',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      f.db.execute(
        '''CREATE TRIGGER fail_retention BEFORE INSERT ON catalog_entries
      BEGIN SELECT RAISE(ABORT, 'isolated fixture failure'); END''',
      );
      await expectLater(
        f.service.remember(connection, _pse(connection)),
        throwsA(isA<Exception>()),
      );
      expect(f.vault, isEmpty);
      expect(f.service.store.savedEntries(), isEmpty);
    },
  );

  test(
    'failed initial connection commit removes its orphaned credential',
    () async {
      final connection = _connection(username: 'reader');
      f.db.execute(
        '''CREATE TRIGGER fail_catalog_connection BEFORE INSERT ON catalog_connections
      BEGIN SELECT RAISE(ABORT, 'isolated fixture failure'); END''',
      );
      await expectLater(
        f.service.saveConnection(
          connection,
          username: 'reader',
          password: 'fixture-secret',
        ),
        throwsA(isA<Exception>()),
      );
      expect(f.vault, isEmpty);
      expect(f.service.store.connections, isEmpty);
      f.db.execute('DROP TRIGGER fail_catalog_connection');
      await f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'retry-secret',
      );
      expect(f.service.store.isConnected(connection.id), isTrue);
      expect(f.vault.values.single, contains('retry-secret'));
    },
  );

  test(
    'detail and file callers share one refresh while cancellation keeps the other waiter alive',
    () async {
      var now = DateTime.utc(2026);
      f.service.dispose();
      f.service = f.newService(now: () => now);
      final received = Completer<void>(), release = Completer<void>();
      var catalogRequests = 0;
      final server = await _serve((request) async {
        if (request.uri.path == '/opds') {
          catalogRequests++;
          if (!received.isCompleted) received.complete();
          await release.future;
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(_fileXml('fresh'));
        } else {
          request.response.headers.set('etag', '"unchanged"');
          request.response.headers.set(
            'content-type',
            'application/vnd.comicbook+zip',
          );
          request.response.contentLength = 100;
        }
        await request.response.close();
      });
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final beforeWrites = f.secretWrites.length;
      now = now.add(const Duration(seconds: 31));
      final cancelled = CancellationController();
      final detail = f.service.refreshAccessEntry(
        connection,
        entry.id,
        cancellation: cancelled.token,
      );
      final rejected = expectLater(detail, _cancelled);
      final source = f.registry.require(
        OnlineCatalogService.sourceId(connection.id),
      );
      final stat = source.stat(SourceLocator(resource.documentId.value));
      await received.future;
      cancelled.cancel();
      await rejected;
      expect(catalogRequests, 1);
      release.complete();
      expect((await stat).size, 100);
      expect(catalogRequests, 1);
      expect(f.secretWrites.length, beforeWrites + 1);
      expect(f.vault.values.single, contains('signature=fresh'));
    },
  );

  test(
    'last file waiter cancels the old refresh and a retry cannot join or publish that response',
    () async {
      var now = DateTime.utc(2026);
      f.service.dispose();
      f.service = f.newService(now: () => now);
      final received = Completer<void>(), release = Completer<void>();
      final finished = Completer<void>();
      var catalogRequests = 0;
      final signatures = <String?>[];
      final server = await _serve((request) async {
        if (request.uri.path == '/opds') {
          final requestNumber = ++catalogRequests;
          if (requestNumber == 1) {
            received.complete();
            await release.future;
          }
          try {
            request.response.headers.contentType = ContentType(
              'application',
              'atom+xml',
              charset: 'utf-8',
            );
            request.response.write(
              _fileXml(requestNumber == 1 ? 'abandoned' : 'retry'),
            );
            await request.response.close();
          } finally {
            if (requestNumber == 1) finished.complete();
          }
        } else {
          signatures.add(request.uri.queryParameters['signature']);
          request.response.headers.set('etag', '"unchanged"');
          request.response.headers.set(
            'content-type',
            'application/vnd.comicbook+zip',
          );
          request.response.contentLength = 100;
          await request.response.close();
        }
      });
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final beforeWrites = f.secretWrites.length;
      now = now.add(const Duration(seconds: 31));
      final source = f.registry.require(
        OnlineCatalogService.sourceId(connection.id),
      );
      final locator = SourceLocator(resource.documentId.value);
      final cancelled = CancellationController();
      final pending = source.stat(locator, cancellation: cancelled.token);
      final rejected = expectLater(pending, _cancelled);
      await received.future;
      cancelled.cancel();
      await rejected;
      // The abandoned response remains held. A fresh explicit retry must not
      // join it and wait for its URL, even though both requests use one entry.
      final retry = await source
          .stat(locator)
          .timeout(const Duration(seconds: 5));
      expect(retry.size, 100);
      expect(catalogRequests, 2);
      expect(signatures, ['retry']);
      release.complete();
      await finished.future;
      await Future<void>.delayed(Duration.zero);
      expect(f.secretWrites.length, beforeWrites + 1);
      expect(f.vault.values.single, contains('signature=retry'));
      expect(f.vault.values.single, isNot(contains('abandoned')));
    },
  );

  test(
    'cancelled refresh cannot repopulate a late protected snapshot read',
    () async {
      var requests = 0;
      final server = await _serve((request) async {
        requests++;
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        request.response.write(_fileXml('server'));
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      await f.service.remember(connection, entry);
      f.service.dispose();
      f.service = f.newService();
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeRead = (_) async {
        entered.complete();
        await release.future;
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final cancellation = CancellationController();
      final refresh = f.service.refreshAccessEntry(
        connection,
        entry.id,
        cancellation: cancellation.token,
      );
      final rejected = expectLater(refresh, _cancelled);
      await entered.future;
      cancellation.cancel();
      await rejected;
      await f.service.remember(
        connection,
        _file(connection, token: 'newer-selection'),
      );
      release.complete();
      await Future<void>.delayed(Duration.zero);
      final current = await f.service.accessEntry(connection, entry.id);
      expect(
        current.links.single.uri.queryParameters['signature'],
        'newer-selection',
      );
      expect(requests, 0);
    },
  );

  for (final readingAuthorization in [false, true]) {
    test(
      'cancelled refreshes retain the limit until ${readingAuthorization ? 'authorization' : 'snapshot'} reads settle',
      () async {
        var requests = 0;
        final server = await _serve((request) async {
          requests++;
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(_fileXml('after-release'));
          await request.response.close();
        });
        final connection = _connection(
          uri: _uri(server),
          username: readingAuthorization ? 'reader' : '',
        );
        await f.service.saveConnection(
          connection,
          username: readingAuthorization ? 'reader' : '',
          password: readingAuthorization ? 'fixture-secret' : '',
        );
        final entry = _file(connection);
        await f.service.remember(connection, entry);
        if (!readingAuthorization) {
          f.service.dispose();
          f.service = f.newService();
        }
        final beforeWrites = f.secretWrites.length;
        final release = Completer<void>();
        var entered = Completer<void>();
        var reads = 0;
        f.beforeRead = (key) async {
          if (key.endsWith('/auth') != readingAuthorization) return;
          reads++;
          entered.complete();
          await release.future;
        };
        try {
          // Each retry is a distinct owner; cancelled owners must retain their
          // slots while an uncancellable platform read is still outstanding.
          for (var i = 0; i < 24; i++) {
            final cancellation = CancellationController();
            final pending = f.service.refreshAccessEntry(
              connection,
              entry.id,
              cancellation: cancellation.token,
            );
            final rejected = expectLater(pending, _cancelled);
            await entered.future.timeout(const Duration(seconds: 5));
            cancellation.cancel();
            await rejected.timeout(const Duration(seconds: 5));
            entered = Completer<void>();
          }
          final excessCancellation = CancellationController();
          final excess = f.service
              .refreshAccessEntry(
                connection,
                entry.id,
                cancellation: excessCancellation.token,
              )
              .then<Object?>(
                (_) => 'completed',
                onError: (Object error) => error,
              );
          final outcome = await Future.any([
            excess,
            entered.future.then<Object?>((_) => 'started extra read'),
          ]).timeout(const Duration(seconds: 5));
          excessCancellation.cancel();
          await excess;
          expect(
            outcome,
            isA<CatalogException>().having(
              (error) => error.kind,
              'kind',
              CatalogErrorKind.unavailable,
            ),
          );
          expect(reads, 24);
          expect(requests, 0);
          expect(f.secretWrites.length, beforeWrites);

          release.complete();
          await Future<void>.delayed(Duration.zero);
          f.beforeRead = null;
          final refreshed = await f.service
              .refreshAccessEntry(connection, entry.id)
              .timeout(const Duration(seconds: 5));
          expect(requests, 1);
          expect(
            refreshed.links.single.uri.queryParameters['signature'],
            'after-release',
          );
          expect(f.secretWrites.length, beforeWrites + 1);
        } finally {
          if (!release.isCompleted) release.complete();
          await Future<void>.delayed(Duration.zero);
        }
      },
    );
  }

  test(
    'disconnect cancels a refresh promptly while its snapshot read remains held',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      await f.service.remember(connection, entry);
      f.service.dispose();
      f.service = f.newService();
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeRead = (_) async {
        entered.complete();
        await release.future;
      };
      try {
        // No caller token: revoking the source session must still end the wait.
        final pending = f.service.refreshAccessEntry(connection, entry.id);
        final rejected = expectLater(pending, _cancelled);
        await entered.future;
        await f.service.disconnect(connection);
        await rejected.timeout(const Duration(seconds: 5));
        expect(f.vault, isEmpty);
      } finally {
        release.complete();
        await Future<void>.delayed(Duration.zero);
      }
    },
  );

  test(
    'cancelled observation skips a queued vault commit but explicit saves complete',
    () async {
      final responded = Completer<void>();
      final server = await _serve((request) async {
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        request.response.write(_fileXml('cancelled-observation'));
        await request.response.close();
        responded.complete();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      await f.service.remember(connection, entry);
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeWrite = (_, value) async {
        if (value.contains('explicit-save')) {
          entered.complete();
          await release.future;
        }
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final saving = f.service.remember(
        connection,
        CatalogEntry(
          id: 'explicit-save',
          title: 'Explicit',
          sourceUri: connection.uri,
        ),
        favorite: true,
      );
      await entered.future;
      final cancellation = CancellationController();
      final refresh = f.service.refreshAccessEntry(
        connection,
        entry.id,
        cancellation: cancellation.token,
      );
      final rejected = expectLater(refresh, _cancelled);
      await responded.future;
      // Let the bounded localhost response reach the client while the earlier
      // explicit save deterministically holds the vault commit queue.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      cancellation.cancel();
      await rejected;
      release.complete();
      await saving;
      // A following explicit write drains the same serialized commit queue.
      await f.service.remember(
        connection,
        CatalogEntry(id: 'drain', title: 'Drain', sourceUri: connection.uri),
      );
      expect(
        f.service.store.savedEntry(connection.id, 'explicit-save')!.favorite,
        isTrue,
      );
      expect(
        f.vault.values.any((value) => value.contains('cancelled-observation')),
        isFalse,
      );
      expect(
        (await f.service.accessEntry(
          connection,
          entry.id,
        )).links.single.uri.queryParameters['signature'],
        'old',
      );
    },
  );

  test(
    'late protected snapshot read cannot repopulate a disconnected session',
    () async {
      final connection = _connection();
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(connection);
      await f.service.remember(connection, entry, favorite: true);
      f.service.dispose();
      f.service = f.newService();
      final entered = Completer<void>(), release = Completer<void>();
      f.beforeRead = (_) async {
        entered.complete();
        await release.future;
      };
      final pending = f.service.accessEntry(connection, entry.id);
      final failed = expectLater(pending, _cancelled);
      await entered.future;
      await f.service.disconnect(connection);
      release.complete();
      await failed;
      f.beforeRead = null;
      expect(f.vault, isEmpty);
      expect(
        f.service.store.savedEntry(connection.id, entry.id)!.favorite,
        isTrue,
      );
      await f.service.saveConnection(connection, username: '', password: '');
      await expectLater(
        f.service.accessEntry(connection, entry.id),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test(
    'stale safety settings and changed account cannot reactivate a connection',
    () async {
      final original = _connection(allowHttp: true);
      await f.service.saveConnection(original, username: '', password: '');
      final current = _connection(allowHttp: false);
      await f.service.saveConnection(current, username: '', password: '');
      expect(() => f.service.browser(original), _cancelled);
      final browser = f.service.browser(current);
      browser.dispose();
      await expectLater(
        f.service.saveConnection(
          _connection(username: 'other'),
          username: 'other',
          password: 'password',
        ),
        throwsA(isA<CatalogException>()),
      );
      expect(
        f.service.store.connectionById(current.id)!.accountScope,
        'anonymous',
      );
    },
  );

  test(
    'a device without a vault snapshot reopens a retained version only after reconnecting to the same account',
    () async {
      final requests = <String>[];
      final authorization = <String?>[];
      final server = await _serve((request) async {
        requests.add(request.uri.toString());
        authorization.add(
          request.headers.value(HttpHeaders.authorizationHeader),
        );
        if (request.uri.path == '/shelf/nested') {
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(_pseXml(token: 'current'));
        } else if (request.uri.path == '/pages/1') {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(_png);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server), username: 'reader');
      await f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'old',
      );
      final page = _uri(server, '/shelf/nested');
      final entry = _pse(connection, sourceUri: page);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final pageId = f.catalog.pagesForDocument(resource.documentId)[1].id;
      f.catalog.updateProgress(
        DocumentProgress(
          documentId: resource.documentId,
          pageIndex: 1,
          pageId: pageId,
          updatedAt: DateTime.utc(2026, 12),
        ),
      );
      final receiver = await CatalogTestFixture.create();
      addTearDown(receiver.close);
      final payload = jsonEncode(f.service.store.syncSnapshot().toJson());
      expect(payload, isNot(contains('signature=')));
      expect(payload, isNot(contains('reader')));
      final service = receiver.service..attach();
      service.store.mergeSyncSnapshots([
        CatalogSyncSnapshot.decode(jsonDecode(payload)),
      ]);
      final restored = service.store.connections.single;
      expect(restored.id, connection.id);
      expect(restored.allowInsecureHttp, isFalse);
      expect(service.store.isConnected(restored.id), isFalse);
      expect(receiver.vault, isEmpty);
      expect(service.store.syncFeedUri(connection.id, entry.id), page);
      await expectLater(
        service.open(resource.documentId, null),
        throwsA(isA<CatalogException>()),
      );
      await expectLater(
        service.saveConnection(
          _connection(uri: _uri(server), username: 'other'),
          username: 'other',
          password: 'other',
        ),
        throwsA(isA<CatalogException>()),
      );
      expect(requests, isEmpty);
      await service.saveConnection(
        connection,
        username: 'reader',
        password: 'new',
      );
      final opened = await service.open(resource.documentId, null);
      try {
        expect(opened.documentPages[1].id, pageId);
        expect(await opened.readPage(1), _png);
      } finally {
        await opened.close();
      }
      expect(requests, ['/shelf/nested', '/pages/1?signature=current']);
      expect(
        authorization,
        everyElement('Basic ${base64Encode(utf8.encode('reader:new'))}'),
      );
      expect(
        service.store.progressForDocument(resource.documentId)?.pageId,
        pageId,
      );
      expect(
        service.store.savedEntries(recentOnly: true).single.lastReadDocumentId,
        resource.documentId,
      );
    },
  );

  test(
    'a nested directory can issue fresh signed detail links across devices',
    () async {
      final requests = <String>[];
      var token = 'first';
      final server = await _serve((request) async {
        requests.add(request.uri.toString());
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        if (request.uri.path == '/shelf/nested') {
          request.response.write('''<feed xmlns="$atomNamespace">
            <entry><id>urn:book:1</id><title>漫画</title>
            <link rel="http://opds-spec.org/acquisition"
              type="application/vnd.comicbook+zip" href="/file.cbz"/>
            <link rel="alternate" type="application/atom+xml;type=entry"
              href="/details?signature=$token"/></entry></feed>''');
        } else if (request.uri.toString() == '/details?signature=$token') {
          final details = _pseXml(token: token, standalone: true);
          request.response.write(
            token == 'unidentified'
                ? details.replaceAll('<id>urn:book:1</id>', '')
                : details,
          );
        } else {
          request.response.statusCode = HttpStatus.forbidden;
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final browser = f.service.browser(connection);
      addTearDown(browser.dispose);
      final feedUri = _uri(server, '/shelf/nested');
      final feed = await browser.client.browse(uri: feedUri);
      final book = await browser.client.details(feed.entries.single);
      await f.service.remember(connection, book, favorite: true);
      final snapshot = f.service.store.syncSnapshot();
      expect(jsonEncode(snapshot.toJson()), isNot(contains('signature=')));
      final receiver = await CatalogTestFixture.create();
      addTearDown(receiver.close);
      final service = receiver.service;
      service.store.mergeSyncSnapshots([snapshot]);
      expect(service.store.syncFeedUri(connection.id, book.id), feedUri);
      await service.saveConnection(connection, username: '', password: '');
      for (final fresh in ['second', 'third']) {
        requests.clear();
        token = fresh;
        final entry = await service.refreshAccessEntry(connection, book.id);
        expect(requests, ['/shelf/nested', '/details?signature=$fresh']);
        expect(entry.pse!.template, endsWith('signature=$fresh'));
        expect(service.store.syncFeedUri(connection.id, book.id), feedUri);
      }
      token = 'unidentified';
      await expectLater(
        service.refreshAccessEntry(connection, book.id),
        throwsA(isA<CatalogException>()),
      );
      expect(receiver.vault.values.single, isNot(contains('unidentified')));
    },
  );

  test(
    'a signed feed and a different Atom ID cannot restore access by title',
    () async {
      final requests = <Uri>[];
      final server = await _serve((request) async {
        requests.add(request.uri);
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        request.response.write(
          _pseXml(token: 'other').replaceAll('urn:book:1', 'urn:book:2'),
        );
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(
        connection,
        sourceUri: _uri(server, '/nested?signature=private'),
      );
      f.service.store.remember(connection, entry, favorite: true);
      expect(f.service.store.syncFeedUri(connection.id, entry.id), isNull);
      await expectLater(
        f.service.refreshAccessEntry(connection, entry.id),
        throwsA(
          isA<CatalogException>().having(
            (e) => e.kind,
            'kind',
            CatalogErrorKind.unavailable,
          ),
        ),
      );
      expect(requests.map((e) => e.toString()), ['/opds']);
      expect(
        f.service.store.savedEntries(favoritesOnly: true).single.entryId,
        entry.id,
      );
      expect(f.vault, isEmpty);
      expect(f.secretWrites, isEmpty);
    },
  );

  test(
    'sync can recover an old protected feed hint once without reading credentials or publishing secrets',
    () async {
      final connection = _connection(username: 'reader');
      await f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'test-only',
      );
      final page = connection.uri.resolve('/shelf/nested');
      final entry = _pse(connection, sourceUri: page, token: 'private');
      await f.service.remember(connection, entry, favorite: true);
      f.db.execute(
        'UPDATE catalog_entry_sync SET feed_checked=0,feed_uri=NULL',
      );
      f.service.attach();
      expect(f.secretReads, isEmpty);
      final store = f.service.store;
      expect(store.syncFeedUri(connection.id, entry.id), isNull);
      var cancelled = false;
      f.beforeRead = (_) async {
        cancelled = true;
      };
      await expectLater(
        store.backfillSyncFeedUris!(
          guard: () {
            if (cancelled) throw StateError('cancelled');
          },
        ),
        throwsStateError,
      );
      expect(store.syncFeedUri(connection.id, entry.id), isNull);
      f.beforeRead = null;
      await store.backfillSyncFeedUris!(guard: () {});
      expect(store.syncFeedUri(connection.id, entry.id), page);
      await store.backfillSyncFeedUris!(guard: () {});
      expect(f.secretReads, hasLength(2));
      expect(f.secretReads, everyElement(contains('/entries/')));
      expect(
        f.db
            .select('SELECT snapshot_json FROM catalog_entries')
            .single['snapshot_json'],
        isNot(contains('private')),
      );
      f.service.dispose();
      expect(store.backfillSyncFeedUris, isNull);
    },
  );

  test(
    'PSE reopen refreshes one source page, rotates signed URL and preserves IDs',
    () async {
      var token = 'old';
      final requests = <Uri>[];
      final server = await _serve((request) async {
        requests.add(request.uri);
        if (request.uri.path == '/opds') {
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(_pseXml(token: token));
        } else if (request.uri.path.startsWith('/pages/') &&
            request.uri.queryParameters['signature'] == token) {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(_png);
        } else {
          request.response.statusCode = 403;
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final first = await f.service.open(resource.documentId, null);
      final pageIds = first.pages.map((p) => p.id).toList();
      expect(await first.readPage(0), _png);
      await first.close();
      expect(requests.map((r) => r.path), ['/pages/0']);
      token = 'new';
      final reopened = await f.service.open(resource.documentId, null);
      expect(reopened.pages.map((p) => p.id), pageIds);
      expect(await reopened.readPage(1), _png);
      await reopened.close();
      expect(requests.map((r) => r.path), ['/pages/0', '/opds', '/pages/1']);
      expect(requests.last.queryParameters['signature'], 'new');
      expect(
        f.service.store.savedEntry(connection.id, entry.id)!.entry.summary,
        '已经保存的完整简介',
      );
      expect(f.catalog.entries, isEmpty);
    },
  );

  test(
    'declared detail refresh never scans feeds and a late response cannot restore access',
    () async {
      final received = Completer<void>(), release = Completer<void>();
      final requests = <String>[];
      final server = await _serve((request) async {
        requests.add(request.uri.path);
        received.complete();
        await release.future;
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        request.response.write(_pseXml(token: 'new', standalone: true));
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(connection, detailUri: _uri(server, '/entry/one'));
      await f.service.remember(connection, entry, favorite: true);
      final refreshing = f.service.refreshAccessEntry(connection, entry.id);
      final failed = expectLater(refreshing, _cancelled);
      await received.future;
      await f.service.disconnect(connection);
      release.complete();
      await failed;
      expect(requests, ['/entry/one']);
      expect(f.vault, isEmpty);
      expect(
        f.service.store.savedEntry(connection.id, entry.id)!.favorite,
        isTrue,
      );
    },
  );

  test(
    'count change and explicit new version retain old progress and note anchors',
    () async {
      var count = 2;
      var requests = 0;
      final server = await _serve((request) async {
        requests++;
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        request.response.write(_pseXml(token: 'same', count: count));
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _pse(connection);
      final original = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final opened = await f.service.open(original.documentId, null);
      final page = opened.documentPages[1];
      await opened.close();
      f.catalog.updateProgress(
        DocumentProgress(
          documentId: original.documentId,
          pageIndex: 1,
          pageId: page.id,
          updatedAt: DateTime.utc(2026),
        ),
      );
      final notes = SqliteAnnotationStore(f.db);
      notes.save(
        Annotation(
          id: 'preserved-note',
          documentId: original.documentId,
          pageId: page.id,
          kind: AnnotationKind.pageNote,
          body: 'personal note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      count = 3;
      await expectLater(
        f.service.open(original.documentId, null),
        throwsA(isA<CatalogContentChangedException>()),
      );
      expect(f.documents.documentById(original.documentId)!.pageCount, 2);
      final fresh = _pse(connection, count: 3, token: 'same');
      final next = await f.service.prepare(
        connection,
        fresh,
        f.service.choices(fresh).single,
        newVersion: true,
      );
      final beforeOldOpen = requests;
      await expectLater(
        f.service.open(original.documentId, null),
        throwsA(isA<CatalogContentChangedException>()),
      );
      expect(requests, beforeOldOpen);
      expect(next.documentId, isNot(original.documentId));
      expect(notes.forDocument(original.documentId).single.pageId, page.id);
      expect(
        f.db.select(
          'SELECT page_index FROM reading_progress WHERE document_id=?',
          [original.documentId.value],
        ).single['page_index'],
        1,
      );
    },
  );

  test(
    'file reopen refreshes access but reuses normal Range reader and stable page map',
    () async {
      var token = 'old';
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('001.png', _png))
        ..addFile(ArchiveFile.bytes('002.png', _png));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final signatures = <String?>[];
      var catalogRequests = 0;
      final server = await _serve((request) async {
        if (request.uri.path == '/opds') {
          catalogRequests++;
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            '''<feed xmlns="$atomNamespace"><entry><id>urn:book:file</id><title>CBZ</title>
          <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip"
          href="/book.cbz?signature=$token"/></entry></feed>''',
          );
        } else {
          signatures.add(request.uri.queryParameters['signature']);
          if (request.uri.queryParameters['signature'] != token) {
            request.response.statusCode = 403;
          } else {
            final range = RegExp(
              r'^bytes=(\d+)-(\d+)$',
            ).firstMatch(request.headers.value('range') ?? '');
            if (range == null) {
              request.response.statusCode = 400;
            } else {
              final first = int.parse(range[1]!), last = int.parse(range[2]!);
              request.response.statusCode = 206;
              request.response.headers.set(
                'content-type',
                'application/vnd.comicbook+zip',
              );
              request.response.headers.set(
                'content-range',
                'bytes $first-$last/${bytes.length}',
              );
              request.response.headers.set('etag', '"revision-1"');
              request.response.contentLength = last - first + 1;
              request.response.add(bytes.sublist(first, last + 1));
            }
          }
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final first = await f.service.open(resource.documentId, null);
      final ids = first.pages.map((page) => page.id).toList();
      expect(await first.readPage(0), _png);
      await first.close();
      expect(catalogRequests, 0);
      expect(f.documents.documentById(resource.documentId)!.pageCount, 2);
      token = 'new';
      signatures.clear();
      final next = await f.service.open(resource.documentId, null);
      expect(next.pages.map((page) => page.id), ids);
      expect(await next.readPage(1), _png);
      await next.close();
      expect(catalogRequests, 1);
      expect(signatures, isNotEmpty);
      expect(signatures.every((value) => value == 'new'), isTrue);

      final local = File('${f.dir.path}/kept-copy.cbz');
      await local.writeAsBytes(bytes);
      const localReplica = DocumentReplicaId('opds-retained-copy');
      f.documents.saveReplica(
        DocumentReplica(
          id: localReplica,
          documentId: resource.documentId,
          sourceId: const SourceId('local'),
          locator: SourceLocator(local.path),
          kind: DocumentReplicaKind.local,
        ),
      );
      await f.service.disconnect(connection);
      final beforeLocalRequests = signatures.length;
      final offline = await f.service.open(resource.documentId, null);
      expect(await offline.readPage(0), _png);
      await offline.close();
      expect(signatures.length, beforeLocalRequests);
      expect(catalogRequests, 1);

      await f.service.saveConnection(connection, username: '', password: '');
      await f.service.remember(connection, _file(connection, token: 'new'));
      await local.delete();
      // The database still says "available". One open must recover through
      // the already-authorized remote source instead of requiring a restart.
      final recovered = await f.service.open(resource.documentId, null);
      expect(await recovered.readPage(1), _png);
      await recovered.close();
      expect(
        f.documents
            .replicasForDocument(resource.documentId)
            .singleWhere((replica) => replica.id == localReplica)
            .availability,
        DocumentAvailability.missing,
      );

      // A second device receives neither the local path nor the signed
      // acquisition link. Reopening via its remote replica must perform an
      // authenticated observation and keep the original page map.
      final receiver = await CatalogTestFixture.create();
      addTearDown(receiver.close);
      final payload = jsonEncode(f.service.store.syncSnapshot().toJson());
      expect(payload, isNot(contains('kept-copy')));
      expect(payload, isNot(contains('signature=')));
      receiver.service.store.mergeSyncSnapshots([
        CatalogSyncSnapshot.decode(jsonDecode(payload)),
      ]);
      expect(receiver.service.hasOfflineCopy(resource.documentId), isFalse);
      await receiver.service.saveConnection(
        connection,
        username: '',
        password: '',
      );
      token = 'other-device';
      signatures.clear();
      final imported = await receiver.service.open(resource.documentId, null);
      try {
        expect(imported.pages.map((page) => page.id), ids);
        expect(await imported.readPage(1), _png);
      } finally {
        await imported.close();
      }
      expect(signatures, isNotEmpty);
      expect(signatures, everyElement(token));
    },
  );

  test(
    'attach restores lazy sources and a recovered queue refreshes signed access only on start',
    () async {
      final bytes = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('001.png', _png)),
        ),
      );
      final requests = <String>[];
      final signatures = <String?>[];
      final authorizations = <String?>[];
      var catalogRequests = 0;
      final server = await _serve((request) async {
        requests.add('${request.method} ${request.uri.path}');
        authorizations.add(request.headers.value('authorization'));
        if (request.uri.path == '/opds') {
          catalogRequests++;
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            '''<feed xmlns="$atomNamespace"><entry><id>urn:book:file</id><title>CBZ</title>
            <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip"
            href="/book.cbz?signature=fresh"/></entry>
            <link rel="next" href="/never-scan-next"/></feed>''',
          );
        } else if (request.uri.path == '/book.cbz') {
          signatures.add(request.uri.queryParameters['signature']);
          if (request.uri.queryParameters['signature'] != 'fresh') {
            request.response.statusCode = 403;
          } else {
            request.response.headers.set(
              'content-type',
              'application/vnd.comicbook+zip',
            );
            request.response.headers.set('etag', '"unchanged-file"');
            request.response.contentLength = bytes.length;
            if (request.method == 'GET') request.response.add(bytes);
          }
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server), username: 'reader');
      await f.service.saveConnection(
        connection,
        username: 'reader',
        password: 'local-fixture-secret',
      );
      final entry = _file(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      expect(f.service.enqueue(resource), DownloadEnqueueResult.added);
      expect(requests, isEmpty);
      expect(f.queue.running, isFalse);
      f.service.dispose();
      expect(
        f.registry.contains(OnlineCatalogService.sourceId(connection.id)),
        isFalse,
      );
      // Recover actual persisted queue intent with a new service and queue.
      // The other stopped harness queue remains inert throughout the test.
      final recovered = DownloadQueue(
        store: SqliteDownloadQueueStore(f.db),
        offline: f.offline,
        readingActivity: f.activity,
        isReading: () => false,
        inspect: (_, _, _) async => throw StateError(
          'A fresh full download must use the existing preparation path',
        ),
      )..recover();
      addTearDown(recovered.dispose);
      f.service = f.newService(downloadQueue: recovered)..attach();
      expect(f.secretReads, isEmpty);
      expect(requests, isEmpty);
      expect(recovered.running, isFalse);
      expect(
        recovered.itemFor(resource.documentId)?.state,
        DownloadQueueState.waiting,
      );
      expect(
        f.registry.contains(OnlineCatalogService.sourceId(connection.id)),
        isTrue,
      );

      final completed = Completer<DownloadQueueItem>();
      void observe() {
        final item = recovered.itemFor(resource.documentId);
        if (item != null &&
            (item.state == DownloadQueueState.completed ||
                item.state == DownloadQueueState.needsAttention) &&
            !completed.isCompleted) {
          completed.complete(item);
        }
      }

      recovered.addListener(observe);
      recovered.start();
      final result = await completed.future.timeout(
        const Duration(seconds: 15),
      );
      recovered.removeListener(observe);
      expect(result.state, DownloadQueueState.completed, reason: result.reason);
      expect(catalogRequests, 1);
      expect(requests, [
        'GET /opds',
        'HEAD /book.cbz',
        'GET /book.cbz',
        'HEAD /book.cbz',
      ]);
      expect(signatures.every((value) => value == 'fresh'), isTrue);
      expect(authorizations.toSet(), {
        'Basic ${base64Encode(utf8.encode('reader:local-fixture-secret'))}',
      });
      expect(f.service.hasOfflineCopy(resource.documentId), isTrue);
      expect(f.catalog.entries, isEmpty);
      // Direct OPDS downloads start before a page map or fingerprint exists.
      // A later storage authorization must use the verified, persisted pair.
      final id = resource.documentId;
      final operation = f.offlineStore.latest(id)!;
      final prepared = f.documents.documentById(id)!;
      expect(operation.fingerprint, isNotEmpty);
      expect(operation.fingerprint, prepared.fingerprint);
      expect(operation.pageMap, pageMapSignature(prepared.pages));
      f.offlineStore.locationUnavailable(operation);
      expect(f.service.hasOfflineCopy(id), isFalse);
      await f.offline.recover();
      expect(f.offlineStore.latest(id)!.phase, OfflinePhase.completed);
      expect(f.service.hasOfflineCopy(id), isTrue);
      expect(requests, hasLength(4));
    },
  );

  test(
    'file observations merge refreshes, expire without sliding, and share access eviction',
    () async {
      var now = DateTime.utc(2026);
      f.service.dispose();
      f.service = f.newService(now: () => now);
      var token = 'first';
      var catalogRequests = 0;
      final signatures = <String?>[];
      final server = await _serve((request) async {
        if (request.uri.path == '/opds') {
          catalogRequests++;
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            '''<feed xmlns="$atomNamespace"><entry><id>urn:book:file</id><title>CBZ</title>
            <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip"
            href="/book.cbz?signature=$token"/></entry></feed>''',
          );
        } else {
          signatures.add(request.uri.queryParameters['signature']);
          request.response.headers.set(
            'content-type',
            'application/vnd.comicbook+zip',
          );
          request.response.headers.set('etag', '"same-version"');
          request.response.contentLength = 100;
        }
        await request.response.close();
      });
      final connection = _connection(uri: _uri(server));
      await f.service.saveConnection(connection, username: '', password: '');
      final entry = _file(connection);
      final resource = await f.service.prepare(
        connection,
        entry,
        f.service.choices(entry).single,
      );
      final source = f.registry.require(
        OnlineCatalogService.sourceId(connection.id),
      );
      final locator = SourceLocator(resource.documentId.value);
      now = now.add(const Duration(seconds: 31));
      await Future.wait([source.stat(locator), source.stat(locator)]);
      expect(catalogRequests, 1);
      expect(signatures, ['first', 'first']);
      now = now.add(const Duration(seconds: 29));
      await source.stat(locator);
      expect(catalogRequests, 1);
      token = 'second';
      now = now.add(const Duration(seconds: 2));
      await source.stat(locator);
      expect(catalogRequests, 2);
      expect(signatures.last, 'second');

      for (var i = 0; i < 24; i++) {
        await f.service.remember(
          connection,
          CatalogEntry(
            id: 'urn:other:$i',
            title: 'Other $i',
            sourceUri: connection.uri,
          ),
        );
      }
      // The timestamp cannot survive eviction of its protected access entry.
      // A Keychain reload alone cannot make the old observation fresh again.
      token = 'third';
      await source.stat(locator);
      expect(catalogRequests, 3);
      expect(signatures.last, 'third');
    },
  );

  test(
    'ambiguous same-format links have no URL-derived persistent identity',
    () {
      final connection = _connection();
      final first = _file(connection).links.single;
      final entry = CatalogEntry(
        id: 'ambiguous',
        title: 'Variants',
        sourceUri: connection.uri,
        links: [
          first,
          CatalogLink(
            uri: first.uri.replace(query: 'token=second'),
            rel: first.rel,
            mediaType: first.mediaType,
          ),
        ],
      );
      expect(f.service.choices(entry), isEmpty);
    },
  );
}
