import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  test(
    'recovers a real Nutstore listing cap using persisted object ages',
    () async {
      const ownerId = '10000000-0101-4040-8080-111111111111';
      const manifest = 'manjian-personal-data-$ownerId.json';
      const directory = '/dav/Manjian Sync/personal-data-objects/$ownerId/';
      const shard = '${directory}a/';
      const state = '${directory}unreferenced.json';
      final bytes = utf8.encode('[]');
      final digest = sha256.convert(bytes);
      String object(int serial) =>
          'a0000000-0000-4000-8000-${serial.toString().padLeft(12, '0')}-$digest';

      final active = object(1);
      final previouslySeen = '$shard${object(2)}.json';
      final visible = '$shard${object(3)}.json';
      final hidden = '$shard${object(4)}.json';
      const stage =
          '${shard}manjian-pending-b0000000-0000-4000-8000-000000000001.json';
      final files = <String, List<int>>{
        '$shard$active.json': bytes,
        previouslySeen: bytes,
      };
      final deletions = <String>[];
      final source = await _fixture((request) async {
        final path = Uri.decodeComponent(request.uri.path);
        final response = request.response;
        switch (request.method) {
          case 'PROPFIND':
            await request.drain<void>();
            final listing = switch (path) {
              directory => [
                _row('${Uri(path: directory)}', directory: true),
                _row('${Uri(path: shard)}', directory: true),
              ],
              shard => [
                _row('${Uri(path: shard)}', directory: true),
                for (final file in [
                  ...files.keys.where(
                    (name) =>
                        name.startsWith(shard) &&
                        name != previouslySeen &&
                        name != hidden,
                  ),
                  if (files.containsKey(previouslySeen)) previouslySeen,
                  if (files.containsKey(hidden)) hidden,
                ].take(749))
                  _row('${Uri(path: file)}'),
              ],
              _ => fail('Unexpected listing of $path'),
            };
            await _xml(request, listing.join());
            return;
          case 'GET':
            if (files[path] case final file?) {
              response.add(file);
            } else {
              response.statusCode = HttpStatus.notFound;
            }
          case 'PUT':
            expect(path, state);
            files[path] = await request.fold<List<int>>(
              [],
              (all, next) => all..addAll(next),
            );
            response.statusCode = HttpStatus.created;
          case 'DELETE':
            deletions.add(path);
            response.statusCode = files.remove(path) == null
                ? HttpStatus.notFound
                : HttpStatus.noContent;
          default:
            fail('Unexpected request ${request.method} $path');
        }
        await response.close();
      }, nutstore: true);

      final start = DateTime.utc(2026, 1, 1);
      DateTime day(int offset) => start.add(Duration(days: offset));
      WebDavSyncStorage open() => source.syncStorage(WebDavStorageSource.root);
      var storage = open();
      Future<void> collect(int offset) => storage.collectPersonalDataObjects(
        manifest,
        {active},
        now: day(offset),
      );
      Map<String, Object?> marks() =>
          (jsonDecode(utf8.decode(files[state]!))
                  as Map<String, Object?>)['objects']!
              as Map<String, Object?>;
      final shardLocator = SourceLocator(
        'webdav:/Manjian%20Sync/personal-data-objects/$ownerId/a/',
      );

      await collect(0);
      expect(marks()['a/${object(2)}.json'], day(0).millisecondsSinceEpoch);

      files.addAll({
        visible: bytes,
        stage: bytes,
        for (var i = 0; i < 746; i++) '${shard}unmanaged-$i': bytes,
        hidden: bytes,
      });
      await expectLater(
        source.list(shardLocator),
        throwsA(same(WebDavStorageSource.directoryLimit)),
      );
      await collect(1);
      expect(marks(), {
        'a/${object(2)}.json': day(0).millisecondsSinceEpoch,
        'a/${object(3)}.json': day(1).millisecondsSinceEpoch,
        'a/${stage.split('/').last}': day(1).millisecondsSinceEpoch,
      });
      expect(deletions, isEmpty);

      storage = open();
      await collect(7);
      expect(deletions, [previouslySeen]);
      expect(marks()['a/${object(3)}.json'], day(1).millisecondsSinceEpoch);
      expect(files[hidden], bytes);

      await collect(8);
      expect(deletions, unorderedEquals([previouslySeen, visible, stage]));
      expect(await source.list(shardLocator), hasLength(748));
      expect(files[hidden], bytes);
      await collect(9);
      expect(marks()['a/${object(4)}.json'], day(9).millisecondsSinceEpoch);
      await collect(15);
      expect(files[hidden], bytes);
      await collect(16);
      expect(files[hidden], isNull);
      expect(await storage.readPersonalDataObject(manifest, active), bytes);
      expect(
        files.keys.where((file) => file.startsWith('${shard}unmanaged-')),
        hasLength(746),
      );
    },
  );

  test('initial revision accepts only a fresh strong ETag', () async {
    for (final tag in ['"revision1"', 'W/"revision1"', '', null]) {
      var calls = 0;
      var currentTag = tag;
      final source = await _fixture((request) async {
        calls++;
        expect(request.method, 'PROPFIND');
        await _xml(
          request,
          _row('/dav/book.cbz').replaceFirst(
            '<getetag>"revision1"</getetag>',
            currentTag == null ? '' : '<getetag>$currentTag</getetag>',
          ),
        );
      });
      final first = await source.openRandomAccess(
        SourceLocator('webdav:/book.cbz'),
      );
      addTearDown(first.close);
      final initial = first as InitialSourceRevision;
      final expected = tag == '"revision1"' ? tag : null;
      expect(await initial.initialContentRevision(), expected);
      expect(await initial.initialContentRevision(), expected);
      expect(calls, 1);
      await first.close();
      await expectLater(initial.initialContentRevision(), throwsStateError);

      currentTag = '"revision2"';
      final second = await source.openRandomAccess(
        SourceLocator('webdav:/book.cbz'),
      );
      addTearDown(second.close);
      final next = second as InitialSourceRevision;
      expect(await next.initialContentRevision(), '"revision2"');
      expect(second.identifier, first.identifier);
      expect(calls, 2);
      source.session.revoke();
      await expectLater(
        next.initialContentRevision(),
        _failsWith(SourceErrorKind.cancelled),
      );
      expect(calls, 2);
    }
  });

  test(
    'creates only the requested WebDAV folder and rejects a duplicate',
    () async {
      final paths = <String>[];
      final source = await _fixture((request) async {
        expect(request.method, 'MKCOL');
        expect(request.headers.value(HttpHeaders.authorizationHeader), _auth);
        paths.add(Uri.decodeComponent(request.uri.path));
        request.response.statusCode = paths.length == 1
            ? HttpStatus.created
            : HttpStatus.methodNotAllowed;
        await request.response.close();
      });
      final parent = SourceLocator('webdav:/%E6%BC%AB%E7%94%BB/');
      final entry = await source.createFolder(parent, ' 阅读 同步 ');
      expect(entry.name, '阅读 同步');
      expect(entry.kind, SourceEntryKind.directory);
      expect(
        entry.locator.value,
        'webdav:/%E6%BC%AB%E7%94%BB/${Uri.encodeComponent(entry.name)}/',
      );
      await expectLater(
        source.createFolder(parent, entry.name),
        throwsA(same(WebDavStorageSource.folderAlreadyExists)),
      );
      expect(paths, ['/dav/漫画/阅读 同步/', '/dav/漫画/阅读 同步/']);
    },
  );

  test(
    'folder creation rejects invalid paths, cancellation and redirects',
    () async {
      final paths = <String>[];
      final source = await _fixture((request) async {
        expect(request.method, 'MKCOL');
        paths.add(request.uri.path);
        if (request.uri.path.endsWith('/redirect/')) {
          request.response.statusCode = HttpStatus.temporaryRedirect;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            '/dav/other/',
          );
        } else {
          request.response.statusCode = HttpStatus.forbidden;
        }
        await request.response.close();
      });
      final root = WebDavStorageSource.root;
      for (final invalid in ['', ' ', '.', '..', 'a/b', r'a\b', 'a\n']) {
        await expectLater(
          source.createFolder(root, invalid),
          throwsArgumentError,
        );
      }
      await expectLater(
        source.createFolder(SourceLocator('webdav:/file.cbz'), 'folder'),
        _failsWith(SourceErrorKind.notFound),
      );
      final cancellation = CancellationController()..cancel();
      await expectLater(
        source.createFolder(root, 'folder', cancellation: cancellation.token),
        _failsWith(SourceErrorKind.cancelled),
      );
      expect(paths, isEmpty);
      await expectLater(
        source.createFolder(root, 'forbidden'),
        _failsWith(SourceErrorKind.forbidden),
      );
      await expectLater(
        source.createFolder(root, 'redirect'),
        _failsWith(SourceErrorKind.protocol),
      );
      expect(paths, ['/dav/forbidden/', '/dav/redirect/']);
    },
  );

  test(
    'sync publishes snapshots and immutable images inside the selected folder',
    () async {
      const parent = '/dav/漫画/';
      const directory = '${parent}Manjian Sync/';
      const imageDirectory = '${directory}images/';
      const device = 'aabbccdd-1234-4321-aabb-112233445566';
      const manifest = 'manjian-progress-$device.json';
      const quark = 'manjian-quark-$device.json';
      const quarkLocal = 'manjian-quark-local-$device.json';
      const quarkAccounts = 'manjian-quark-accounts-$device.json';
      const chapterEdits = 'manjian-chapter-edits-$device.json';
      const invalidLocal = 'manjian-quark-local-not-a-device.json';
      const writableManifests = {
        '$directory$manifest',
        '$directory$quarkLocal',
        '$directory$chapterEdits',
      };
      final directories = {parent};
      final files = <String, List<int>>{};
      final staged = <String>[];
      final moved = <String>[];
      final updatedInPlace = <String>[];
      final deleted = <String>[];
      void Function()? onImageListing;
      final source = await _fixture((request) async {
        expect(request.headers.value(HttpHeaders.authorizationHeader), _auth);
        final path = Uri.decodeComponent(request.uri.path);
        expect(path, startsWith(directory));
        final response = request.response;
        switch (request.method) {
          case 'PROPFIND':
            if (path == imageDirectory) onImageListing?.call();
            if (!directories.contains(path)) {
              response.statusCode = HttpStatus.notFound;
              break;
            }
            final rows = [
              _row(Uri(path: path).toString(), directory: true),
              if (request.headers.value('Depth') == '1') ...[
                if (path == directory) ...[
                  _row(Uri(path: imageDirectory).toString(), directory: true),
                  _row(Uri(path: '${directory}unrelated.cbz').toString()),
                ],
                for (final file in files.keys)
                  if (file.startsWith(path) &&
                      !file.substring(path.length).contains('/'))
                    _row(Uri(path: file).toString()),
              ],
            ];
            await _xml(request, rows.join());
            return;
          case 'MKCOL':
            expect(path, anyOf(directory, imageDirectory));
            response.statusCode = directories.add(path)
                ? HttpStatus.created
                : HttpStatus.methodNotAllowed;
          case 'PUT':
            if (writableManifests.contains(path)) {
              expect(files, contains(path));
              expect(request.headers.contentType?.mimeType, 'application/json');
              updatedInPlace.add(path);
              response.statusCode = HttpStatus.noContent;
            } else {
              expect(path.split('/').last, startsWith('manjian-pending-'));
              expect(request.headers.value(HttpHeaders.ifNoneMatchHeader), '*');
              staged.add(path);
              response.statusCode = HttpStatus.created;
            }
            files[path] = await request.fold<List<int>>(
              [],
              (all, next) => all..addAll(next),
            );
          case 'MOVE':
            expect(staged, contains(path));
            final destination = Uri.parse(
              request.headers.value('Destination')!,
            );
            expect(
              destination.authority,
              request.headers.value(HttpHeaders.hostHeader),
            );
            final target = Uri.decodeComponent(destination.path);
            final overwrite = request.headers.value('Overwrite');
            if (target.startsWith(imageDirectory)) {
              expect(overwrite, 'F');
              // Model another device winning the conditional MOVE.
              files[target] = files[path]!;
              response.statusCode = HttpStatus.preconditionFailed;
            } else {
              expect(overwrite, 'T');
              expect(writableManifests, contains(target));
              response.statusCode = files.containsKey(target)
                  ? HttpStatus.conflict
                  : HttpStatus.created;
              if (response.statusCode == HttpStatus.created) {
                files[target] = files.remove(path)!;
              }
            }
            moved.add(target);
          case 'DELETE':
            expect(staged, contains(path));
            deleted.add(path);
            files.remove(path);
            response.statusCode = HttpStatus.noContent;
          case 'GET':
            final bytes = files[path];
            if (bytes == null) {
              response.statusCode = HttpStatus.notFound;
            } else {
              response.add(bytes);
            }
          default:
            fail('Unexpected WebDAV method ${request.method}');
        }
        await response.close();
      });
      final sync = source.syncStorage(
        SourceLocator('webdav:/%E6%BC%AB%E7%94%BB/'),
      );
      await sync.ensureDirectories();
      await sync.ensureDirectories();
      expect(directories, {parent, directory, imageDirectory});
      expect(await sync.listManifests(), isEmpty);
      expect(await sync.readManifest(manifest), isNull);
      final bytes = Uint8List.fromList(utf8.encode('{"version":1}'));
      final updated = Uint8List.fromList(utf8.encode('{"version":2}'));
      await sync.writeManifest(manifest, bytes);
      await sync.writeManifest(manifest, updated, replaceExisting: true);
      expect(await sync.listManifests(), [manifest]);
      expect(await sync.readManifest(manifest), updated);

      final image = Uint8List(96 * 1024)..[0] = 1;
      final digest = sha256.convert(image).toString();
      expect(await sync.readImage(digest), isNull);
      final uploadBuffer = Uint8List.fromList(image);
      onImageListing = () => uploadBuffer[0] = 9;
      await sync.writeImage(digest, uploadBuffer);
      onImageListing = null;
      expect(uploadBuffer[0], 9);
      expect(files['$imageDirectory$digest.png']!.first, image.first);
      expect(await sync.readImage(digest), image);
      expect(await sync.listManifests(), [manifest]);
      await sync.writeImage(digest, image);
      expect(moved, ['$directory$manifest', '$imageDirectory$digest.png']);
      expect(updatedInPlace, ['$directory$manifest']);
      expect(deleted, hasLength(1));
      expect(files.keys, unorderedEquals(moved.toSet()));
      await expectLater(
        sync.writeImage(digest, Uint8List.fromList([9])),
        _failsWith(SourceErrorKind.integrity),
      );
      files['$imageDirectory$digest.png'] = Uint8List.fromList(image)..[0] = 9;
      await expectLater(
        sync.readImage(digest),
        _failsWith(SourceErrorKind.integrity),
      );

      files['$directory$quark'] = [4];
      files['$directory$quarkAccounts'] = [5];
      files['$directory$invalidLocal'] = [6];
      expect(await sync.readQuarkManifest(quarkLocal, local: true), isNull);
      await sync.writeQuarkManifest(quarkLocal, bytes, local: true);
      await sync.writeQuarkManifest(
        quarkLocal,
        updated,
        local: true,
        replaceExisting: true,
      );
      final names = await sync.listSyncManifests();
      expect(names.library, [manifest]);
      expect(names.quark, [quark]);
      expect(names.quarkLocal, [quarkLocal]);
      expect(names.quarkAccounts, [quarkAccounts]);
      expect(await sync.readQuarkManifest(quarkLocal, local: true), updated);
      expect(await sync.readQuarkManifest(quark), [4]);
      expect(await sync.readQuarkAccountManifest(quarkAccounts), [5]);
      expect(() => sync.readQuarkManifest(quarkLocal), throwsArgumentError);
      for (final name in [quark, quarkAccounts, invalidLocal]) {
        expect(
          () => sync.writeQuarkManifest(name, updated, local: true),
          throwsArgumentError,
        );
      }
      expect(updatedInPlace.last, '$directory$quarkLocal');
      expect(files['$directory$invalidLocal'], [6]);

      // The edit companion is a separate, bounded manifest in the same sync
      // directory. Existing library/chapter name filters must ignore it.
      expect(await sync.readChapterEditsManifest(chapterEdits), isNull);
      await sync.writeChapterEditsManifest(chapterEdits, bytes);
      await sync.writeChapterEditsManifest(
        chapterEdits,
        updated,
        replaceExisting: true,
      );
      expect(await sync.readChapterEditsManifest(chapterEdits), updated);
      final withEdits = await sync.listSyncManifests();
      expect(withEdits.chapterEdits, [chapterEdits]);
      expect(withEdits.chapters, isEmpty);
      expect(withEdits.library, [manifest]);
      expect(updatedInPlace.last, '$directory$chapterEdits');
      expect(() => sync.readChapterManifest(chapterEdits), throwsArgumentError);
      for (final name in [manifest, quark, '../$chapterEdits']) {
        expect(() => sync.readChapterEditsManifest(name), throwsArgumentError);
        expect(
          () => sync.writeChapterEditsManifest(name, bytes),
          throwsArgumentError,
        );
      }
    },
  );

  test(
    'sync rejects invalid paths, oversized manifests and write redirects',
    () async {
      const manifest = 'manjian-01234567-89ab-cdef-0123-456789abcdef.json';
      final requests = <String>[];
      final source = await _fixture((request) async {
        requests.add(request.method);
        expect(
          Uri.decodeComponent(request.uri.path),
          startsWith('/dav/Manjian Sync/'),
        );
        switch (request.method) {
          case 'PUT':
            request.response.statusCode = HttpStatus.temporaryRedirect;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/dav/another-file.cbz',
            );
          case 'GET':
            request.response.add(
              Uint8List(WebDavSyncStorage.maximumManifestBytes + 1),
            );
          default:
            fail('Unexpected WebDAV method ${request.method}');
        }
        await request.response.close();
      });
      final sync = source.syncStorage(WebDavStorageSource.root);
      expect(
        () => source.syncStorage(SourceLocator('webdav:/comic.cbz')),
        _failsWith(SourceErrorKind.notFound),
      );
      expect(() => sync.readManifest('../manifest.json'), throwsArgumentError);
      await expectLater(sync.readImage('a' * 63), throwsArgumentError);
      await expectLater(
        sync.writeManifest(
          manifest,
          Uint8List(WebDavSyncStorage.maximumManifestBytes + 1),
        ),
        throwsArgumentError,
      );
      expect(requests, isEmpty);

      await expectLater(
        sync.readManifest(manifest),
        _failsWith(SourceErrorKind.protocol),
      );
      await expectLater(
        sync.writeManifest(manifest, Uint8List.fromList([1])),
        _failsWith(SourceErrorKind.protocol),
      );
      expect(requests, ['GET', 'PUT']);
      source.dispose();
      await expectLater(
        sync.readManifest(manifest),
        _failsWith(SourceErrorKind.cancelled),
      );
      expect(requests, ['GET', 'PUT']);
    },
  );

  test(
    'sync manifest GET revalidates only a strong stored representation',
    () async {
      const name = 'manjian-progress-00000000-0000-4000-8000-000000000001.json';
      const path = '/dav/Manjian Sync/$name';
      var payload = [1, 2, 3];
      String? etag = '"one"';
      var present = true;
      final validators = <String?>[];
      final source = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(Uri.decodeComponent(request.uri.path), path);
        final validator = request.headers.value(HttpHeaders.ifNoneMatchHeader);
        validators.add(validator);
        final response = request.response;
        if (!present) {
          response.statusCode = HttpStatus.notFound;
        } else {
          if (etag case final tag?) {
            response.headers.set(HttpHeaders.etagHeader, tag);
          }
          if (etag != null && validator == etag) {
            response.statusCode = HttpStatus.notModified;
          } else {
            response.add(payload);
          }
        }
        await response.close();
      });
      final sync = source.syncStorage(WebDavStorageSource.root);
      expect(await sync.readManifest(name), payload);
      final unchanged = (await sync.readManifest(name))!;
      expect(unchanged, payload);
      unchanged[0] = 9;
      expect(await sync.readManifest(name), payload);
      payload = [4, 5, 6];
      etag = '"two"';
      expect(await sync.readManifest(name), payload);
      present = false;
      expect(await sync.readManifest(name), isNull);
      present = true;
      etag = 'W/"three"';
      expect(await sync.readManifest(name), payload);
      payload = [7, 8, 9];
      expect(await sync.readManifest(name), payload);
      expect(validators, [
        null,
        '"one"',
        '"one"',
        '"one"',
        '"two"',
        null,
        null,
      ]);
    },
  );

  test('canonicalizes secure endpoints without embedding credentials', () {
    expect(
      WebDavStorageSource.parseEndpoint(' https://DAV.example/书库%20%25 '),
      Uri.parse('https://dav.example/%E4%B9%A6%E5%BA%93%20%25/'),
    );
    expect(
      WebDavStorageSource.parseEndpoint('https://dav.example').toString(),
      'https://dav.example/',
    );
    for (final bad in [
      'http://dav.example/dav/',
      'https://someone:secret@dav.example/dav/',
      'https://@dav.example/dav/',
      'https://dav.example/dav/?token=secret',
      'https://dav.example/dav/#fragment',
      'https://dav.example/dav/encoded%2Fseparator',
    ]) {
      expect(
        () => WebDavStorageSource.parseEndpoint(bad),
        throwsFormatException,
      );
    }
  });

  test(
    'lists and stats DAV resources across pages and reads encoded files',
    () async {
      final calls = <String>[];
      final directory = '/dav/${Uri.encodeComponent('漫画 %')}/';
      final filename = Uri.encodeComponent('第 1% #?.cbz');
      final file = '$directory$filename';
      const entryName = '第 1% #?.cbz';
      final fixture = await _fixture((request) async {
        calls.add('${request.method} ${request.uri}');
        expect(request.headers.value(HttpHeaders.authorizationHeader), _auth);
        final response = request.response;
        if (request.method == 'GET') {
          expect(request.uri.path, file);
          expect(request.headers.value(HttpHeaders.rangeHeader), 'bytes=1-3');
          expect(
            request.headers.value(HttpHeaders.ifMatchHeader),
            '"revision1"',
          );
          response
            ..statusCode = 206
            ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 1-3/4')
            ..headers.set(HttpHeaders.etagHeader, '"revision1"')
            ..add([2, 3, 4]);
          await response.close();
          return;
        }
        expect(request.method, 'PROPFIND');
        expect(
          await utf8.decoder.bind(request).join(),
          contains('resourcetype'),
        );
        if (request.uri.path == '/dav/') {
          expect(request.headers.value('depth'), '1');
          if (!request.uri.hasQuery) {
            response.headers.set('Link', '<?page=2>; rel="next"');
            await _xml(
              request,
              '${_row('/dav/', directory: true)}'
              '${_row(directory, directory: true)}'
              '${_row('$directory$filename')}' // Too deep for Depth: 1.
              '${_row('/dav-other/outside.cbz')}'
              '${_row('https://other.example/dav/outside.cbz')}'
              '${_row('/dav/bad%2Fname.cbz')}',
            );
          } else {
            expect(request.uri.query, 'page=2');
            await _xml(request, _row('/dav/another.cbz'));
          }
        } else if (request.uri.path == directory) {
          expect(request.headers.value('depth'), '1');
          await _xml(
            request,
            '${_row(directory, directory: true)}${_row(filename)}',
          );
        } else {
          expect(request.headers.value('depth'), '0');
          expect(request.uri.path, file);
          final absolute = 'http://${request.headers.value('host')}$file';
          await _xml(request, _row(absolute));
        }
      });
      final root = await fixture.list(WebDavStorageSource.root);
      expect(root.map((entry) => entry.name), ['漫画 %', 'another.cbz']);
      expect(root.first.kind, SourceEntryKind.directory);
      final children = await fixture.list(root.first.locator);
      final book = children.single;
      expect(book.name, entryName);
      expect(book.path, '/漫画 %/$entryName');
      expect(book.size, 4);
      expect(book.revision, '"revision1"');
      expect(book.modifiedAt, DateTime.utc(2025, 5, 3, 12));
      final stat = await fixture.stat(book.locator);
      expect(stat.size, book.size);
      expect(stat.revision, book.revision);
      expect(stat.name, entryName);
      expect(stat.path, book.path);
      final data = await fixture.openRandomAccess(book.locator);
      addTearDown(data.close);
      expect(await data.length(), 4);
      expect(await data.read(4, 1), isEmpty);
      expect(await data.read(1, 9), [2, 3, 4]);
      expect(calls.where((call) => call.startsWith('GET')), ['GET $file']);
    },
  );

  test('rejects ignored, invalid, truncated, and changed ranges', () async {
    var status = 200;
    var contentRange = 'bytes 1-2/4';
    var body = [2, 3];
    var etag = '"revision1"';
    final fixture = await _fixture((request) async {
      if (request.method == 'PROPFIND') {
        await _xml(request, _row('/dav/book.cbz'));
        return;
      }
      final response = request.response
        ..statusCode = status
        ..headers.set(HttpHeaders.contentRangeHeader, contentRange)
        ..headers.set(HttpHeaders.etagHeader, etag);
      if (status == 200) {
        response.contentLength = 4;
        response.add([1, 2, 3, 4]);
      } else {
        response.add(body);
      }
      await response.close();
    });
    final data = await fixture.openRandomAccess(
      SourceLocator('webdav:/book.cbz'),
    );
    addTearDown(data.close);
    await expectLater(
      data.read(1, 2),
      _failsWith(SourceErrorKind.rangeUnsupported),
    );
    status = 206;
    contentRange = 'bytes 0-1/4';
    await expectLater(data.read(1, 2), _failsWith(SourceErrorKind.protocol));
    contentRange = 'bytes 1-2/4';
    body = [2];
    await expectLater(data.read(1, 2), _failsWith(SourceErrorKind.integrity));
    body = [2, 3];
    etag = '"other-revision"';
    await expectLater(data.read(1, 2), _failsWith(SourceErrorKind.integrity));
  });

  test(
    'refuses outside-root redirects and redacts unauthorized responses',
    () async {
      var calls = 0;
      final fixture = await _fixture((request) async {
        calls++;
        switch (request.uri.path) {
          case '/dav/':
            request.response
              ..statusCode = 302
              ..headers.set(HttpHeaders.locationHeader, '/other/path');
          case '/dav/private/':
            request.response
              ..statusCode = 401
              ..write('Sensitive provider diagnostic: user / password');
          default:
            fail('WebDAV client followed a redirect outside its root');
        }
        await request.response.close();
      });
      await expectLater(
        fixture.list(WebDavStorageSource.root),
        _failsWith(SourceErrorKind.protocol),
      );
      await expectLater(
        fixture.stat(SourceLocator('webdav:/private/')),
        throwsA(
          isA<SourceException>()
              .having(
                (error) => error.kind,
                'kind',
                SourceErrorKind.unauthorized,
              )
              .having(
                (error) => error.toString(),
                'diagnostic',
                isNot(contains('password')),
              ),
        ),
      );
      expect(calls, 2);
    },
  );

  test(
    'cancels pending requests for the caller and the source session',
    () async {
      final accepted = StreamController<void>();
      final arrivals = StreamIterator(accepted.stream);
      final release = Completer<void>();
      final source = await _fixture((request) async {
        accepted.add(null);
        await release.future;
        await _xml(request, _row('/dav/', directory: true));
      });
      addTearDown(() {
        release.complete();
        unawaited(accepted.close());
        return arrivals.cancel();
      });

      final caller = CancellationController();
      final first = source.list(
        WebDavStorageSource.root,
        cancellation: caller.token,
      );
      final firstCheck = expectLater(
        first,
        _failsWith(SourceErrorKind.cancelled),
      );
      expect(await arrivals.moveNext(), isTrue);
      caller.cancel();
      await firstCheck;

      final second = source.list(WebDavStorageSource.root);
      final secondCheck = expectLater(
        second,
        _failsWith(SourceErrorKind.cancelled),
      );
      expect(await arrivals.moveNext(), isTrue);
      source.session.revoke();
      await secondCheck;
    },
  );
}

