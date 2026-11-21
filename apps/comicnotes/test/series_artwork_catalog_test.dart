import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/library/series_artwork_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late _FakeTransport transport;
  late SeriesArtworkCatalog catalog;

  setUp(() {
    transport = _FakeTransport();
    catalog = SeriesArtworkCatalog(transport: transport);
    addTearDown(catalog.dispose);
  });

  test('construction and an empty query do not access the network', () async {
    expect(transport.requests, isEmpty);
    expect(await catalog.search(' \n '), isEmpty);
    expect(transport.requests, isEmpty);
    await expectLater(
      catalog.search('a' * (SeriesArtworkCatalog.maxQueryLength + 1)),
      _throwsKind(SeriesArtworkErrorKind.invalidQuery),
    );
    expect(transport.requests, isEmpty);
  });

  test(
    'explicit search requests bounded manga fields and retains provenance',
    () async {
      transport.reply = (_, _) => _json([_manga('38')]);
      final results = await catalog.search('  ONE   PIECE & 海贼王 ');
      expect(transport.requests, hasLength(1));
      final request = transport.requests.single;
      expect(request.body, isNull);
      expect(request.uri.scheme, 'https');
      expect(request.uri.host, 'kitsu.app');
      expect(request.uri.path, '/api/edge/manga');
      expect(request.uri.queryParameters['filter[text]'], 'ONE PIECE & 海贼王');
      expect(request.uri.queryParameters['page[limit]'], '12');
      expect(
        request.uri.queryParameters['fields[manga]'],
        'slug,canonicalTitle,titles,subtype,coverImage',
      );
      expect(request.headers['accept'], 'application/vnd.api+json');
      expect(request.headers.keys, isNot(contains('authorization')));
      final candidate = results.single;
      expect(candidate.source, SeriesArtworkProvider.kitsu);
      expect(candidate.provider, 'Kitsu');
      expect(candidate.id, '38');
      expect(candidate.title, 'One Piece');
      expect(candidate.secondaryTitle, 'ONE PIECE');
      expect(candidate.pageUri.toString(), 'https://kitsu.app/manga/one-piece');
      expect(
        candidate.imageUri.path,
        '/manga/38/cover_image/small-example.jpeg',
      );
      expect(
        candidate.thumbnailUri.path,
        '/manga/38/cover_image/tiny-example.jpeg',
      );
      expect([candidate.width, candidate.height], [1680, 400]);
      expect(() => results.clear(), throwsUnsupportedError);
    },
  );

  test(
    'AniList searches manga with GraphQL variables and credits the source',
    () async {
      transport.reply = (_, _) => _aniListJson([_aniListManga(30013)]);
      final results = await catalog.search(
        '  航海王   "ONE PIECE"  ',
        provider: SeriesArtworkProvider.anilist,
      );

      final request = transport.requests.single;
      expect(request.uri.toString(), 'https://graphql.anilist.co/');
      expect(
        request.headers[HttpHeaders.contentTypeHeader],
        'application/json',
      );
      expect(
        request.headers.keys,
        isNot(contains(HttpHeaders.authorizationHeader)),
      );
      final payload =
          jsonDecode(utf8.decode(request.body!)) as Map<String, dynamic>;
      final query = payload['query'] as String;
      expect(query, contains(r'Page(page: 1, perPage: $limit)'));
      expect(query, contains(r'media(search: $search, type: MANGA)'));
      expect(query, contains('title { romaji english native }'));
      expect(query, contains('bannerImage'));
      expect(query, isNot(contains('ONE PIECE')));
      expect(payload['variables'], {
        'search': '航海王 "ONE PIECE"',
        'limit': SeriesArtworkCatalog.maxCandidates,
      });

      final candidate = results.single;
      expect(candidate.source, SeriesArtworkProvider.anilist);
      expect(candidate.provider, 'AniList');
      expect(candidate.id, '30013');
      expect(candidate.title, 'ONE PIECE');
      expect(candidate.secondaryTitle, 'ワンピース');
      expect(candidate.pageUri.toString(), 'https://anilist.co/manga/30013');
      expect(
        candidate.imageUri.toString(),
        '$_aniListBannerBase/30013-hbbRZqC5MjYh.jpg',
      );
      expect(candidate.thumbnailUri, candidate.imageUri);
      expect([candidate.width, candidate.height], [null, null]);
    },
  );

  test('AniList skips unusable banners and bounds the returned page', () async {
    final records = [
      _aniListManga(1)..['bannerImage'] = null,
      _aniListManga(2)..['bannerImage'] = '$_aniListBannerBase/22-wrong.jpg',
      _aniListManga(3)
        ..['bannerImage'] = '$_aniListBannerBase/3-signed.jpg?token=1',
      _aniListManga(4)
        ..['bannerImage'] =
            'https://s4.anilist.co.evil.example/file/anilistcdn/media/manga/banner/4.jpg',
      _aniListManga(5)
        ..['bannerImage'] =
            'https://s4.anilist.co/file/anilistcdn/media/anime/banner/5.jpg',
      _aniListManga(6)..['id'] = '6',
      _aniListManga(7)..['title'] = {'native': 'ワンピース'},
      _aniListManga(7),
      for (var id = 8; id <= 30; id++) _aniListManga(id),
    ];
    transport.reply = (_, _) => _aniListJson(records);
    final results = await catalog.search(
      'manga',
      provider: SeriesArtworkProvider.anilist,
    );

    expect(results.map((candidate) => candidate.id), [
      '7',
      '8',
      '9',
      '10',
      '11',
    ]);
    expect(results.first.title, 'ワンピース');
    expect(transport.requests, hasLength(1));
  });

  test('AniList GraphQL failure produces a source-specific error', () async {
    transport.reply = (_, _) => _response(
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
      bytes: utf8.encode('{"data":null,"errors":[{"message":"remote error"}]}'),
    );
    await expectLater(
      catalog.search('manga', provider: SeriesArtworkProvider.anilist),
      throwsA(
        isA<SeriesArtworkException>()
            .having(
              (error) => error.kind,
              'kind',
              SeriesArtworkErrorKind.invalidResponse,
            )
            .having((error) => error.message, 'message', 'AniList 返回的作品资料无法读取'),
      ),
    );
    expect(transport.requests, hasLength(1));
  });

  test('AniList GraphQL never resends the POST to a redirect', () async {
    transport.reply = (_, _) =>
        _response(status: 307, headers: {'location': 'https://s4.anilist.co/'});
    await expectLater(
      catalog.search('manga', provider: SeriesArtworkProvider.anilist),
      _throwsKind(SeriesArtworkErrorKind.unsafeUrl),
    );
    expect(transport.requests.single.aborted, isTrue);
  });

  test(
    'AniList downloads only bounded artwork for the returned manga',
    () async {
      transport.reply = (_, _) => _aniListJson([_aniListManga(30013)]);
      final candidate = (await catalog.search(
        'ONE PIECE',
        provider: SeriesArtworkProvider.anilist,
      )).single;
      final image = Uint8List.fromList([1, 2, 3]);
      transport.reply = (_, _) => _response(
        bytes: image,
        headers: {HttpHeaders.contentTypeHeader: 'image/jpeg'},
      );
      expect(await catalog.download(candidate, thumbnail: true), image);
      expect(await catalog.download(candidate), image);
      expect(transport.requests.skip(1).map((request) => request.uri), [
        candidate.imageUri,
        candidate.imageUri,
      ]);
      expect(
        transport.requests.skip(1).every((request) => request.body == null),
        isTrue,
      );

      transport.reply = (_, _) => _response(
        headers: {HttpHeaders.contentTypeHeader: 'image/jpeg'},
        body: Stream.fromIterable([
          Uint8List(SeriesArtworkCatalog.maxThumbnailBytes),
          [0],
        ]),
      );
      await expectLater(
        catalog.download(candidate, thumbnail: true),
        _throwsKind(SeriesArtworkErrorKind.tooLarge),
      );
      expect(transport.requests.last.aborted, isTrue);

      transport.requests.clear();
      for (final location in [
        '$_aniListBannerBase/300130-different.jpg',
        'http://s4.anilist.co/file/anilistcdn/media/manga/banner/30013.jpg',
      ]) {
        transport.reply = (_, _) =>
            _response(status: 302, headers: {'location': location});
        await expectLater(
          catalog.download(candidate),
          _throwsKind(SeriesArtworkErrorKind.unsafeUrl),
        );
      }
      expect(transport.requests.map((request) => request.uri), [
        candidate.imageUri,
        candidate.imageUri,
      ]);
    },
  );

  test('AniList throttling does not block Kitsu searches', () async {
    transport.reply = (uri, _) => uri.host == 'graphql.anilist.co'
        ? _response(status: 429, headers: {HttpHeaders.retryAfterHeader: '12'})
        : _json([_manga('38')]);
    final limited = throwsA(
      isA<SeriesArtworkException>()
          .having(
            (error) => error.kind,
            'kind',
            SeriesArtworkErrorKind.rateLimited,
          )
          .having((error) => error.message, 'message', 'AniList 暂时限制请求，请稍后重试'),
    );
    await expectLater(
      catalog.search('first', provider: SeriesArtworkProvider.anilist),
      limited,
    );
    await expectLater(
      catalog.search('second', provider: SeriesArtworkProvider.anilist),
      limited,
    );
    final kitsu = await catalog.search('third');
    expect(kitsu.single.source, SeriesArtworkProvider.kitsu);
    expect(transport.requests.map((request) => request.uri.host), [
      'graphql.anilist.co',
      'kitsu.app',
    ]);
  });

  test(
    'search never requests another page or more than twelve candidates',
    () async {
      transport.reply = (_, _) => _json([
        for (var id = 1; id <= 30; id++) _manga('$id'),
      ], next: 'https://kitsu.app/api/edge/manga?page%5Boffset%5D=12');
      expect(await catalog.search('manga'), hasLength(12));
      expect(transport.requests, hasLength(1));
    },
  );

  test(
    'invalid records, portrait posters and unsafe image sources are skipped',
    () async {
      final wrongType = _manga('2')..['type'] = 'anime';
      final noCover = _manga('3');
      _attributes(noCover)['coverImage'] = null;
      _attributes(noCover)['posterImage'] = _cover('3');
      final foreign = _manga('4');
      _attributes(foreign)['coverImage'] = {
        ..._cover('4'),
        'small': 'https://other.example/manga/4/cover_image/small.jpg',
      };
      final original = _manga('5');
      _attributes(original)['coverImage'] = {
        ..._cover('5'),
        'small': 'https://media.kitsu.app/manga/5/cover_image/original.jpg',
      };
      final portrait = _manga('6');
      _attributes(portrait)['coverImage'] = _cover(
        '6',
        width: 400,
        height: 1680,
      );
      final wrongId = _manga('7');
      _attributes(wrongId)['coverImage'] = _cover('999');
      final noTiny = _manga('8');
      _attributes(noTiny)['coverImage'] = {..._cover('8'), 'tiny': null};
      final malformed = _manga('9')..['attributes'] = [];
      transport.reply = (_, _) => _json([
        null,
        wrongType,
        noCover,
        foreign,
        original,
        portrait,
        wrongId,
        noTiny,
        malformed,
        _manga('38'),
        _manga('38'),
      ]);
      expect((await catalog.search('manga')).map((item) => item.id), ['38']);
    },
  );

  test(
    'missing dimensions remain unknown and unsafe slugs use the source id',
    () async {
      final value = _manga('38');
      _attributes(value)['slug'] = '../external';
      _attributes(value)['coverImage'] = {..._cover('38'), 'meta': null};
      transport.reply = (_, _) => _json([value]);
      final candidate = (await catalog.search('manga')).single;
      expect(candidate.width, isNull);
      expect(candidate.height, isNull);
      expect(candidate.pageUri.toString(), 'https://kitsu.app/manga/38');
    },
  );

  test(
    'candidate titles and image URLs fit the persisted source constraints',
    () async {
      final longTitle = _manga('1');
      _attributes(longTitle)['canonicalTitle'] = 'a' * 257;
      _attributes(longTitle)['titles'] = <String, String>{};
      final queried = _manga('2');
      _attributes(queried)['coverImage'] = {
        ..._cover('2'),
        'small':
            'https://media.kitsu.app/manga/2/cover_image/small.jpeg?token=1',
      };
      final fragmented = _manga('3');
      _attributes(fragmented)['coverImage'] = {
        ..._cover('3'),
        'tiny': 'https://media.kitsu.app/manga/3/cover_image/tiny.jpeg#',
      };
      final longUrl = _manga('4');
      _attributes(longUrl)['coverImage'] = {
        ..._cover('4'),
        'small':
            'https://media.kitsu.app/manga/4/cover_image/small-${'a' * 1024}.jpeg',
      };
      transport.reply = (_, _) =>
          _json([longTitle, queried, fragmented, longUrl, _manga('38')]);
      expect((await catalog.search('manga')).map((item) => item.id), ['38']);
    },
  );

  for (final bytes in [
    utf8.encode('{not JSON'),
    utf8.encode('{"data":{}}'),
    <int>[0xff, 0xfe],
  ]) {
    test(
      'malformed JSON or UTF-8 produces a bounded source error: $bytes',
      () async {
        transport.reply = (_, _) => _response(bytes: bytes);
        await expectLater(
          catalog.search('manga'),
          _throwsKind(SeriesArtworkErrorKind.invalidResponse),
        );
        expect(transport.requests, hasLength(1));
      },
    );
  }

  test(
    'a declared oversized search response is cancelled before buffering',
    () async {
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      addTearDown(body.close);
      transport.reply = (_, _) => _response(
        body: body.stream,
        contentLength: SeriesArtworkCatalog.maxSearchBytes + 1,
      );
      await expectLater(
        catalog.search('manga'),
        _throwsKind(SeriesArtworkErrorKind.tooLarge),
      );
      expect(cancelled, isTrue);
      expect(transport.requests.single.aborted, isTrue);
    },
  );

  test(
    'chunked search response cannot exceed the decoded byte budget',
    () async {
      transport.reply = (_, _) => _response(
        body: Stream.fromIterable([
          Uint8List(SeriesArtworkCatalog.maxSearchBytes),
          Uint8List(1),
        ]),
      );
      await expectLater(
        catalog.search('manga'),
        _throwsKind(SeriesArtworkErrorKind.tooLarge),
      );
    },
  );

  test('thumbnail and selection use only tiny and small derivatives', () async {
    final image = Uint8List.fromList([1, 2, 3]);
    transport.reply = (_, _) =>
        _response(bytes: image, headers: {'Content-Type': 'image/jpeg'});
    expect(await catalog.download(_candidate, thumbnail: true), image);
    expect(await catalog.download(_candidate), image);
    expect(transport.requests.map((item) => item.uri), [
      _candidate.thumbnailUri,
      _candidate.imageUri,
    ]);
  });

  for (final thumbnail in [true, false]) {
    test(
      '${thumbnail ? 'thumbnail' : 'selected image'} has its own streamed byte limit',
      () async {
        final limit = thumbnail
            ? SeriesArtworkCatalog.maxThumbnailBytes
            : SeriesArtworkCatalog.maxImageBytes;
        transport.reply = (_, _) => _response(
          headers: {'content-type': 'image/png'},
          body: Stream.fromIterable([Uint8List(limit), Uint8List(1)]),
        );
        await expectLater(
          catalog.download(_candidate, thumbnail: thumbnail),
          _throwsKind(SeriesArtworkErrorKind.tooLarge),
        );
        expect(transport.requests.single.aborted, isTrue);
      },
    );
  }

  test(
    'an HTML or SVG response is never passed to the image decoder',
    () async {
      for (final type in ['text/html', 'image/svg+xml']) {
        transport.reply = (_, _) => _response(
          headers: {'content-type': type},
          bytes: utf8.encode('<svg/>'),
        );
        await expectLater(
          catalog.download(_candidate),
          _throwsKind(SeriesArtworkErrorKind.invalidResponse),
        );
      }
    },
  );

  test(
    'manually constructed off-domain candidates cannot trigger requests',
    () async {
      final candidate = SeriesArtworkCandidate(
        id: '38',
        title: 'External',
        pageUri: _candidate.pageUri,
        thumbnailUri: _candidate.thumbnailUri,
        imageUri: Uri.parse('http://127.0.0.1/private'),
      );
      await expectLater(
        catalog.download(candidate),
        _throwsKind(SeriesArtworkErrorKind.unsafeUrl),
      );
      expect(transport.requests, isEmpty);
    },
  );

  for (final location in [
    'https://other.example/api/edge/manga',
    'http://kitsu.app/api/edge/manga',
    'https://media.kitsu.app/api/edge/manga',
    'https://kitsu.app:8443/api/edge/manga',
    'https://user:password@kitsu.app/api/edge/manga',
    'https://kitsu.app/api/edge/users',
  ]) {
    test(
      'rejects an unapproved redirect before another request: $location',
      () async {
        transport.reply = (_, _) =>
            _response(status: 302, headers: {'location': location});
        await expectLater(
          catalog.search('manga'),
          _throwsKind(SeriesArtworkErrorKind.unsafeUrl),
        );
        expect(transport.requests, hasLength(1));
        expect(transport.requests.single.aborted, isTrue);
      },
    );
  }

  test(
    'same-source redirect is accepted, but an endless chain is bounded',
    () async {
      transport.reply = (_, _) => transport.requests.length == 1
          ? _response(
              status: 302,
              headers: {'location': '?filter%5Btext%5D=one'},
            )
          : _json([_manga('38')]);
      expect(await catalog.search('manga'), hasLength(1));
      expect(transport.requests, hasLength(2));
      transport.requests.clear();
      transport.reply = (_, _) =>
          _response(status: 307, headers: {'location': '?again=1'});
      await expectLater(
        catalog.search('manga'),
        _throwsKind(SeriesArtworkErrorKind.invalidResponse),
      );
      expect(transport.requests, hasLength(4));
    },
  );

  test(
    'image redirects cannot switch to another manga or to the original',
    () async {
      for (final path in [
        '/manga/39/cover_image/small.jpeg',
        '/manga/38/cover_image/original.jpeg',
      ]) {
        transport.reply = (_, _) =>
            _response(status: 302, headers: {'location': path});
        await expectLater(
          catalog.download(_candidate),
          _throwsKind(SeriesArtworkErrorKind.unsafeUrl),
        );
      }
      expect(transport.requests, hasLength(2));
    },
  );

  test(
    'cancel aborts a request waiting for headers and allows a new search',
    () async {
      final pending = Completer<SeriesArtworkResponse>();
      transport.reply = (_, _) => pending.future;
      final cancelled = expectLater(
        catalog.search('first'),
        _throwsKind(SeriesArtworkErrorKind.cancelled),
      );
      catalog.cancel();
      await cancelled;
      expect(transport.requests.single.aborted, isTrue);
      transport.reply = (_, _) => _json([_manga('38')]);
      expect(await catalog.search('second'), hasLength(1));
      pending.complete(_json([]));
    },
  );

  test(
    'a newer search cancels old work without publishing stale results',
    () async {
      final pending = Completer<SeriesArtworkResponse>();
      transport.reply = (_, _) => pending.future;
      final cancelled = expectLater(
        catalog.search('first'),
        _throwsKind(SeriesArtworkErrorKind.cancelled),
      );
      transport.reply = (_, _) => _json([_manga('38')]);
      expect(await catalog.search('second'), hasLength(1));
      await cancelled;
      pending.complete(_json([_manga('99')]));
      expect(transport.requests.first.aborted, isTrue);
    },
  );

  test(
    'cancel stops reading a body and dispose prevents any further work',
    () async {
      final listening = Completer<void>();
      var stopped = false;
      final body = StreamController<List<int>>(
        onListen: listening.complete,
        onCancel: () => stopped = true,
      );
      addTearDown(body.close);
      transport.reply = (_, _) =>
          _response(headers: {'content-type': 'image/jpeg'}, body: body.stream);
      final cancelled = expectLater(
        catalog.download(_candidate),
        _throwsKind(SeriesArtworkErrorKind.cancelled),
      );
      await listening.future;
      body.add([1, 2, 3]);
      catalog.dispose();
      catalog.dispose();
      await cancelled;
      expect(stopped, isTrue);
      expect(transport.disposed, isTrue);
      await expectLater(
        catalog.search('new'),
        _throwsKind(SeriesArtworkErrorKind.cancelled),
      );
      await expectLater(
        catalog.download(_candidate),
        _throwsKind(SeriesArtworkErrorKind.cancelled),
      );
      expect(transport.requests, hasLength(1));
    },
  );

  testWidgets('one hard deadline covers headers and an entire redirect chain', (
    tester,
  ) async {
    final first = Completer<SeriesArtworkResponse>();
    final second = Completer<SeriesArtworkResponse>();
    transport.reply = (_, _) =>
        transport.requests.length == 1 ? first.future : second.future;
    final timedCatalog = SeriesArtworkCatalog(
      transport: transport,
      timeout: const Duration(seconds: 5),
    );
    addTearDown(timedCatalog.dispose);
    final timedOut = expectLater(
      timedCatalog.search('manga'),
      _throwsKind(SeriesArtworkErrorKind.timeout),
    );
    await tester.pump(const Duration(seconds: 4));
    first.complete(_response(status: 302, headers: {'location': '?next=1'}));
    await tester.pump();
    expect(transport.requests, hasLength(2));
    await tester.pump(const Duration(seconds: 1));
    await timedOut;
    expect(transport.requests.last.aborted, isTrue);
    second.complete(_json([]));
  });

  testWidgets('trickling image chunks cannot extend the total deadline', (
    tester,
  ) async {
    var stopped = false;
    final body = StreamController<List<int>>(onCancel: () => stopped = true);
    addTearDown(body.close);
    transport.reply = (_, _) =>
        _response(headers: {'content-type': 'image/jpeg'}, body: body.stream);
    final timedCatalog = SeriesArtworkCatalog(
      transport: transport,
      timeout: const Duration(seconds: 5),
    );
    addTearDown(timedCatalog.dispose);
    final timedOut = expectLater(
      timedCatalog.download(_candidate),
      _throwsKind(SeriesArtworkErrorKind.timeout),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    body.add([1]);
    await tester.pump(const Duration(seconds: 2));
    body.add([2]);
    await tester.pump(const Duration(seconds: 1));
    await timedOut;
    expect(stopped, isTrue);
  });

  test(
    '429 respects a bounded Retry-After without retrying automatically',
    () async {
      var now = DateTime.utc(2026, 11, 18);
      final limitedCatalog = SeriesArtworkCatalog(
        transport: transport,
        now: () => now,
      );
      addTearDown(limitedCatalog.dispose);
      transport.reply = (_, _) =>
          _response(status: 429, headers: {'Retry-After': '999999'});
      final limited = throwsA(
        isA<SeriesArtworkException>()
            .having(
              (value) => value.kind,
              'kind',
              SeriesArtworkErrorKind.rateLimited,
            )
            .having((value) => value.statusCode, 'status', 429)
            .having(
              (value) => value.retryAfter,
              'retryAfter',
              const Duration(minutes: 5),
            ),
      );
      await expectLater(limitedCatalog.search('first'), limited);
      await expectLater(limitedCatalog.search('second'), limited);
      expect(transport.requests, hasLength(1));
      now = now.add(const Duration(minutes: 5));
      transport.reply = (_, _) => _json([]);
      expect(await limitedCatalog.search('third'), isEmpty);
      expect(transport.requests, hasLength(2));
    },
  );

  test(
    'Retry-After HTTP dates and invalid values have finite cooldowns',
    () async {
      final now = DateTime.utc(2026, 11, 18);
      for (final (header, expected) in [
        (
          HttpDate.format(now.add(const Duration(seconds: 12))),
          const Duration(seconds: 12),
        ),
        ('invalid', const Duration(seconds: 30)),
        ('-2', const Duration(seconds: 30)),
      ]) {
        final limitedCatalog = SeriesArtworkCatalog(
          transport: transport,
          now: () => now,
        );
        addTearDown(limitedCatalog.dispose);
        transport.reply = (_, _) =>
            _response(status: 429, headers: {'retry-after': header});
        await expectLater(
          limitedCatalog.search('manga'),
          throwsA(
            isA<SeriesArtworkException>().having(
              (value) => value.retryAfter,
              'retryAfter',
              expected,
            ),
          ),
        );
      }
    },
  );

  test(
    'concurrency is bounded and cancellation settles every active request',
    () async {
      final pending = Completer<SeriesArtworkResponse>();
      transport.reply = (_, _) => pending.future;
      final active = [
        for (var index = 0; index < 3; index++)
          expectLater(
            catalog.download(_candidate, thumbnail: true),
            _throwsKind(SeriesArtworkErrorKind.cancelled),
          ),
      ];
      await expectLater(
        catalog.download(_candidate),
        _throwsKind(SeriesArtworkErrorKind.unavailable),
      );
      expect(transport.requests, hasLength(3));
      catalog.cancel();
      await Future.wait(active);
      expect(transport.requests.every((request) => request.aborted), isTrue);
      pending.complete(
        _response(bytes: [1], headers: {'content-type': 'image/png'}),
      );
    },
  );

  test(
    'HTTP and network errors do not trigger account prompts or retries',
    () async {
      transport.reply = (_, _) => _response(status: 503);
      await expectLater(
        catalog.search('manga'),
        _throwsKind(SeriesArtworkErrorKind.unavailable),
      );
      expect(transport.requests, hasLength(1));
      transport.reply = (_, _) => throw const SocketException('offline');
      await expectLater(
        catalog.search('manga'),
        _throwsKind(SeriesArtworkErrorKind.offline),
      );
      expect(transport.requests, hasLength(2));
    },
  );
}

