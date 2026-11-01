import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:test/test.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'http_transport_test.dart' show kind;
import 'auth_lifecycle_test.dart' show FakeExchange, bundle;

BaiduHttpResponse json(Object payload) => BaiduHttpResponse(
  statusCode: 200,
  headers: {},
  body: Uint8List.fromList(utf8.encode(jsonEncode(payload))),
);
Map<String, Object> entry(int id) => {
  'fs_id': id,
  'server_filename': '$id',
  'path': '/$id',
  'isdir': 0,
  'size': 8,
};
BaiduHttpResponse metadata(String suffix) => json({
  'errno': 0,
  'list': [
    {...entry(1), 'dlink': 'https://example.test/$suffix'},
  ],
});

class JsonTransport implements BaiduHttpTransport {
  JsonTransport(this.handle);
  final Future<BaiduHttpResponse> Function(Uri, CancellationToken?) handle;
  final calls = <Uri>[];
  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) {
    calls.add(uri);
    return handle(uri, cancellation);
  }

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) => throw UnimplementedError();
}

BaiduApiClient api(JsonTransport transport, {int maxPages = 10}) =>
    BaiduApiClient(
      credentials: StaticBaiduCredentialProvider('synthetic'),
      transport: transport,
      pageSize: 2,
      maxPages: maxPages,
    );

