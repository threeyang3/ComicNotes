import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/catalogs/online_catalog_controller.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'online_catalog_test_fixture.dart';

class _RealHttp extends HttpOverrides {}

class _CatalogServer {
  _CatalogServer(this.server);
  final HttpServer server;
  final requests = <Uri>[];
  late FutureOr<Object> Function(HttpRequest) respond;
  Uri get root => Uri.parse('http://127.0.0.1:${server.port}/root');

  static Future<_CatalogServer> create() async {
    final server = _CatalogServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    server.respond = (_) => _feed();
    server.server.listen((request) async {
      server.requests.add(request.uri);
      try {
        final body = await server.respond(request);
        if (body is List<int>) {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(body);
        } else {
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(body);
        }
        await request.response.close();
      } on HttpException {
        // A source switch is allowed to close the original HTTP request.
      } on SocketException {
        // A source switch is allowed to close the original HTTP request.
      }
    });
    return server;
  }

  CatalogConnection connection(String id, {String path = '/root'}) =>
      CatalogConnection(
        id: id,
        name: 'Fixture $id',
        uri: root.replace(path: path),
        accountScope: 'anonymous',
        allowInsecureHttp: true,
      );
}

String _entry(
  String id,
  String title, {
  String links = '',
  String author = '',
}) =>
    '<entry><id>$id</id><title>$title</title>'
    '${author.isEmpty ? '' : '<author><name>$author</name></author>'}'
    '$links</entry>';

String _feed({String entries = '', String links = '', String title = '目录'}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<feed xmlns="http://www.w3.org/2005/Atom">'
    '<id>urn:fixture:feed</id><title>$title</title>$links$entries</feed>';

void _catalogTest(
  String name,
  Future<void> Function(
    CatalogTestFixture fixture,
    _CatalogServer server,
    OnlineCatalogController model,
  )
  body,
) {
  test(name, () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final fixture = await CatalogTestFixture.create();
      final server = await _CatalogServer.create();
      final model = OnlineCatalogController(fixture.service);
      try {
        await body(fixture, server, model);
      } finally {
        model.dispose();
        await server.server.close(force: true);
        await fixture.close();
      }
    }, _RealHttp());
  });
}

void _expectNoLibraryWrites(CatalogTestFixture fixture) {
  for (final table in [
    'catalog_entries',
    'catalog_resources',
    'documents',
    'series',
    'publications',
  ]) {
    expect(
      fixture.db.select('SELECT COUNT(*) AS n FROM $table').single['n'],
      0,
      reason: 'Ordinary catalog browsing must leave $table unchanged',
    );
  }
  expect(fixture.secretWrites, isEmpty);
}

