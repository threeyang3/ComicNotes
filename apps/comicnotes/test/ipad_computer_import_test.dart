import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/library/ipad_computer_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  Future<({IPadComputerImportSession session, Directory temporary})>
  start() async {
    final temporary = await Directory.systemTemp.createTemp(
      'manjian-transfer-test-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    final session = await IPadComputerImportSession.start(
      address: InternetAddress.loopbackIPv4,
      temporaryRoot: temporary,
      capacityBytes: 8,
    );
    addTearDown(session.close);
    return (session: session, temporary: temporary);
  }

  test(
    'accepts only addressed uploads and holds the files for review',
    () async {
      final (session: session, temporary: temporary) = await start();
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      addTearDown(() => client.close(force: true));

      Future<int> fetch(
        Uri url, {
        String? host,
        String? origin,
        List<int>? body,
      }) async {
        final request = await client.openUrl(
          body == null ? 'GET' : 'POST',
          url,
        );
        if (host != null) request.headers.set(HttpHeaders.hostHeader, host);
        if (origin != null) request.headers.set('Origin', origin);
        if (body != null) {
          request.headers.contentType = ContentType.binary;
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close();
        final text = await response.transform(utf8.decoder).join();
        if (body == null && response.statusCode == HttpStatus.ok) {
          expect(text, contains('发送漫画到漫笺'));
          expect(text, contains('accept=".cbz,.pdf,.epub,.mobi"'));
          expect(
            response.headers.value(HttpHeaders.cacheControlHeader),
            'no-store',
          );
        }
        return response.statusCode;
      }

      Uri upload(String name) => session.url
          .resolve('upload')
          .replace(queryParameters: {'name': name});

      expect(await fetch(session.url), HttpStatus.ok);
      expect(await fetch(session.url.replace(path: '/')), HttpStatus.notFound);
      expect(
        await fetch(session.url, host: 'other.invalid'),
        HttpStatus.forbidden,
      );
      expect(
        await fetch(
          upload('漫画.cbz'),
          origin: 'http://other.invalid',
          body: [1],
        ),
        HttpStatus.forbidden,
      );
      expect(
        await fetch(upload('../漫画.cbz'), body: [1]),
        HttpStatus.badRequest,
      );
      expect(await fetch(upload('资料.html'), body: [1]), HttpStatus.badRequest);
      expect(session.paths, isEmpty);

      expect(
        await fetch(
          upload('漫画.cbz'),
          origin: session.url.origin,
          body: [1, 2, 3],
        ),
        HttpStatus.created,
      );
      final received = File(session.paths.single);
      expect(p.basename(received.path), '漫画.cbz');
      expect(await received.readAsBytes(), [1, 2, 3]);
      expect(
        await fetch(upload('另一本.epub'), body: List.filled(6, 0)),
        HttpStatus.requestEntityTooLarge,
      );
      expect(session.paths, [received.path]);
      final pdf = ascii.encode('%PDF-');
      expect(await fetch(upload('另一本.PDF'), body: pdf), HttpStatus.created);
      expect(p.basename(session.paths.last), '另一本.PDF');
      expect(await File(session.paths.last).readAsBytes(), pdf);

      await session.stopReceiving();
      expect(session.accepting, isFalse);
      expect(await received.exists(), isTrue);
      await session.close();
      expect(await temporary.list().isEmpty, isTrue);
    },
  );

  test(
    'closing reception interrupts and removes an incomplete upload',
    () async {
      final (session: session, temporary: temporary) = await start();
      final socket = await Socket.connect(session.url.host, session.url.port);
      addTearDown(socket.destroy);
      socket.listen((_) {}, onError: (Object _) {});
      final started = Completer<void>();
      session.addListener(() {
        if (session.receiving && !started.isCompleted) started.complete();
      });
      socket.write(
        'POST ${session.url.resolve('upload').path}?name=comic.cbz HTTP/1.1\r\n'
        'Host: ${session.url.authority}\r\n'
        'Content-Type: application/octet-stream\r\n'
        'Content-Length: 6\r\n\r\n123',
      );
      await socket.flush();
      await started.future.timeout(const Duration(seconds: 5));

      await session.close().timeout(const Duration(seconds: 5));

      expect(session.paths, isEmpty);
      expect(await temporary.list().isEmpty, isTrue);
    },
  );
}