Matcher _throwsKind(SeriesArtworkErrorKind kind) => throwsA(
  isA<SeriesArtworkException>().having((value) => value.kind, 'kind', kind),
);

final _candidate = SeriesArtworkCandidate(
  id: '38',
  title: 'One Piece',
  pageUri: Uri.parse('https://kitsu.app/manga/one-piece'),
  thumbnailUri: Uri.parse(
    'https://media.kitsu.app/manga/38/cover_image/tiny-example.jpeg',
  ),
  imageUri: Uri.parse(
    'https://media.kitsu.app/manga/38/cover_image/small-example.jpeg',
  ),
  width: 1680,
  height: 400,
);

Map<String, dynamic> _manga(String id) => {
  'id': id,
  'type': 'manga',
  'attributes': <String, dynamic>{
    'slug': 'one-piece',
    'canonicalTitle': 'One Piece',
    'titles': {'en': 'One Piece', 'ja_jp': 'ONE PIECE'},
    'coverImage': _cover(id),
  },
};

const _aniListBannerBase =
    'https://s4.anilist.co/file/anilistcdn/media/manga/banner';

Map<String, dynamic> _aniListManga(int id) => {
  'id': id,
  'title': {'romaji': 'ONE PIECE', 'english': 'ONE PIECE', 'native': 'ワンピース'},
  'bannerImage': '$_aniListBannerBase/$id-hbbRZqC5MjYh.jpg',
  'siteUrl': 'https://external.example/untrusted-page',
};

