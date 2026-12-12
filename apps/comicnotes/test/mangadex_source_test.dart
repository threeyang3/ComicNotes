import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/web_comics/mangadex_source.dart';
import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;
import 'package:flutter_test/flutter_test.dart';

const _bookId = '11111111-1111-4111-b111-111111111111';
const _chapterId = '22222222-2222-4222-b222-222222222222';
const _otherChapter = '33333333-3333-4333-b333-333333333333';
const _book = {
  'id': _bookId,
  'attributes': {
    'title': {'en': 'The river', 'zh': '河流'},
    'description': {'en': 'A trip'},
    'originalLanguage': 'ja',
  },
  'relationships': [
    {
      'type': 'author',
      'attributes': {'name': 'Ada'},
    },
    {
      'type': 'cover_art',
      'attributes': {'fileName': 'one.png'},
    },
  ],
};

class _Transport extends Fake implements WebComicHttp {
  _Transport(this.reply, {this.status = 200});

  final Object Function(Uri) reply;
  final int status;
  final requests = <Uri>[];
  int closes = 0;

  @override
  Future<({Uint8List bytes, int status, Map<String, String> headers})> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
  }) async {
    final uri = Uri.parse(address);
    expect(uri.origin, 'https://api.mangadex.org');
    expect(method, 'GET');
    expect(headers, isEmpty);
    expect(data, isNull);
    expect(limit, lessThanOrEqualTo(4 * 1024 * 1024));
    requests.add(uri);
    final body = reply(uri);
    return (
      bytes: utf8.encode(body is String ? body : jsonEncode(body)),
      status: status,
      headers: <String, String>{},
    );
  }

  @override
  void close() => closes++;
}

MangaDexSource _session(_Transport http) {
  final session = MangaDexSource(http: http);
  addTearDown(session.close);
  return session;
}

