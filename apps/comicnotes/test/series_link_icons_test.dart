import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/library/series_link_icons.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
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

  test('cleanup excludes active downloads and delays new writes', () async {
    final activity = DiskCacheActivity();
    final downloading = Completer<void>();
    final firstResponse = Completer<Uint8List>();
    final png = image.encodePng(image.Image(width: 16, height: 16));
    var requests = 0;
    final icons = SeriesLinkIcons(
      directory,
      cacheActivity: activity,
      download: (_) async {
        if (++requests != 1) return png;
        downloading.complete();
        return firstResponse.future;
      },
    );
    final uri = Uri.https('example.com', '/book');
    final first = icons.fetch(uri);
    await downloading.future;
    try {
      expect(activity.beginCleanup(), isNull);
    } finally {
      firstResponse.complete(png);
    }
    expect(await first, isTrue);

    final finish = activity.beginCleanup()!;
    late Future<bool> pending;
    try {
      await icons.cached(uri)!.delete();
      pending = icons.fetch(uri);
      await Future<void>.delayed(Duration.zero);
      expect(requests, 1);
      expect(icons.cached(uri), isNull);
    } finally {
      finish();
    }
    expect(await pending, isTrue);
    expect(requests, 2);
    expect(icons.cached(uri), isNotNull);
  });

  test('rejects a public-looking host that resolves to loopback', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      await request.response.close();
    });
    final lookups = <String>[];
    final icons = SeriesLinkIcons(
      directory,
      lookup: (host) async {
        lookups.add(host);
        return [InternetAddress.loopbackIPv4];
      },
    );
    final link = Uri.http('bookmark.example:${server.port}', '/chapter');
    expect(await icons.fetch(link), isFalse);
    expect(lookups, ['bookmark.example']);
    expect(requests, 0);
  });

  test('uses the first bitmap frame in a classic ICO', () async {
    const size = 16;
    const bitmap = 22;
    const pixels = bitmap + 40;
    final bytes = ByteData(pixels + size * size * 4 + size * 4)
      ..setUint16(2, 1, Endian.little)
      ..setUint16(4, 1, Endian.little)
      ..setUint8(6, size)
      ..setUint8(7, size)
      ..setUint16(10, 1, Endian.little)
      ..setUint16(12, 32, Endian.little)
      ..setUint32(14, 40 + size * size * 4 + size * 4, Endian.little)
      ..setUint32(18, bitmap, Endian.little)
      ..setUint32(bitmap, 40, Endian.little)
      ..setUint32(bitmap + 4, size, Endian.little)
      ..setUint32(bitmap + 8, size * 2, Endian.little)
      ..setUint16(bitmap + 12, 1, Endian.little)
      ..setUint16(bitmap + 14, 32, Endian.little);
    for (var index = 0; index < size * size; index++) {
      bytes.setUint32(pixels + index * 4, 0xff5e2c17, Endian.little);
    }
    final icons = SeriesLinkIcons(
      directory,
      download: (_) async => bytes.buffer.asUint8List(),
    );
    final uri = Uri.https('bitmap.example', '/book');
    expect(await icons.fetch(uri), isTrue);
    expect(image.decodePng(icons.cached(uri)!.readAsBytesSync())?.width, size);
  });
}