SeriesArtworkResponse _aniListJson(List<Object?> media) => _response(
  headers: {
    HttpHeaders.contentTypeHeader:
        'application/graphql-response+json; charset=utf-8',
  },
  bytes: utf8.encode(
    jsonEncode({
      'data': {
        'Page': {'media': media},
      },
    }),
  ),
);

Map<String, dynamic> _attributes(Map<String, dynamic> manga) =>
    manga['attributes'] as Map<String, dynamic>;

Map<String, dynamic> _cover(
  String id, {
  int width = 1680,
  int height = 400,
}) => {
  'tiny': 'https://media.kitsu.app/manga/$id/cover_image/tiny-example.jpeg',
  'small': 'https://media.kitsu.app/manga/$id/cover_image/small-example.jpeg',
  'original': 'https://media.kitsu.app/manga/$id/cover_image/original.jpeg',
  'meta': {
    'dimensions': {
      'small': {'width': width, 'height': height},
    },
  },
};

SeriesArtworkResponse _json(List<Object?> data, {String? next}) => _response(
  bytes: utf8.encode(
    jsonEncode({
      'data': data,
      if (next != null) 'links': {'next': next},
    }),
  ),
);

SeriesArtworkResponse _response({
  int status = 200,
  Map<String, String> headers = const {
    'content-type': 'application/vnd.api+json',
  },
  List<int> bytes = const [],
  Stream<List<int>>? body,
  int contentLength = -1,
}) => SeriesArtworkResponse(
  statusCode: status,
  headers: headers,
  body: body ?? Stream.value(bytes),
  contentLength: contentLength,
);