void main() {
  test(
    'opening a built-in session is local and searching uses only the API',
    () async {
      final http = _Transport((uri) {
        expect(uri.path, '/manga');
        expect(uri.queryParameters['title'], 'A & B + 雨');
        expect(uri.queryParameters['offset'], uri.queryParameters['limit']);
        expect(uri.queryParameters['availableTranslatedLanguage[]'], 'en');
        expect(
          uri.queryParametersAll['includes[]'],
          containsAll(['author', 'cover_art']),
        );
        return {
          'result': 'ok',
          'data': [_book],
          'total': 80,
        };
      });
      final session = BuiltInWebSource.mangaDex.open(http: http);
      addTearDown(session.close);
      expect(session, isA<MangaDexSource>());
      expect(session.metadata['key'], 'manga_dex');
      expect((session.metadata['settings'] as List).map((v) => v['key']), [
        'language',
        'image_quality',
      ]);
      await session.call('settings', [
        {'language': 'en'},
      ]);
      await session.call('init');
      expect(http.requests, isEmpty);
      final result =
          await session.call('search', ['A & B + 雨', 2, null]) as Map;
      expect(result['more'], true);
      expect((result['comics'] as List).single, {
        'id': _bookId,
        'title': 'The river',
        'subtitle': 'Ada',
        'cover': 'https://uploads.mangadex.org/covers/$_bookId/one.png.256.jpg',
      });
      expect(http.requests, hasLength(1));
      session.close();
      session.close();
      expect(http.closes, 1);
      await expectLater(session.call('search', ['A', 1]), throwsStateError);
    },
  );

  test(
    'search resumes at the raw offset after a short page with a filtered row',
    () async {
      final http = _Transport((uri) {
        final offset = int.parse(uri.queryParameters['offset']!);
        return {
          'result': 'ok',
          'total': 3,
          'offset': offset,
          'data': offset == 0
              ? [_book, null]
              : [
                  {..._book, 'id': _otherChapter},
                ],
        };
      });
      final source = _session(http);
      final first = await source.call('search', ['River', 1, null]) as Map;
      expect(first['comics'], hasLength(1));
      expect(first['next'], 2);
      final last =
          await source.call('search', ['River', 2, first['next']]) as Map;
      expect(http.requests.last.queryParameters['offset'], '2');
      expect(last['more'], isFalse);
      expect(last['next'], isNull);
      await expectLater(
        source.call('search', ['River', 3, -1]),
        throwsFormatException,
      );
      expect(http.requests, hasLength(2));
    },
  );

  test(
    'stalled, mismatched or oversized search pages do not advance',
    () async {
      for (final bad in [
        {
          'offset': 0,
          'data': [_book],
        },
        {'offset': 1, 'data': []},
        {'offset': 1, 'data': List.filled(21, _book)},
      ]) {
        final http = _Transport((uri) => {'result': 'ok', 'total': 90, ...bad});
        await expectLater(
          _session(http).call('search', ['River', 2, 1]),
          throwsFormatException,
        );
        expect(http.requests, hasLength(1));
      }
    },
  );

  test(
    'short chapter feeds retain the requested language across settings changes',
    () async {
      final http = _Transport((uri) {
        if (uri.path == '/manga/$_bookId') {
          return {'result': 'ok', 'data': _book};
        }
        expect(uri.queryParameters['translatedLanguage[]'], 'en');
        final offset = int.parse(uri.queryParameters['offset']!);
        return {
          'result': 'ok',
          'total': 2,
          'offset': offset,
          'data': [
            {
              'id': offset == 0 ? _chapterId : _otherChapter,
              'attributes': {
                'translatedLanguage': 'en',
                'chapter': '${offset + 1}',
              },
              'extra': 'x' * (130 * 1024),
            },
          ],
        };
      });
      final source = _session(http);
      await source.call('settings', [
        {'language': 'en'},
      ]);
      final pending = source.call('details', [_bookId]);
      await source.call('settings', [
        {'language': 'zh'},
      ]);
      final book = await pending as Map;
      expect(book['title'], 'The river');
      expect((book['chapters'] as List).map((item) => item['id']), [
        _chapterId,
        _otherChapter,
      ]);
      expect(http.requests.last.queryParameters['offset'], '1');
    },
  );

  test(
    'a repeated chapter page halts the feed even if the server echoes offset',
    () async {
      final http = _Transport((uri) {
        if (uri.path == '/manga/$_bookId') {
          return {'result': 'ok', 'data': _book};
        }
        return {
          'result': 'ok',
          'total': 5,
          'offset': int.parse(uri.queryParameters['offset']!),
          'data': [
            {
              'id': _chapterId,
              'attributes': {'translatedLanguage': 'ja'},
            },
          ],
        };
      });
      await expectLater(
        _session(http).call('details', [_bookId]),
        throwsFormatException,
      );
      expect(http.requests, hasLength(3));
    },
  );

  test(
    'simultaneous manifest requests share only the transfer, not the chosen quality',
    () async {
      final http = _Transport(
        (_) => {
          'result': 'ok',
          'baseUrl': 'https://reader.example.org/signed/',
          'chapter': {
            'hash': 'abc',
            'data': ['original.png'],
            'dataSaver': ['preview.jpg'],
          },
        },
      );
      final source = _session(http);
      final original = source.call('chapter', [_bookId, _chapterId]);
      final changed = source.call('settings', [
        {'image_quality': 'Compressed'},
      ]);
      final preview = source.call('chapter', [_bookId, _chapterId]);
      await changed;
      expect(await original, [
        'https://reader.example.org/signed/data/abc/original.png',
      ]);
      expect(await preview, [
        'https://reader.example.org/signed/data-saver/abc/preview.jpg',
      ]);
      expect(http.requests, hasLength(1));
    },
  );

  test(
    'closing immediately wakes queued manifests and cancels their timers',
    () async {
      final http = _Transport(
        (_) => {
          'result': 'ok',
          'baseUrl': 'https://reader.example.org/signed',
          'chapter': {
            'hash': 'abc',
            'data': ['p.png'],
          },
        },
      );
      final source = _session(http);
      await source.call('chapter', [_bookId, _chapterId]);
      final retry = expectLater(
        source.call('chapter', [_bookId, _chapterId]),
        throwsStateError,
      );
      final next = expectLater(
        source.call('chapter', [_bookId, _otherChapter]),
        throwsStateError,
      );
      source.close();
      await Future.wait([
        retry,
        next,
      ]).timeout(const Duration(milliseconds: 500));
      expect(http.requests, hasLength(1));
    },
  );

  test(
    'selected translation keeps the saved source and episode identifiers',
    () async {
      final store = WebComicStore(null);
      addTearDown(store.close);
      store.saveSettings('manga_dex', {'language': 'en'});
      store.remember(
        'manga_dex',
        _bookId,
        _chapterId,
        'The river',
        'Rain',
        'v1',
        3,
      );
      final session = _session(
        _Transport((uri) {
          if (uri.path == '/manga/$_bookId') {
            return {'result': 'ok', 'data': _book};
          }
          expect(uri.queryParameters['translatedLanguage[]'], 'en');
          return {
            'result': 'ok',
            'total': 2,
            'data': [
              {
                'id': _otherChapter,
                'attributes': {'translatedLanguage': 'zh'},
              },
              {
                'id': _chapterId,
                'attributes': {'translatedLanguage': 'en', 'title': 'Rain'},
              },
            ],
          };
        }),
      );
      final source = session.metadata['key'] as String;
      await session.call('settings', [store.settings(source)]);
      final history = store.history(source: source).single;
      final details = await session.call('details', [history.comic]) as Map;
      final row = (details['chapters'] as List).single;
      expect(row['id'], history.episode);
      expect(store.resume(source, history.comic, row['id'], 'v1'), 3);
    },
  );

  test(
    'pages through the feed, credits groups and skips unusable or duplicate chapters',
    () async {
      const chapter = {
        'id': _chapterId,
        'attributes': {
          'translatedLanguage': 'zh',
          'chapter': '1.5',
          'title': '雨',
        },
        'relationships': [
          {
            'type': 'scanlation_group',
            'attributes': {'name': 'Team One'},
          },
          {
            'type': 'scanlation_group',
            'attributes': {'name': 'Team Two'},
          },
        ],
      };
      final http = _Transport((uri) {
        if (uri.path == '/manga/$_bookId') {
          return {'result': 'ok', 'data': _book};
        }
        expect(uri.path, '/manga/$_bookId/feed');
        expect(uri.queryParameters['includes[]'], 'scanlation_group');
        expect(uri.queryParameters['order[chapter]'], 'asc');
        expect(uri.queryParameters['includeExternalUrl'], '0');
        expect(uri.queryParameters.containsKey('translatedLanguage[]'), false);
        final count = int.parse(uri.queryParameters['limit']!);
        final first = uri.queryParameters['offset'] == '0';
        if (!first) expect(uri.queryParameters['offset'], '$count');
        return {
          'result': 'ok',
          'total': count + 1,
          'data': first
              ? [
                  {
                    'id': _otherChapter,
                    'attributes': {'pages': 0},
                  },
                  {
                    'id': _otherChapter,
                    'attributes': {'isUnavailable': true},
                  },
                  {
                    'id': _otherChapter,
                    'attributes': {
                      'externalUrl': 'https://example.org/outside',
                    },
                  },
                  ...List.filled(count - 3, chapter),
                ]
              : [
                  {
                    'id': _otherChapter,
                    'attributes': {'translatedLanguage': 'en', 'title': 'Rain'},
                  },
                ],
        };
      });
      final details = await _session(http).call('details', [_bookId]) as Map;
      expect(http.requests, hasLength(3));
      expect(details['title'], '河流');
      expect(details['originalLanguage'], 'ja');
      expect(details['description'], 'A trip');
      final rows = details['chapters'] as List;
      expect(rows, hasLength(2));
      expect(rows.first['id'], _chapterId);
      expect(rows.first['title'], contains('1.5'));
      expect(rows.first['credit'], 'Team One · Team Two');
      expect(rows.last['id'], _otherChapter);
      expect(rows.last['group'], isNot(rows.first['group']));
      expect(rows.last['title'], 'Rain');
    },
  );

  for (final saver in [false, true]) {
    test(
      'preserves signed image paths and page order with data saver = $saver',
      () async {
        const base = 'https://reader.example.org/token';
        final http = _Transport((uri) {
          expect(uri.path, '/at-home/server/$_chapterId');
          return {
            'result': 'ok',
            'baseUrl': base,
            'chapter': {
              'hash': 'abc',
              'data': ['2.png', '1.png'],
              'dataSaver': ['2.jpg', '1.jpg'],
            },
          };
        });
        final session = _session(http);
        final store = WebComicStore(null);
        addTearDown(store.close);
        store.saveSettings('manga_dex', {
          'image_quality': saver ? 'Compressed' : 'Original',
        });
        await session.call('settings', [store.settings('manga_dex')]);
        final pages =
            await session.call('chapter', [_bookId, _chapterId]) as List;
        final mode = saver ? 'data-saver' : 'data';
        final extension = saver ? 'jpg' : 'png';
        expect(pages, [
          for (final n in [2, 1]) '$base/$mode/abc/$n.$extension',
        ]);
        expect(
          await session.call('image', [pages.first, _bookId, _chapterId]),
          {'url': pages.first, 'headers': isEmpty},
        );
        expect(http.requests, hasLength(1));
      },
    );
  }

  test(
    'rejects unsafe paths, untrusted IDs, and server errors without exposing response data',
    () async {
      final http = _Transport(
        (_) => {
          'result': 'ok',
          'baseUrl': 'https://reader.example.org/token',
          'chapter': {
            'hash': 'abc',
            'data': ['../one.jpg'],
          },
        },
      );
      final session = _session(http);
      await expectLater(
        session.call('details', ['../outside']),
        throwsFormatException,
      );
      expect(http.requests, isEmpty);
      await expectLater(
        session.call('chapter', [_bookId, _chapterId]),
        throwsFormatException,
      );
      for (final status in [200, 429]) {
        final broken = _session(
          _Transport((_) => 'private-response', status: status),
        );
        await expectLater(
          broken.call('search', ['Test', 1]),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(contains('private-response')),
            ),
          ),
        );
      }
    },
  );
}