const _username = 'someone@example.com';
const _password = 'fixture-password';
final _auth = 'Basic ${base64.encode(utf8.encode('$_username:$_password'))}';

Future<WebDavStorageSource> _fixture(
  Future<void> Function(HttpRequest) serve, {
  bool nutstore = false,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(serve);
  addTearDown(() => server.close(force: true));
  final localEndpoint = Uri.parse('http://127.0.0.1:${server.port}/dav');
  WebDavStorageSource open() => WebDavStorageSource(
    id: const SourceId('dav-fixture'),
    displayName: 'Fixture WebDAV',
    endpoint: nutstore ? WebDavStorageSource.nutstoreEndpoint : localEndpoint,
    username: _username,
    password: _password,
    allowInsecureLoopback: !nutstore,
  );
  final WebDavStorageSource source;
  if (nutstore) {
    final client = HttpClient();
    source = HttpOverrides.runZoned(
      open,
      createHttpClient: (_) => _LoopbackDavClient(client, localEndpoint),
    );
  } else {
    source = open();
  }
  addTearDown(source.dispose);
  return source;
}

// Keep the Nutstore hostname inside the source while serving its HTTP requests
// locally, without contacting the provider or relying on system DNS.
final class _LoopbackDavClient implements HttpClient {
  _LoopbackDavClient(this.client, this.endpoint);

  final HttpClient client;
  final Uri endpoint;

  @override
  set autoUncompress(bool value) => client.autoUncompress = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => client.openUrl(
    method,
    url.replace(
      scheme: endpoint.scheme,
      host: endpoint.host,
      port: endpoint.port,
    ),
  );

  @override
  void close({bool force = false}) => client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _xml(HttpRequest request, String rows) async {
  request.response
    ..statusCode = 207
    ..headers.contentType = ContentType('application', 'xml', charset: 'utf-8')
    ..write('<d:multistatus xmlns:d="DAV:" xmlns="DAV:">$rows</d:multistatus>');
  await request.response.close();
}

String _row(String href, {bool directory = false}) =>
    '''
<response>
  <d:href>$href</d:href>
  <propstat>
    <prop>
      <resourcetype>${directory ? '<d:collection/>' : ''}</resourcetype>
      ${directory ? '' : '<getcontentlength>4</getcontentlength>'}
      <getlastmodified>Sat, 03 May 2025 12:00:00 GMT</getlastmodified>
      <getetag>"revision1"</getetag>
      <getcontentlength xmlns="urn:other">99</getcontentlength>
    </prop>
    <status>HTTP/1.1 200 OK</status>
  </propstat>
  <propstat>
    <prop><getcontentlength>99</getcontentlength></prop>
    <status>HTTP/1.1 404 Not Found</status>
  </propstat>
</response>
''';

Matcher _failsWith(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((error) => error.kind, 'kind', kind));
