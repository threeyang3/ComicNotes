import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'web_comic_samples.dart';

// Opt in with --dart-define=MANJIAN_LIVE_WEB_COMIC=true. Public HTTP only.
// Fresh source session per site. No application storage, page cache, reader
// prefetch or parallel requests. Get just the opening image of each chapter.
void main() {
  const enabled = bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC');
  const filter = String.fromEnvironment('MANJIAN_WEB_SITE');
  const websitesOnly = bool.fromEnvironment('MANJIAN_WEB_SITES_ONLY');
  if (enabled && websitesOnly && websiteSamples().isEmpty) {
    throw ArgumentError('Expected website samples.');
  }
  for (final site in websiteSamples()) {
    test(
      'live website images ${site.name}',
      () async {
        final urls = websiteFirstImages(site);
        const idle = int.fromEnvironment('MANJIAN_WEB_IDLE_SECONDS');
        final sockets = _Sockets();
        final http = HttpOverrides.runWithHttpOverrides(
          WebComicHttp.websiteImages,
          sockets,
        );
        try {
          for (final (i, url) in urls.indexed) {
            if (idle > 0 && i > 0) {
              await Future<void>.delayed(Duration(seconds: idle));
            }
            sockets.opens.clear();
            final timing = <String, Object?>{'site': site.name, 'index': i};
            final clock = Stopwatch()..start();
            final document = WebComicDocument.website(
              site.sourceKey,
              'sample',
              '$i',
              [url],
              chapterHttp: http,
            );
            await _firstImage(document, clock, timing);
            timing['idleSeconds'] = i == 0 ? 0 : idle;
            timing['opens'] = sockets.opens;
            // ignore: avoid_print
            print('WEB_IMAGE ${jsonEncode(timing)}');
          }
        } finally {
          http.close();
        }
      },
      skip: !enabled,
      timeout: const Timeout(Duration(minutes: 2)),
    );
    if (filter.isNotEmpty) return;
  }
  if (websitesOnly) return;
  for (final sample in nativeSamples()) {
    test(
      'live native ${sample.site.id}',
      () async {
        final session = sample.site.open();
        final result = <String, Object?>{
          'site': sample.site.id,
          'book': sample.id,
          'query': sample.query,
          'startUtc': DateTime.now().toUtc().toIso8601String(),
          'prefetch': false,
        };
        try {
          await session.call('settings', [
            if (sample.site == BuiltInWebSource.mangaDex)
              const {'language': 'en', 'image_quality': 'Original'}
            else
              const {},
          ]);
          await session.call('init');
          final clock = Stopwatch()..start();
          final home = await session.call('search', ['', 1, null]) as Map;
          result['homeMs'] = clock.elapsedMilliseconds;
          result['homeWorks'] = (home['comics'] as List).length;
          expect(result['homeWorks'], isPositive);
          final elapsed = Stopwatch()..start();
          clock.reset();
          final found =
              await session.call('search', [sample.query, 1, null]) as Map;
          result['searchMs'] = clock.elapsedMilliseconds;
          final works = found['comics'] as List;
          result['matches'] = works.length;
          expect(works.any((row) => row['id'] == sample.id), isTrue);
          clock.reset();
          final details = await session.call('details', [sample.id]) as Map;
          result['directoryMs'] = clock.elapsedMilliseconds;
          result['title'] = details['title'];
          final chapters = details['chapters'] as List;
          result['chapters'] = chapters.length;
          final firstIndex = chapters.indexWhere(
            (row) => row['id'] == sample.first,
          );
          expect(firstIndex, isNonNegative);
          expect(chapters.length, greaterThan(firstIndex + 2));
          expect(chapters[firstIndex + 1]['id'], sample.second);
          expect(chapters[firstIndex + 2]['id'], sample.third);
          for (final i in [0, 1, 2]) {
            final id = chapters[firstIndex + i]['id'] as String;
            final timing = <String, Object?>{'id': id};
            result[['first', 'next', 'third'][i]] = timing;
            clock.reset();
            final document = await WebComicDocument.openSourceChapter(
              session,
              sample.id,
              id,
              rightToLeft: sample.site.rightToLeft,
            );
            timing['manifestMs'] = clock.elapsedMilliseconds;
            timing['pageCount'] = document.pageCount;
            await _firstImage(document, clock, timing, elapsed: elapsed);
          }
        } finally {
          session.close();
          // ignore: avoid_print
          print('WEB_READER ${jsonEncode(result)}');
        }
      },
      skip: !enabled,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

Future<void> _firstImage(
  WebComicDocument document,
  Stopwatch clock,
  Map<String, Object?> timing, {
  Stopwatch? elapsed,
}) async {
  try {
    final listed = clock.elapsedMicroseconds;
    final bytes = await document.readPage(0);
    final downloaded = clock.elapsedMicroseconds;
    timing['imageMs'] = (downloaded - listed) ~/ 1000;
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      final decoded = clock.elapsedMicroseconds;
      try {
        timing['decodeMs'] = (decoded - downloaded) ~/ 1000;
        timing['imageDecodeMs'] = (decoded - listed) ~/ 1000;
        timing['totalMs'] = decoded ~/ 1000;
        if (elapsed != null) {
          timing['sinceSearchMs'] = elapsed.elapsedMilliseconds;
        }
        expect(frame.image.width, isPositive);
        expect(frame.image.height, isPositive);
        timing['dimensions'] = '${frame.image.width}x${frame.image.height}';
        timing['bytes'] = bytes.length;
        timing['sha256'] = sha256.convert(bytes).toString().substring(0, 16);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } finally {
    document.close();
  }
}

// Observe the real HttpClient without changing its proxy, TLS or socket policy.
// A session-local ID distinguishes reused connections without logging addresses.
class _Sockets extends HttpOverrides {
  final _ids = <(String, int), int>{};
  final opens = <Map<String, int?>>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _ObservedClient(super.createHttpClient(context), this);
}

class _ObservedClient extends Fake implements HttpClient {
  _ObservedClient(this._client, this._sockets);

  final HttpClient _client;
  final _Sockets _sockets;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final timer = Stopwatch()..start();
    final request = await _client.openUrl(method, url);
    final port = request.connectionInfo?.localPort;
    final ids = _sockets._ids;
    _sockets.opens.add({
      'ms': timer.elapsedMilliseconds,
      'id': port == null
          ? null
          : ids.putIfAbsent((url.origin, port), () => ids.length + 1),
    });
    return request;
  }

  @override
  set userAgent(String? value) => _client.userAgent = value;
  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;
  @override
  set idleTimeout(Duration value) => _client.idleTimeout = value;
  @override
  set maxConnectionsPerHost(int? value) =>
      _client.maxConnectionsPerHost = value;
  @override
  void close({bool force = false}) => _client.close(force: force);
}
