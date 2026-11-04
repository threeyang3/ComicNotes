import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'http_server_helpers.dart';

const _path = '/apps/漫笺/第 01 卷.cbz';
const _sliceLength = 4 * 1024 * 1024;
const _token = 'fixture-token-not-a-real-credential';

void main() {
  late HttpServer server;
  late Directory work;
  late BaiduNetdiskStorageSource source;
  late HttpBaiduHttpTransport transport;
  late File input;
  final calls = <String>[];

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final credentials = StaticBaiduCredentialProvider(_token);
    transport = HttpBaiduHttpTransport(
      policy: BaiduRequestPolicy.loopback(server.port),
    );
    source = BaiduNetdiskStorageSource(
      credentials: credentials,
      transport: transport,
      api: BaiduApiClient(
        credentials: credentials,
        transport: transport,
        apiBase: base,
      ),
      uploadSliceBase: base,
    );
    work = await Directory.systemTemp.createTemp('baidu-upload-fixture-');
    input = File('${work.path}/book.cbz');
    calls.clear();
  });

  tearDown(() async {
    source.dispose();
    transport.dispose();
    await server.close(force: true);
    await work.delete(recursive: true);
  });

  void serve(FutureOr<void> Function(HttpRequest, String) response) {
    server.listen((request) async {
      await runServerHandler(() async {
        expect(request.uri.queryParameters['access_token'], _token);
        final method = request.uri.queryParameters['method']!;
        calls.add(method);
        await response(request, method);
      });
    });
  }

  test(
    'verifies multiple slices and publishes exactly the intended path',
    () async {
      final bytes = Uint8List(_sliceLength + 23);
      bytes.fillRange(_sliceLength, bytes.length, 91);
      await input.writeAsBytes(bytes);
      final totalDigest = md5.convert(bytes).toString();
      final parts = [
        Uint8List.sublistView(bytes, 0, _sliceLength),
        Uint8List.sublistView(bytes, _sliceLength),
      ];
      final digests = [for (final part in parts) md5.convert(part).toString()];
      serve((r, method) async {
        switch (method) {
          case 'precreate':
            final fields = await _form(r);
            expect(fields['autoinit'], '1');
            expect(fields['rtype'], '0');
            expect(fields['path'], _path);
            expect(fields['size'], '${bytes.length}');
            expect(jsonDecode(fields['block_list']!), digests);
            await _json(r, {
              'return_type': 1,
              'uploadid': 'fixture-upload',
              'block_list': [0, 1],
            });
          case 'upload':
            final query = r.uri.queryParameters;
            expect(r.uri.path, '/rest/2.0/pcs/superfile2');
            expect(query['path'], _path);
            expect(query['type'], 'tmpfile');
            expect(query['uploadid'], 'fixture-upload');
            final index = int.parse(query['partseq']!);
            final part = await _multipart(r);
            expect(part.length, parts[index].length);
            expect(md5.convert(part).toString(), digests[index]);
            await _json(r, {'md5': digests[index]});
          case 'create':
            final fields = await _form(r);
            expect(fields['rtype'], '0');
            expect(fields['path'], _path);
            expect(fields['uploadid'], 'fixture-upload');
            expect(jsonDecode(fields['block_list']!), digests);
            await _json(r, _metadata(bytes.length, totalDigest));
          case 'filemetas':
            expect(r.method, 'GET');
            expect(r.uri.queryParameters['fsids'], '[72]');
            await _json(r, {
              'list': [_metadata(bytes.length, totalDigest)],
            });
          default:
            fail('Unexpected request: $method');
        }
      });
      final progress = <int>[];
      final result = await source.uploadFile(
        localPath: input.path,
        remotePath: _path,
        onProgress: (sent, total) {
          expect(total, bytes.length);
          progress.add(sent);
        },
      );
      expect(result.fsid, '72');
      expect(result.path, _path);
      expect(result.revision, totalDigest);
      expect(result.size, bytes.length);
      expect(progress, [0, _sliceLength, bytes.length]);
      expect(calls, ['precreate', 'upload', 'upload', 'create', 'filemetas']);
    },
  );

  for (final sameContent in [false, true]) {
    test(
      'conflict links existing file only after byte verification ($sameContent)',
      () async {
        final bytes = utf8.encode('local comic');
        await input.writeAsBytes(bytes);
        final digest = md5
            .convert(sameContent ? bytes : utf8.encode('other comic'))
            .toString();
        serve((r, method) async {
          switch (method) {
            case 'precreate':
              expect((await _form(r))['rtype'], '0');
              await _json(r, {'errno': -8});
            case 'list':
              expect(r.uri.queryParameters['dir'], '/apps/漫笺');
              await _json(r, {
                'list': [_metadata(bytes.length, digest)],
              });
            case 'filemetas':
              await _json(r, {
                'list': [_metadata(bytes.length, digest)],
              });
            default:
              fail('A conflicting file must not be replaced: $method');
          }
        });
        final pending = source.uploadFile(
          localPath: input.path,
          remotePath: _path,
        );
        if (sameContent) {
          expect((await pending).fsid, '72');
        } else {
          await expectLater(pending, _sourceError(SourceErrorKind.integrity));
        }
        expect(calls, ['precreate', 'list', 'filemetas']);
      },
    );
  }

  test('cancelling after a part leaves no completed remote file', () async {
    final bytes = utf8.encode('cancel before create');
    await input.writeAsBytes(bytes);
    serve((r, method) async {
      if (method == 'precreate') {
        await _form(r);
        await _json(r, {
          'return_type': 1,
          'uploadid': 'fixture',
          'block_list': [0],
        });
      } else if (method == 'upload') {
        final part = await _multipart(r);
        await _json(r, {'md5': md5.convert(part).toString()});
      } else {
        fail('Cancellation must stop before $method');
      }
    });
    final cancellation = CancellationController();
    await expectLater(
      source.uploadFile(
        localPath: input.path,
        remotePath: _path,
        cancellation: cancellation.token,
        onProgress: (sent, _) {
          if (sent > 0) cancellation.cancel();
        },
      ),
      _sourceError(SourceErrorKind.cancelled),
    );
    expect(calls, ['precreate', 'upload']);
  });

  test(
    'write permission error does not reveal the response or retry',
    () async {
      await input.writeAsString('fixture');
      serve((r, method) async {
        expect(method, 'precreate');
        await _form(r);
        await _json(r, {'errno': -6, 'error_msg': _token});
      });
      await expectLater(
        source.uploadFile(localPath: input.path, remotePath: _path),
        throwsA(
          isA<SourceException>()
              .having((e) => e.kind, 'kind', SourceErrorKind.forbidden)
              .having(
                (e) => e.toString(),
                'public error',
                isNot(contains(_token)),
              ),
        ),
      );
      expect(calls, ['precreate']);
    },
  );

  test('redirects are never followed by a credential-bearing upload', () async {
    await input.writeAsString('fixture');
    serve((r, method) async {
      expect(method, 'precreate');
      await _form(r);
      r.response.statusCode = HttpStatus.temporaryRedirect;
      r.response.headers.set('location', '/rest/2.0/xpan/file?method=create');
      await r.response.close();
    });
    await expectLater(
      source.uploadFile(localPath: input.path, remotePath: _path),
      _sourceError(SourceErrorKind.protocol),
    );
    expect(calls, ['precreate']);
  });
}