void main() {
  for (final permanent in [false, true]) {
    test(
      'C12 API errno 111 refreshes once with bounded replay permanent=$permanent',
      () async {
        final exchange = FakeExchange(DateTime.utc(2026));
        var calls = 0;
        final transport = JsonTransport((uri, _) async {
          calls++;
          expect(
            uri.queryParameters['access_token'],
            calls == 1 ? 'access-old' : 'access-new',
          );
          return json(
            calls == 1 || permanent ? {'errno': 111} : {'errno': 0, 'list': []},
          );
        });
        final credentials = RefreshingBaiduCredentialProvider(
          initial: bundle(exchange.now),
          exchange: exchange,
          session: SourceSession(),
          save: (_) async {},
          markRepair: () async {},
          clock: () => exchange.now,
        );
        final client = BaiduApiClient(
          credentials: credentials,
          transport: transport,
        );
        if (permanent) {
          await expectLater(
            client.listDirectory('/'),
            kind(SourceErrorKind.unauthorized),
          );
        } else {
          expect(await client.listDirectory('/'), isEmpty);
        }
        expect(exchange.refreshes, 1);
        expect(calls, 2);
      },
    );
  }

  test(
    'C10 same fsid in two account providers never shares dlink cache',
    () async {
      final aTransport = JsonTransport((_, _) async => metadata('account-a'));
      final bTransport = JsonTransport((_, _) async => metadata('account-b'));
      final a = ApiBaiduDownloadLinkProvider(api(aTransport));
      final b = ApiBaiduDownloadLinkProvider(api(bTransport));
      final aLink = await a.link('1');
      final bLink = await b.link('1');
      expect(aLink.uri.path, '/account-a');
      expect(bLink.uri.path, '/account-b');
      await a.invalidate('1');
      expect(await b.link('1'), same(bLink));
      expect(bTransport.calls.length, 1);
    },
  );

  for (final ids in [
    <int>[],
    [1],
    [1, 2],
    [1, 2, 3],
    [1, 2, 2, 3],
  ]) {
    test('directory complete offset pagination $ids', () async {
      final transport = JsonTransport((uri, _) async {
        final start = int.parse(uri.queryParameters['start']!);
        expect(uri.queryParameters['limit'], '2');
        expect(uri.queryParameters['order'], 'name');
        return json({
          'errno': 0,
          'list': ids.skip(start).take(2).map(entry).toList(),
        });
      });
      final result = await api(transport).listDirectory('/');
      expect(result.map((e) => e.fsid), ids.toSet().map((id) => '$id'));
      expect(transport.calls.length, ids.length ~/ 2 + 1);
    });
  }
  test(
    'repeated full page fails rather than returning partial directory',
    () async {
      final transport = JsonTransport(
        (_, _) async => json({
          'list': [entry(1), entry(2)],
        }),
      );
      await expectLater(
        api(transport).listDirectory('/'),
        kind(SourceErrorKind.protocol),
      );
      expect(transport.calls.length, 2);
    },
  );
  test('page budget fails explicitly', () async {
    final transport = JsonTransport(
      (_, _) async => json({
        'list': [entry(1), entry(2)],
      }),
    );
    await expectLater(
      api(transport, maxPages: 1).listDirectory('/'),
      kind(SourceErrorKind.protocol),
    );
  });
  for (final payload in [
    {},
    {'list': null},
    {'list': {}},
    {
      'list': [42],
    },
  ]) {
    test('malformed list $payload is a protocol error', () async {
      final transport = JsonTransport((_, _) async => json(payload));
      await expectLater(
        api(transport).listDirectory('/'),
        kind(SourceErrorKind.protocol),
      );
    });
  }
  test('mid-pagination API error cannot return partial results', () async {
    final transport = JsonTransport(
      (uri, _) async => uri.queryParameters['start'] == '0'
          ? json({
              'list': [entry(1), entry(2)],
            })
          : json({'errno': 31066}),
    );
    await expectLater(
      api(transport).listDirectory('/'),
      kind(SourceErrorKind.notFound),
    );
  });
  test('mid-pagination cancellation cannot return partial results', () async {
    final controller = CancellationController();
    final transport = JsonTransport((uri, _) async {
      if (uri.queryParameters['start'] == '2') controller.cancel();
      return json({
        'list': [entry(1), entry(2)],
      });
    });
    await expectLater(
      api(transport).listDirectory('/', cancellation: controller.token),
      kind(SourceErrorKind.cancelled),
    );
    expect(transport.calls.length, 2);
  });
  test('directory stat requests just one entry and preserves errors', () async {
    var fail = false;
    final transport = JsonTransport((uri, _) async {
      expect(uri.queryParameters['limit'], '1');
      return json(
        fail
            ? {'errno': 31066}
            : {
                'list': [entry(1)],
              },
      );
    });
    final source = BaiduNetdiskStorageSource(
      credentials: StaticBaiduCredentialProvider('synthetic'),
      transport: transport,
      api: api(transport),
    );
    await source.stat(BaiduLocator.directory('/'));
    expect(transport.calls.length, 1);
    fail = true;
    await expectLater(
      source.stat(BaiduLocator.directory('/')),
      kind(SourceErrorKind.notFound),
    );
  });

  for (final cancelledIndex in [0, 1]) {
    test('shared link waiter $cancelledIndex cancels independently', () async {
      final pending = Completer<BaiduHttpResponse>();
      final started = Completer<void>();
      final transport = JsonTransport((_, token) {
        expect(token, isNull);
        started.complete();
        return pending.future;
      });
      final provider = ApiBaiduDownloadLinkProvider(api(transport));
      final controllers = [CancellationController(), CancellationController()];
      final futures = [
        for (final controller in controllers)
          provider.link('1', cancellation: controller.token),
      ];
      final assertion = expectLater(
        futures[cancelledIndex],
        kind(SourceErrorKind.cancelled),
      );
      await started.future;
      controllers[cancelledIndex].cancel();
      await assertion;
      pending.complete(metadata('shared'));
      expect((await futures[1 - cancelledIndex]).uri.path, '/shared');
      expect(transport.calls.length, 1);
      await expectLater(
        provider.link('1', cancellation: controllers[cancelledIndex].token),
        kind(SourceErrorKind.cancelled),
      );
    });
  }
  for (final oldFirst in [false, true]) {
    test('invalidation generation race oldFirst=$oldFirst', () async {
      final pending = [
        Completer<BaiduHttpResponse>(),
        Completer<BaiduHttpResponse>(),
      ];
      var calls = 0;
      final transport = JsonTransport((_, _) => pending[calls++].future);
      final provider = ApiBaiduDownloadLinkProvider(api(transport));
      final old = provider.link('1');
      await Future<void>.delayed(Duration.zero);
      await provider.invalidate('1');
      final fresh = provider.link('1');
      await Future<void>.delayed(Duration.zero);
      if (oldFirst) {
        pending[0].complete(metadata('old'));
        await old;
        final joined = provider.link('1');
        pending[1].complete(metadata('new'));
        expect((await joined).uri.path, '/new');
      } else {
        pending[1].complete(metadata('new'));
        await fresh;
        pending[0].complete(metadata('old'));
        await old;
      }
      expect((await fresh).uri.path, '/new');
      expect((await provider.link('1')).uri.path, '/new');
      expect(calls, 2);
    });
  }
  test('shared failure is not cached and can retry', () async {
    var calls = 0;
    final transport = JsonTransport(
      (_, _) async => ++calls == 1 ? json({'errno': 31066}) : metadata('retry'),
    );
    final provider = ApiBaiduDownloadLinkProvider(api(transport));
    await expectLater(provider.link('1'), kind(SourceErrorKind.notFound));
    expect((await provider.link('1')).uri.path, '/retry');
    expect(calls, 2);
  });
  test(
    'concurrent rejected old links do not invalidate a fresh generation',
    () async {
      var calls = 0;
      final transport = JsonTransport((_, _) async => metadata('${++calls}'));
      final provider = ApiBaiduDownloadLinkProvider(api(transport));
      final old = await provider.link('1');
      await provider.invalidateRejected('1', old);
      final fresh = await provider.link('1');
      await provider.invalidateRejected('1', old);
      expect(await provider.link('1'), same(fresh));
      expect(calls, 2);
    },
  );
}