typedef _Reply =
    FutureOr<SeriesArtworkResponse> Function(
      Uri uri,
      Map<String, String> headers,
    );

final class _FakeTransport implements SeriesArtworkTransport {
  _Reply reply = (_, _) => _json([]);
  final List<_FakeRequest> requests = [];
  bool disposed = false;

  @override
  SeriesArtworkRequest get(Uri uri, {required Map<String, String> headers}) =>
      _request(uri, headers);

  @override
  SeriesArtworkRequest post(
    Uri uri, {
    required Map<String, String> headers,
    required Uint8List body,
  }) => _request(uri, headers, body: body);

  SeriesArtworkRequest _request(
    Uri uri,
    Map<String, String> headers, {
    Uint8List? body,
  }) {
    final request = _FakeRequest(uri, Map.of(headers), body);
    requests.add(request);
    request.response = Future.sync(() => reply(uri, headers));
    return request;
  }

  @override
  void dispose() => disposed = true;
}

final class _FakeRequest implements SeriesArtworkRequest {
  _FakeRequest(this.uri, this.headers, this.body);

  final Uri uri;
  final Map<String, String> headers;
  final Uint8List? body;
  bool aborted = false;
  @override
  late final Future<SeriesArtworkResponse> response;

  @override
  void abort() => aborted = true;
}