void main() {
  _catalogTest(
    'a sync refreshes the loaded favorites pages without network access',
    (fixture, server, model) async {
      final store = fixture.service.store;
      final connection = server.connection('one');
      store.saveConnection(connection);
      for (var index = 0; index < 81; index++) {
        store.remember(
          connection,
          CatalogEntry(
            id: 'urn:book:$index',
            title: 'Title $index',
            sourceUri: connection.uri,
          ),
          favorite: true,
        );
      }
      model.showSaved(OnlineCatalogView.favorites);
      expect(model.saved, hasLength(80));
      await model.loadMore();
      expect(model.saved, hasLength(81));
      store.setFavorite(connection.id, 'urn:book:1', false);
      fixture.catalog.organizationDidMerge();
      expect(model.saved, hasLength(80));
      expect(
        model.saved.any((entry) => entry.entryId == 'urn:book:1'),
        isFalse,
      );
      expect(model.moreSaved, isFalse);
      expect(server.requests, isEmpty);
    },
  );

  _catalogTest(
    'construction and saved views stay local; browse and details create no library rows',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      server.respond = (request) => request.uri.path == '/detail'
          ? '<entry xmlns="http://www.w3.org/2005/Atom">'
                '<id>urn:book:one</id><title>完整条目</title>'
                '<summary>来源提供的简介</summary></entry>'
          : _feed(
              entries: _entry(
                'urn:book:one',
                '少量资料',
                links:
                    '<link rel="alternate" href="/detail" '
                    'type="application/atom+xml;type=entry"/>',
              ),
            );
      expect(server.requests, isEmpty);
      model.showSaved(OnlineCatalogView.favorites);
      model.showSaved(OnlineCatalogView.recent);
      await model.refresh();
      expect(server.requests, isEmpty);
      await model.select(connection);
      expect(model.error, isNull);
      expect(server.requests.map((uri) => uri.path), ['/root']);
      expect(model.entries.single.title, '少量资料');
      final details = await model.details(model.entries.single);
      expect(details.summary, '来源提供的简介');
      expect(server.requests.map((uri) => uri.path), ['/root', '/detail']);
      _expectNoLibraryWrites(fixture);
      model.showSaved(OnlineCatalogView.favorites);
      await model.refresh();
      expect(server.requests, hasLength(2));
    },
  );

  _catalogTest('switching accounts rejects a late directory response', (
    fixture,
    server,
    model,
  ) async {
    final first = server.connection('first', path: '/slow');
    final second = server.connection('second', path: '/other');
    fixture.service.store.saveConnection(first);
    fixture.service.store.saveConnection(second);
    final started = Completer<void>();
    final release = Completer<void>();
    server.respond = (request) async {
      if (request.uri.path == '/slow') {
        started.complete();
        await release.future;
        return _feed(entries: _entry('first-only', '旧账号的私有目录'));
      }
      return _feed(entries: _entry('second-only', '新账号的目录'));
    };
    final oldRequest = model.select(first);
    await started.future;
    await model.select(second);
    release.complete();
    await oldRequest;
    expect(model.connection?.id, 'second');
    expect(model.entries.map((entry) => entry.id), ['second-only']);
    expect(model.error, isNull);
    expect(model.loading, isFalse);
    _expectNoLibraryWrites(fixture);
  });

  _catalogTest(
    'leaving browsing cancels a pending page without replacing saved rows',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      fixture.service.store.remember(
        connection,
        CatalogEntry(id: 'favorite', title: '保留的收藏', sourceUri: connection.uri),
        favorite: true,
      );
      final started = Completer<void>();
      final release = Completer<void>();
      server.respond = (_) async {
        started.complete();
        await release.future;
        return _feed(entries: _entry('late', '迟到的结果'));
      };
      final pending = model.select(connection);
      await started.future;
      model.showSaved(OnlineCatalogView.favorites);
      release.complete();
      await pending;
      expect(model.view, OnlineCatalogView.favorites);
      expect(model.saved.single.entryId, 'favorite');
      expect(model.loading, isFalse);
      expect(model.error, isNull);
      expect(fixture.catalog.entries, isEmpty);
    },
  );

  _catalogTest(
    'pagination deduplicates stable entries and stops a cyclic next link',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      server.respond = (request) => request.uri.path == '/root'
          ? _feed(
              entries: _entry('one', '第一本'),
              links: '<link rel="next" href="/page2"/>',
            )
          : _feed(
              entries: _entry('one', '第一本') + _entry('two', '第二本'),
              links: '<link rel="next" href="/root"/>',
            );
      await model.select(connection);
      expect(server.requests, hasLength(1));
      expect(model.nextUri?.path, '/page2');
      await model.loadMore();
      expect(model.entries.map((entry) => entry.id), ['one', 'two']);
      expect(model.nextUri, isNull);
      await model.loadMore();
      expect(server.requests, hasLength(2));
      _expectNoLibraryWrites(fixture);
    },
  );

  _catalogTest('duplicate-only pages stop without traversing a third directory', (
    fixture,
    server,
    model,
  ) async {
    final connection = server.connection('one');
    fixture.service.store.saveConnection(connection);
    server.respond = (request) => _feed(
      entries: _entry('one', '第一本'),
      links:
          '<link rel="next" href="${request.uri.path == '/root' ? '/page2' : '/page3'}"/>',
    );
    await model.select(connection);
    await model.loadMore();
    expect(model.entries, hasLength(1));
    expect(model.nextUri, isNull);
    await model.loadMore();
    expect(server.requests, hasLength(2));
  });

  _catalogTest(
    'a catalog without OpenSearch filters the current page without HTTP',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      server.respond = (_) => _feed(
        entries:
            _entry('one', '无封面条目', author: 'Aki') +
            _entry('two', '另一条目', author: 'Beni'),
      );
      await model.select(connection);
      expect(model.serverSearchAvailable, isFalse);
      await model.search(' AKI ');
      expect(model.entries.map((entry) => entry.id), ['one']);
      await model.search('不存在');
      expect(model.entries, isEmpty);
      await model.search('');
      expect(model.entries, hasLength(2));
      expect(server.requests, hasLength(1));
      _expectNoLibraryWrites(fixture);
    },
  );

  _catalogTest(
    'declared OpenSearch uses the server template and keeps a bounded session cache',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      const search =
          '<link rel="search" href="/search-description" '
          'type="application/opensearchdescription+xml"/>';
      server.respond = (request) {
        if (request.uri.path == '/search-description') {
          return '<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">'
              '<ShortName>测试</ShortName><Url type="application/atom+xml" '
              'template="${server.root.origin}/chosen-results?phrase={searchTerms}"/>'
              '</OpenSearchDescription>';
        }
        if (request.uri.path == '/chosen-results') {
          return _feed(entries: _entry('result', '搜索结果'), links: search);
        }
        return _feed(entries: _entry('initial', '原目录'), links: search);
      };
      await model.select(connection);
      expect(model.serverSearchAvailable, isTrue);
      expect(server.requests, hasLength(1));
      await model.search('漫画 & 空格');
      expect(model.error, isNull);
      expect(server.requests.last.queryParameters, {'phrase': '漫画 & 空格'});
      expect(model.entries.single.id, 'result');
      await model.search('next');
      expect(
        server.requests.where((uri) => uri.path == '/search-description'),
        hasLength(1),
      );
      expect(server.requests.last.queryParameters, {'phrase': 'next'});
      expect(model.canGoBack, isTrue);
      _expectNoLibraryWrites(fixture);
    },
  );

  _catalogTest(
    'visible cover waiters share one bounded request and survive one release',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      final started = Completer<void>();
      final release = Completer<void>();
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6XkAAAAASUVORK5CYII=',
      );
      server.respond = (request) async {
        if (request.uri.path == '/cover.png') {
          started.complete();
          await release.future;
          return png;
        }
        return _feed(
          entries: _entry(
            'one',
            '有封面的条目',
            links:
                '<link rel="http://opds-spec.org/image/thumbnail" '
                'href="/cover.png" type="image/png"/>',
          ),
        );
      };
      await model.select(connection);
      expect(server.requests, hasLength(1));
      final one = model.requestCover(model.entries.single);
      final two = model.requestCover(model.entries.single);
      await started.future;
      one.dispose();
      release.complete();
      expect(await two.future, orderedEquals(png));
      two.dispose();
      final cached = model.requestCover(model.entries.single);
      expect(await cached.future, orderedEquals(png));
      cached.dispose();
      expect(server.requests, hasLength(2));
      _expectNoLibraryWrites(fixture);
    },
  );

  _catalogTest('failed back navigation can retry the same parent directory', (
    fixture,
    server,
    model,
  ) async {
    final connection = server.connection('back');
    fixture.service.store.saveConnection(connection);
    var failRoot = false;
    server.respond = (request) {
      if (failRoot && request.uri.path == '/root') {
        request.response.statusCode = HttpStatus.serviceUnavailable;
      }
      return _feed(title: request.uri.path);
    };
    await model.select(connection);
    await model.navigate(server.root.replace(path: '/section'));
    expect(model.canGoBack, isTrue);
    failRoot = true;
    await model.back();
    expect(model.error, isNotNull);
    expect(model.feed?.uri.path, '/section');
    expect(model.canGoBack, isTrue);
    failRoot = false;
    await model.back();
    expect(model.error, isNull);
    expect(model.feed?.uri.path, '/root');
    expect(model.canGoBack, isFalse);
    expect(server.requests.map((uri) => uri.path), [
      '/root',
      '/section',
      '/root',
      '/root',
    ]);
  });

  _catalogTest('returning a visible cover does not reuse its cancelled task', (
    fixture,
    server,
    model,
  ) async {
    final connection = server.connection('returning-cover');
    fixture.service.store.saveConnection(connection);
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    var covers = 0;
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6XkAAAAASUVORK5CYII=',
    );
    server.respond = (request) async {
      if (request.uri.path == '/cover.png') {
        if (++covers == 1) {
          firstStarted.complete();
          await releaseFirst.future;
        }
        return png;
      }
      return _feed(
        entries: _entry(
          'one',
          '再次可见',
          links:
              '<link rel="http://opds-spec.org/image/thumbnail" '
              'href="/cover.png" type="image/png"/>',
        ),
      );
    };
    await model.select(connection);
    final first = model.requestCover(model.entries.single);
    await firstStarted.future;
    first.dispose();
    final returned = model.requestCover(model.entries.single);
    try {
      expect(await returned.future.timeout(const Duration(seconds: 3)), png);
      expect(await first.future, isNull);
      expect(covers, 2);
    } finally {
      returned.dispose();
      releaseFirst.complete();
    }
    _expectNoLibraryWrites(fixture);
  });

  _catalogTest(
    'cover fan-out is capped at two and discarded rows cancel queued work',
    (fixture, server, model) async {
      final connection = server.connection('one');
      fixture.service.store.saveConnection(connection);
      final twoStarted = Completer<void>();
      final release = Completer<void>();
      var coverStarts = 0;
      server.respond = (request) async {
        if (request.uri.path.startsWith('/cover/')) {
          if (++coverStarts == 2) twoStarted.complete();
          await release.future;
          return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6XkAAAAASUVORK5CYII=',
          );
        }
        return _feed();
      };
      await model.select(connection);
      final covers = [
        for (var index = 0; index < 40; index++)
          model.requestCover(
            CatalogEntry(
              id: 'cover-$index',
              title: 'Visible row $index',
              sourceUri: connection.uri,
              thumbnailUri: server.root.replace(path: '/cover/$index.png'),
            ),
          ),
      ];
      await twoStarted.future;
      expect(coverStarts, 2);
      for (final cover in covers) {
        cover.dispose();
      }
      release.complete();
      expect(
        await Future.wait(covers.map((cover) => cover.future)),
        everyElement(isNull),
      );
      expect(coverStarts, 2);
      _expectNoLibraryWrites(fixture);
    },
  );
}