Matcher _sourceError(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind));

Future<Map<String, String>> _form(HttpRequest r) async {
  expect(r.method, 'POST');
  expect(r.uri.path, '/rest/2.0/xpan/file');
  expect(r.headers.contentType?.mimeType, 'application/x-www-form-urlencoded');
  return Uri.splitQueryString(await utf8.decoder.bind(r).join());
}

Future<Uint8List> _multipart(HttpRequest r) async {
  expect(r.method, 'POST');
  expect(r.headers.contentType?.mimeType, 'multipart/form-data');
  final boundary = r.headers.contentType!.parameters['boundary'];
  final prefix = ascii.encode(
    '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="file"\r\n'
    'Content-Type: application/octet-stream\r\n\r\n',
  );
  final suffix = ascii.encode('\r\n--$boundary--\r\n');
  final body = (await r.fold<BytesBuilder>(
    BytesBuilder(copy: false),
    (acc, chunk) => acc..add(chunk),
  )).takeBytes();
  expect(r.contentLength, body.length);
  expect(body.take(prefix.length), orderedEquals(prefix));
  expect(body.skip(body.length - suffix.length), orderedEquals(suffix));
  return Uint8List.sublistView(
    body,
    prefix.length,
    body.length - suffix.length,
  );
}

Map<String, Object?> _metadata(int size, String digest) => {
  'fs_id': 72,
  'path': _path,
  'server_filename': '第 01 卷.cbz',
  'size': size,
  'md5': digest,
  'isdir': 0,
};

Future<void> _json(HttpRequest r, Map<String, Object?> data) async {
  r.response.headers.contentType = ContentType.json;
  r.response.write(jsonEncode({'errno': 0, ...data}));
  await r.response.close();
}
