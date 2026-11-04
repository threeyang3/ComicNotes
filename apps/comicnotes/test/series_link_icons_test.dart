import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/library/series_link_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('series-icons-test-');
  });
  tearDown(() => directory.delete(recursive: true));

  test('uses packaged marks for exact hosts without downloading', () async {
    var downloads = 0;
    final icons = SeriesLinkIcons(
      directory,
      download: (_) async {
        downloads++;
        return null;
      },
    );
    for (final (host, asset) in [
      ('www.comicores.cc', 'comicores.png'),
      ('comicores.com', 'comicores.png'),
      ('vol.moe', 'volmoe.png'),
      ('kzo.moe', 'volmoe.png'),
    ]) {
      final uri = Uri.https(host, '/series');
      expect(SeriesLinkIcons.assetFor(uri), 'assets/series_links/$asset');
      expect(await icons.fetch(uri), isFalse);
    }
    expect(SeriesLinkIcons.assetFor(Uri.https('vol.moe.example.org')), isNull);
    expect(downloads, 0);
  });

  test(
    'fetches one origin icon and only reads its cache after restart',
    () async {
      final requests = <Uri>[];
      final response = Completer<Uint8List?>();
      final icons = SeriesLinkIcons(
        directory,
        download: (uri) {
          requests.add(uri);
          return response.future;
        },
      );
      final first = Uri.parse(
        'https://example.com:8443/title?key=a%2Fb#chapter',
      );
      final second = Uri.parse('https://example.com:8443/other?key=c#page');
      final firstFetch = icons.fetch(first);
      final secondFetch = icons.fetch(second);
      expect(icons.cached(first), isNull);
      expect(requests, [Uri.parse('https://example.com:8443/favicon.ico')]);
      response.complete(image.encodeIco(image.Image(width: 32, height: 32)));
      expect(await firstFetch, isTrue);
      expect(await secondFetch, isTrue);

      final reopened = SeriesLinkIcons(
        directory,
        download: (_) async {
          fail('successful origin should not be fetched again');
        },
      );
      final file = reopened.cached(first);
      expect(file?.path, reopened.cached(second)?.path);
      expect(image.decodePng(file!.readAsBytesSync())?.width, 32);
      expect(await reopened.fetch(second), isTrue);
    },
  );

  test('leaves a missing cache on failure and skips local addresses', () async {
    final requests = <Uri>[];
    final icons = SeriesLinkIcons(
      directory,
      download: (uri) async {
        requests.add(uri);
        return Uint8List.fromList(List.filled(32, 1));
      },
    );
    final page = Uri.https('invalid.example', '/title');
    expect(await icons.fetch(page), isFalse);
    expect(icons.cached(page), isNull);
    expect(icons.cached(page), isNull);
    expect(await icons.fetch(Uri.parse('http://127.0.0.1/page')), isFalse);
    expect(await icons.fetch(Uri.parse('http://[::1]/page')), isFalse);
    expect(requests, [Uri.https('invalid.example', '/favicon.ico')]);
  });
}
