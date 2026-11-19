import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CbzDocument;
import 'package:comicnotes_source_115/comicnotes_source_115.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

final _file = Pan115Locator.file('820154327934792423');
const _name = '卷 03+あ%#.CBZ';
const _access = 'access-fixture';
const _refresh = 'refresh-fixture';

void main() {
  test(
    'verifies a stable provider UID and probes root with the same token',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      expect(await fixture.api.verifyAccessToken(_access), (
        accountId: '734',
        displayName: '同名账号',
      ));
      expect(fixture.requests.map((r) => r.uri.path), [
        '/open/user/info',
        '/open/ufile/files',
      ]);
      expect(fixture.requests.last.uri.queryParameters['cid'], '0');
      expect(fixture.requests.last.uri.queryParameters['limit'], '200');
      expect(
        fixture.requests.every(
          (r) => r.headers.one('authorization') == 'Bearer $_access',
        ),
        isTrue,
      );

      fixture.fileError = 403;
      await expectLater(
        fixture.api.verifyAccessToken(_access),
        throwsA(
          isA<AccountException>().having(
            (e) => e.problem,
            'problem',
            AccountProblem.denied,
          ),
        ),
      );
      expect(fixture.refreshes, 0);
    },
  );

  test(
    'root verification and stat use the same page size as browsing',
    () async {
      final fixture = _Fixture()
        ..rootPage = {
          'state': true,
          'count': 2,
          'offset': 0,
          'cid': 0,
          'limit': '20',
          'data': [
            {'fid': '10', 'pid': '0', 'fc': '0', 'fn': '第一目录'},
            {'fid': '11', 'pid': '0', 'fc': '0', 'fn': '第二目录'},
          ],
        };
      addTearDown(fixture.session.revoke);
      expect((await fixture.api.verifyAccessToken(_access)).accountId, '734');
      expect(
        (await fixture.source.stat(Pan115Locator.root)).kind,
        SourceEntryKind.directory,
      );
      expect(await fixture.source.list(Pan115Locator.root), hasLength(2));
      expect(
        fixture.requests
            .where((r) => r.uri.path == '/open/ufile/files')
            .map((r) => r.uri.queryParameters['limit']),
        ['200', '200', '200'],
      );
    },
  );

  test(
    'identifies invalid page fields without exposing their values',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      for (final (field, value, detail) in [
        ('count', -1, '目录总数无效'),
        ('offset', 1, '分页偏移不匹配'),
        ('cid', 99999, '返回的目录不匹配'),
        ('data', 'unexpected response', '目录条目不是列表'),
        ('data', List<Object?>.filled(201, null), '返回条数超出分页上限'),
      ]) {
        fixture.rootPage = {
          'state': true,
          'count': 0,
          'offset': 0,
          'cid': 0,
          'data': [],
          field: value,
        };
        await expectLater(
          fixture.api.verifyAccessToken(_access),
          throwsA(
            isA<Pan115VerificationException>()
                .having(
                  (error) => error.step,
                  'step',
                  Pan115VerificationStep.rootDirectory,
                )
                .having((error) => error.detail, 'detail', detail),
          ),
        );
      }
    },
  );

  test('verifies an account with a stable UID and no display name', () async {
    final fixture = _Fixture()
      ..userError = {
        'state': true,
        'data': {'user_id': '734'},
      };
    addTearDown(fixture.session.revoke);
    expect(await fixture.api.verifyAccessToken(_access), (
      accountId: '734',
      displayName: '115 账号 734',
    ));
  });

  test(
    'verification identifies the endpoint without exposing reply text',
    () async {
      final fixture = _Fixture()
        ..userError = {
          'state': false,
          'code': 424242,
          'message': 'untrusted private provider reply',
        };
      addTearDown(fixture.session.revoke);
      await expectLater(
        fixture.api.verifyAccessToken(_access),
        throwsA(
          isA<Pan115VerificationException>()
              .having(
                (error) => error.problem,
                'problem',
                AccountProblem.protocol,
              )
              .having(
                (error) => error.step,
                'step',
                Pan115VerificationStep.identity,
              )
              .having((error) => error.detail, 'detail', '115 错误码 424242'),
        ),
      );
      expect(fixture.requests.map((request) => request.uri.path), [
        '/open/user/info',
      ]);

      fixture
        ..userError = null
        ..fileError = 422;
      await expectLater(
        fixture.api.verifyAccessToken(_access),
        throwsA(
          isA<Pan115VerificationException>()
              .having(
                (error) => error.problem,
                'problem',
                AccountProblem.protocol,
              )
              .having(
                (error) => error.step,
                'step',
                Pan115VerificationStep.rootDirectory,
              )
              .having((error) => error.detail, 'detail', 'HTTP 422'),
        ),
      );
    },
  );

  test(
    'recognizes both rate-limit envelopes during account verification',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      for (final fields in [
        {'code': 770004, 'message': 'access limit'},
        {'code': 'access limit', 'message': 770004},
      ]) {
        fixture.userError = {'state': false, ...fields};
        await expectLater(
          fixture.api.verifyAccessToken(_access),
          throwsA(
            isA<AccountException>().having(
              (error) => error.problem,
              'problem',
              AccountProblem.unavailable,
            ),
          ),
        );
      }
      expect(fixture.refreshes, 0);
    },
  );

  test(
    'directory pages preserve opaque IDs and names and reject partial scans',
    () async {
      final fixture = _Fixture()..paged = true;
      addTearDown(fixture.session.revoke);
      final directory = Pan115Locator.directory('18');
      final entries = await fixture.source.list(directory);
      expect(entries.map((item) => item.name), [_name, _name]);
      expect(entries.map((item) => item.locator.value), [
        _file.value,
        '115:file/987',
      ]);
      expect(entries.last.path, '/新 ＋ 目录/$_name');
      expect(fixture.requests.map((r) => r.uri.queryParameters['offset']), [
        '0',
        '1',
      ]);
      fixture.emptySecondPage = true;
      await expectLater(
        fixture.source.list(directory),
        _fails(SourceErrorKind.unavailable),
      );

      final cancellation = CancellationController();
      fixture.beforeSecondPage = cancellation.cancel;
      await expectLater(
        fixture.source.list(directory, cancellation: cancellation.token),
        _fails(SourceErrorKind.cancelled),
      );
    },
  );

  test(
    'locates a moved and renamed file by file ID without browsing old paths',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      final old = await fixture.source.stat(_file);
      fixture
        ..fileName = '改名 !＋.CBZ'
        ..directoryId = '23';
      final current = await fixture.source.stat(_file);
      expect(current.locator, old.locator);
      expect(current.revision, old.revision);
      expect(current.path, '/新 ＋ 目录/改名 !＋.CBZ');
      expect(fixture.requests.map((r) => r.uri.queryParameters), [
        {'file_id': Pan115Locator.fileId(_file)},
        {'file_id': Pan115Locator.fileId(_file)},
      ]);
      expect(Pan115Locator.fileId(SourceLocator('115:file/012')), isNull);
      expect(Pan115Locator.fileId(Pan115Locator.directory('1')), isNull);
    },
  );

  test(
    'browse and companion callers share active parent pagination only',
    () async {
      final fixture = _Fixture()..paged = true;
      addTearDown(fixture.session.revoke);
      final gate = fixture.directoryGate = Completer<void>();
      final directory = Pan115Locator.directory('18');
      final companion = fixture.source.siblingWithSuffix(
        _file,
        '.mangatag.json',
      );
      await fixture.directoryStarted.future;
      final cancellation = CancellationController();
      final rejected = expectLater(
        fixture.source.list(directory, cancellation: cancellation.token),
        _fails(SourceErrorKind.cancelled),
      );
      final browsing = fixture.source.list(directory);
      await Future<void>.delayed(Duration.zero);
      final firstPageRequests = fixture.requests
          .where((request) => request.uri.path == '/open/ufile/files')
          .toList();
      cancellation.cancel();
      await rejected;
      final survivingRequests = firstPageRequests
          .where((request) => !request.aborted)
          .length;
      gate.complete();
      expect((await browsing).map((item) => item.name), [_name, _name]);
      expect(await companion, isNull);
      expect(firstPageRequests, hasLength(1));
      expect(survivingRequests, 1);
      expect(
        fixture.requests
            .where((request) => request.uri.path == '/open/ufile/files')
            .map((request) => request.uri.queryParameters['offset']),
        ['0', '1'],
        reason: 'Three callers consume one complete two-page scan',
      );
      fixture.fileName = '更新后的文件.cbz';
      final fresh = await fixture.source.list(directory);
      expect(fresh.map((item) => item.name), everyElement(fixture.fileName));
      expect(
        fixture.requests.where(
          (request) => request.uri.path == '/open/ufile/files',
        ),
        hasLength(4),
        reason: 'A later companion/version check must read the parent again',
      );
    },
  );

  test('last directory waiter cancels IO and a retry starts fresh', () async {
    final fixture = _Fixture();
    addTearDown(fixture.session.revoke);
    final gate = fixture.directoryGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final directory = Pan115Locator.directory('18');
    final cancellation = CancellationController();
    final rejected = expectLater(
      fixture.source.list(directory, cancellation: cancellation.token),
      _fails(SourceErrorKind.cancelled),
    );
    await fixture.directoryStarted.future;
    final request = fixture.requests.single;
    cancellation.cancel();
    await rejected;
    expect(request.aborted, isTrue);
    fixture.directoryGate = null;
    expect(await fixture.source.list(directory), isEmpty);
    expect(fixture.requests, hasLength(2));
    gate.complete();
  });

  test(
    'parallel open and companion lookup share only in-flight metadata',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      final gate = fixture.metadataGate = Completer<void>();
      final cancel = CancellationController();
      final cancelled = expectLater(
        fixture.source.stat(_file, cancellation: cancel.token),
        _fails(SourceErrorKind.cancelled),
      );
      final opening = fixture.source.openRandomAccess(_file);
      final companion = fixture.source.siblingWithSuffix(
        _file,
        '.mangatag.json',
      );
      await fixture.metadataStarted.future;
      await Future<void>.delayed(Duration.zero);
      final request = fixture.requests.single;
      cancel.cancel();
      await cancelled;
      expect(request.aborted, isFalse);
      gate.complete();
      final input = await opening;
      addTearDown(input.close);
      expect(await companion, isNull);
      expect(fixture.metadataCalls, 1);
      expect(fixture.links, 0);
      fixture.content[0] = 201;
      await expectLater(
        (input as VersionedRandomAccessDataSource).contentRevision(),
        _fails(SourceErrorKind.integrity),
      );
      expect(fixture.metadataCalls, 2);
    },
  );

  test('initial SHA1 uses fresh metadata without acquiring a link', () async {
    final fixture = _Fixture();
    addTearDown(fixture.session.revoke);
    final first = await fixture.source.openRandomAccess(_file);
    addTearDown(first.close);
    final initial = first as InitialSourceRevision;
    final revision = await initial.initialContentRevision();
    expect(revision, 'sha1:${fixture.hash}:${fixture.content.length}');
    expect(await initial.initialContentRevision(), revision);
    expect(fixture.metadataCalls, 1);
    expect(fixture.links, 0);
    expect(await Future.wait([first.read(1, 2), first.read(4, 2)]), [
      fixture.content.sublist(1, 3),
      fixture.content.sublist(4, 6),
    ]);
    expect(fixture.links, 1);
    expect(fixture.metadataCalls, 1);
    await first.close();
    await expectLater(
      initial.initialContentRevision(),
      _fails(SourceErrorKind.cancelled),
    );

    fixture.content[0] = 201;
    final second = await fixture.source.openRandomAccess(_file);
    addTearDown(second.close);
    expect(
      await (second as InitialSourceRevision).initialContentRevision(),
      isNot(revision),
    );
    expect(fixture.metadataCalls, 2);
    expect(fixture.links, 1);
    fixture.session.revoke();
    await expectLater(
      second.initialContentRevision(),
      _fails(SourceErrorKind.cancelled),
    );
  });

  test(
    'warm disk hits require fresh SHA1 but no download link or Range',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        '115-range-cache-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      Future<CachedRandomAccessDataSource> open() async {
        final input = CachedRandomAccessDataSource(
          await fixture.source.openRandomAccess(_file),
          blockSize: 4,
          maxCachedBytes: 16,
          persistentCache: PersistentRangeCache(directory),
        );
        addTearDown(input.close);
        return input;
      }

      final first = await open();
      expect(await first.read(0, 8), fixture.content.sublist(0, 8));
      await first.close();
      expect(fixture.metadataCalls, 1);
      expect(fixture.links, 1);
      expect(fixture.transferred, 8);

      final second = await open();
      expect(await second.read(0, 8), fixture.content.sublist(0, 8));
      expect(second.persistentHitBytes, 8);
      expect(second.upstreamReadRequests, 0);
      expect(fixture.metadataCalls, 2);
      expect(fixture.links, 1);
      expect(fixture.transferred, 8);
      await second.close();

      fixture.content[0] = 201;
      final changed = await open();
      expect(await changed.read(0, 8), fixture.content.sublist(0, 8));
      expect(changed.persistentHitBytes, 0);
      expect(fixture.metadataCalls, 3);
      expect(fixture.links, 2);
      expect(fixture.transferred, 16);
    },
  );

  test('closing a reader cancels its first lazy link acquisition', () async {
    final fixture = _Fixture();
    addTearDown(fixture.session.revoke);
    final gate = fixture.linkGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final input = await fixture.source.openRandomAccess(_file);
    addTearDown(input.close);
    final pending = expectLater(
      input.read(0, 2),
      _fails(SourceErrorKind.cancelled),
    );
    await fixture.linkStarted.future;
    final request = fixture.requests.last;
    await input.close();
    await pending;
    expect(request.aborted, isTrue);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(fixture.transferred, 0);
    expect(fixture.links, 1);
  });

  test(
    'last metadata waiter cancels IO and a later caller starts fresh',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      final gate = fixture.metadataGate = Completer<void>();
      final first = CancellationController();
      final second = CancellationController();
      final checks = [
        expectLater(
          fixture.source.stat(_file, cancellation: first.token),
          _fails(SourceErrorKind.cancelled),
        ),
        expectLater(
          fixture.source.stat(_file, cancellation: second.token),
          _fails(SourceErrorKind.cancelled),
        ),
      ];
      await fixture.metadataStarted.future;
      await Future<void>.delayed(Duration.zero);
      final request = fixture.requests.single;
      first.cancel();
      second.cancel();
      await Future.wait(checks);
      expect(request.aborted, isTrue);
      fixture.metadataGate = null;
      expect((await fixture.source.stat(_file)).size, fixture.content.length);
      expect(fixture.metadataCalls, 2);
      gate.complete();
    },
  );

  test('failed shared metadata is not retained', () async {
    final fixture = _Fixture()..fileError = 503;
    addTearDown(fixture.session.revoke);
    await Future.wait([
      expectLater(
        fixture.source.stat(_file),
        _fails(SourceErrorKind.unavailable),
      ),
      expectLater(
        fixture.source.openRandomAccess(_file),
        _fails(SourceErrorKind.unavailable),
      ),
    ]);
    expect(fixture.requests, hasLength(1));
    fixture.fileError = null;
    expect((await fixture.source.stat(_file)).size, fixture.content.length);
    expect(fixture.requests, hasLength(2));
  });

  test(
    'opens an actual CBZ and reads nonconsecutive pages over ranges',
    () async {
      final archive = Archive();
      final random = Random(115);
      final pages = [
        for (var index = 0; index < 9; index++)
          Uint8List.fromList(List.generate(90000, (_) => random.nextInt(256))),
      ];
      for (var index = 0; index < pages.length; index++) {
        archive.addFile(
          ArchiveFile('p$index.png', pages[index].length, pages[index]),
        );
      }
      final fixture = _Fixture(
        Uint8List.fromList(ZipEncoder().encode(archive)),
      );
      addTearDown(fixture.session.revoke);
      final input = CachedRandomAccessDataSource(
        await fixture.source.openRandomAccess(_file),
        blockSize: 4096,
        maxCachedBytes: 65536,
      );
      final document = await CbzDocument.openSource(
        input,
        id: DocumentId('pan115-fixture'),
      );
      addTearDown(document.close);
      expect(document.pageCount, 9);
      for (final index in [0, 4, 8]) {
        expect(await document.readPage(index), pages[index]);
      }
      expect(fixture.transferred, lessThan(fixture.content.length));
      final bodyRequests = fixture.requests.where(
        (r) => r.uri.host != 'proapi.115.com',
      );
      expect(bodyRequests, isNotEmpty);
      final linkAgent = fixture.requests
          .firstWhere((r) => r.uri.path.endsWith('/downurl'))
          .headers
          .one('user-agent');
      for (final request in bodyRequests) {
        expect(request.headers.one('range'), isNotNull);
        expect(request.headers.one('user-agent'), linkAgent);
        expect(request.headers.one('authorization'), isNull);
        expect(request.headers.one('cookie'), isNull);
      }
    },
  );

  test(
    'renews an expired link only after confirming the original file version',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      final input = await fixture.source.openRandomAccess(_file);
      addTearDown(input.close);
      fixture.expired = true;
      expect(await input.read(2, 2), fixture.content.sublist(2, 4));
      expect(fixture.links, 2);
      expect(fixture.metadataCalls, 2);
      fixture
        ..expired = true
        ..content[0] = 201;
      await expectLater(input.read(4, 2), _fails(SourceErrorKind.integrity));
      expect(fixture.links, 2);
    },
  );

  test('concurrent range reads share one link renewal', () async {
    final fixture = _Fixture();
    addTearDown(fixture.session.revoke);
    final input = await fixture.source.openRandomAccess(_file);
    addTearDown(input.close);
    final cancel = CancellationController();
    final gate = Completer<void>();
    fixture
      ..expiredSignature = '1'
      ..metadataGate = gate;
    final first = (input as CancellableRandomAccessDataSource).readCancellable(
      1,
      2,
      cancellation: cancel.token,
    );
    final cancelled = expectLater(first, _fails(SourceErrorKind.cancelled));
    final second = input.read(4, 2);
    await fixture.twoExpiredReads.future;
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    gate.complete();
    await cancelled;
    expect(await second, fixture.content.sublist(4, 6));
    expect(fixture.metadataCalls, 2);
    expect(fixture.links, 2);
  });

  test(
    'cancelling download during link renewal stops owned metadata IO',
    () async {
      final fixture = _Fixture()..expired = true;
      addTearDown(fixture.session.revoke);
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final cancellation = CancellationController();
      final stream = StreamIterator(
        fixture.source.openDownload(_file, cancellation: cancellation.token),
      );
      addTearDown(stream.cancel);
      final cancelled = expectLater(
        stream.moveNext(),
        _fails(SourceErrorKind.cancelled),
      );
      await fixture.metadataStarted.future;
      // The initial stat is already dispatched; hold only renewal metadata.
      fixture.metadataGate = gate;
      await Future<void>.delayed(Duration.zero);
      expect(fixture.metadataCalls, 2);
      final renewal = fixture.requests.last;
      expect(renewal.uri.path, '/open/folder/get_info');
      cancellation.cancel();
      await cancelled;
      await Future<void>.delayed(Duration.zero);
      expect(renewal.aborted, isTrue);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(fixture.links, 1);
      expect(fixture.transferred, 0);
    },
  );

  test(
    'Range rejects full, wrong-range and short responses; explicit download hashes bytes',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.session.revoke);
      final input = await fixture.source.openRandomAccess(_file);
      addTearDown(input.close);
      fixture.rangeMode = 'full';
      await expectLater(
        input.read(1, 2),
        _fails(SourceErrorKind.rangeUnsupported),
      );
      expect(fixture.transferred, 0);
      fixture.rangeMode = 'bounds';
      await expectLater(input.read(1, 2), _fails(SourceErrorKind.protocol));
      fixture.rangeMode = 'short';
      await expectLater(input.read(1, 2), _fails(SourceErrorKind.integrity));
      fixture.rangeMode = 'changed-size';
      await expectLater(input.read(1, 2), _fails(SourceErrorKind.integrity));
      expect(
        (await fixture.source.openDownload(_file).toList()).expand(
          (bytes) => bytes,
        ),
        fixture.content,
      );
      fixture.corruptDownload = true;
      await expectLater(
        fixture.source.openDownload(_file).drain<void>(),
        _fails(SourceErrorKind.integrity),
      );
    },
  );

  test(
    'concurrent API rejections share rotation and persist both tokens',
    () async {
      final fixture = _Fixture()..rejectOldAccess = true;
      addTearDown(fixture.session.revoke);
      final first = fixture.source.stat(_file);
      final second = fixture.source.list(Pan115Locator.root);
      await Future.wait([first, second]);
      expect(fixture.refreshes, 1);
      expect(fixture.refreshPending, isFalse);
      expect(fixture.repairs, 0);
      final bundle = fixture.saved.single;
      expect(bundle.accessToken, 'access-2');
      expect(bundle.refreshToken, 'refresh-2');
      expect(bundle.accountId, '734');
      expect(bundle.authProfileId, pan115OpenListAuthProfileId);
      expect(
        bundle.expiresAt!.difference(bundle.receivedAt),
        const Duration(hours: 1),
      );
      expect(bundle.revision, 2);
    },
  );

  test('revoking during rotation discards a late result', () async {
    final fixture = _Fixture()
      ..rejectOldAccess = true
      ..refreshGate = Completer<void>();
    addTearDown(fixture.session.revoke);
    final stat = fixture.source.stat(_file);
    final pending = expectLater(stat, _fails(SourceErrorKind.cancelled));
    await fixture.refreshStarted.future;
    final markedBeforeDispatch = fixture.refreshPending;
    fixture.session.revoke();
    fixture.refreshGate!.complete();
    await pending;
    expect(markedBeforeDispatch, isTrue);
    expect(fixture.saved, isEmpty);
    expect(fixture.repairs, 0);
  });

  test(
    'a lost response after dispatch never replays the refresh token',
    () async {
      final fixture = _Fixture()
        ..rejectOldAccess = true
        ..refreshResponseLost = true;
      addTearDown(fixture.session.revoke);
      await expectLater(
        fixture.source.stat(_file),
        _fails(SourceErrorKind.unauthorized),
      );
      fixture.now = fixture.now.add(const Duration(minutes: 1));
      await expectLater(
        fixture.source.stat(_file),
        _fails(SourceErrorKind.unauthorized),
      );
      expect(fixture.refreshes, 1);
      expect(fixture.refreshPending, isTrue);
      expect(fixture.repairs, 1);
      expect(fixture.saved, isEmpty);
    },
  );

  test(
    'a failure before dispatch leaves the original binding eligible to retry',
    () async {
      final offline = _Fixture()
        ..rejectOldAccess = true
        ..refreshConnectionFailed = true;
      final store = _Fixture()
        ..rejectOldAccess = true
        ..rejectIntentWrite = true;
      for (final (fixture, failure) in [
        (offline, SourceErrorKind.offline),
        (store, SourceErrorKind.unavailable),
      ]) {
        addTearDown(fixture.session.revoke);
        await expectLater(fixture.source.stat(_file), _fails(failure));
        expect(fixture.refreshes, 0);
        expect(fixture.refreshPending, isFalse);
        expect(fixture.repairs, 0);
        fixture
          ..now = fixture.now.add(const Duration(minutes: 1))
          ..refreshConnectionFailed = false
          ..rejectIntentWrite = false;
        await fixture.source.stat(_file);
        expect(fixture.refreshes, 1);
        expect(fixture.saved.single.revision, 2);
      }
    },
  );

  test('an unreadable refresh success requires a new authorization', () async {
    final fixture = _Fixture()
      ..rejectOldAccess = true
      ..malformedRotation = true;
    addTearDown(fixture.session.revoke);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        fixture.source.stat(_file),
        _fails(SourceErrorKind.unauthorized),
      );
    }
    expect(fixture.refreshes, 1);
    expect(fixture.repairs, 1);
    expect(fixture.saved, isEmpty);
  });

  test(
    'failed rotation writes require repair; temporary limits do not invalidate',
    () async {
      final broken = _Fixture()
        ..rejectOldAccess = true
        ..rejectWrite = true;
      addTearDown(broken.session.revoke);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          broken.source.stat(_file),
          _fails(SourceErrorKind.unauthorized),
        );
      }
      expect(broken.refreshes, 1);
      expect(broken.repairs, 1);

      final limited = _Fixture()
        ..rejectOldAccess = true
        ..refreshError = 40140117;
      addTearDown(limited.session.revoke);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          limited.source.stat(_file),
          _fails(SourceErrorKind.unavailable),
        );
      }
      expect(limited.refreshes, 1);
      expect(limited.repairs, 0);
      expect(limited.refreshPending, isFalse);
      expect(limited.saved.single.revision, 1);
      limited
        ..now = limited.now.add(const Duration(minutes: 1))
        ..refreshError = null;
      await limited.source.stat(_file);
      expect(limited.refreshes, 2);
      expect(limited.saved.last.revision, 2);

      final incomplete = _Fixture()
        ..rejectOldAccess = true
        ..incompleteRotation = true;
      addTearDown(incomplete.session.revoke);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          incomplete.source.stat(_file),
          _fails(SourceErrorKind.unauthorized),
        );
      }
      expect(incomplete.refreshes, 1);
      expect(incomplete.repairs, 1);
      expect(incomplete.saved, isEmpty);
    },
  );
}

Matcher _fails(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind));

final class _Fixture {
  _Fixture([Uint8List? content])
    : content = content ?? Uint8List.fromList(List.generate(100, (i) => i)) {
    api = Pan115Api(
      client: _Client(
        _respond,
        beforeOpen: (uri) {
          if (refreshConnectionFailed && uri.host == 'passportapi.115.com') {
            throw const SocketException('Connection failed');
          }
        },
      ),
      clock: () => now,
    );
    final credentials = Pan115Credentials(
      initial: CredentialBundle(
        accessToken: _access,
        refreshToken: _refresh,
        accountId: '734',
        authProfileId: pan115OpenListAuthProfileId,
        receivedAt: DateTime.utc(2026),
        expiresAt: null,
        revision: 1,
        scope: '',
      ),
      api: api,
      session: session,
      persist: (bundle) async {
        if (rejectWrite) throw StateError('test secure storage failure');
        saved.add(bundle);
        refreshPending = false;
      },
      markRepair: () async {
        if (rejectIntentWrite) throw StateError('test SQLite write failure');
        refreshPending = true;
      },
      onRepairRequired: () => repairs++,
      clock: () => now,
    );
    source = Pan115StorageSource(
      id: SourceId('test-pan-115'),
      displayName: '同名账号',
      api: api,
      credentials: credentials,
      session: session,
    );
  }

  final Uint8List content;
  final session = SourceSession();
  final requests = <_Request>[];
  final saved = <CredentialBundle>[];
  final refreshStarted = Completer<void>();
  final twoExpiredReads = Completer<void>();
  final metadataStarted = Completer<void>();
  final directoryStarted = Completer<void>();
  final linkStarted = Completer<void>();
  late final Pan115Api api;
  late final Pan115StorageSource source;
  var fileName = _name;
  var directoryId = '18';
  var links = 0;
  var metadataCalls = 0;
  var transferred = 0;
  var refreshes = 0;
  var repairs = 0;
  var now = DateTime.utc(2026);
  var refreshPending = false;
  var refreshConnectionFailed = false;
  var refreshResponseLost = false;
  var rejectIntentWrite = false;
  var expired = false;
  var expiredReads = 0;
  var paged = false;
  var emptySecondPage = false;
  var corruptDownload = false;
  var rejectOldAccess = false;
  var rejectWrite = false;
  var incompleteRotation = false;
  var malformedRotation = false;
  var rangeMode = '';
  String? expiredSignature;
  int? fileError;
  int? refreshError;
  Map<String, Object?>? userError;
  Map<String, Object?>? rootPage;
  void Function()? beforeSecondPage;
  Completer<void>? refreshGate;
  Completer<void>? metadataGate;
  Completer<void>? directoryGate;
  Completer<void>? linkGate;

  String get fileId => Pan115Locator.fileId(_file)!;
  String get hash => sha1.convert(content).toString();

  Future<_Response> _respond(_Request request) async {
    requests.add(request);
    final uri = request.uri;
    switch (uri.host) {
      case 'proapi.115.com':
        if (uri.path != '/open/user/info' && fileError != null) {
          return _Response(fileError!);
        }
        if (rejectOldAccess &&
            request.headers.one('authorization') == 'Bearer $_access') {
          return _Response.json({'state': false, 'code': 40140125});
        }
        switch (uri.path) {
          case '/open/user/info':
            return _Response.json(
              userError ??
                  {
                    'state': true,
                    'data': {'user_id': 734, 'user_name': '同名账号'},
                  },
            );
          case '/open/ufile/files':
            if (!directoryStarted.isCompleted) directoryStarted.complete();
            await directoryGate?.future;
            final directory = uri.queryParameters['cid'];
            if ((directory, rootPage) case ('0', final page?)) {
              return _Response.json(page);
            }
            final offset = int.parse(uri.queryParameters['offset']!);
            if (offset == 1) beforeSecondPage?.call();
            return _Response.json({
              'state': true,
              'count': paged ? 2 : 0,
              'offset': offset,
              'cid': directory,
              'data': [
                if (paged && !(offset == 1 && emptySecondPage))
                  {
                    'fid': offset == 0 ? fileId : '987',
                    'pid': directory,
                    'fc': '1',
                    'fn': fileName,
                    'fs': content.length,
                    'sha1': hash,
                    'pc': 'pick-code',
                  },
              ],
              'path': [
                {'cid': 0, 'name': '根目录'},
                if (directory != '0') {'cid': directory, 'name': '新 ＋ 目录'},
              ],
            });
          case '/open/folder/get_info':
            metadataCalls++;
            if (!metadataStarted.isCompleted) metadataStarted.complete();
            await metadataGate?.future;
            return _Response.json({
              'state': true,
              'data': [
                {
                  'file_id': fileId,
                  'file_category': '1',
                  'file_name': fileName,
                  'size_byte': content.length,
                  'sha1': hash,
                  'pick_code': 'pick-code',
                  'utime': '1725290610',
                  'paths': [
                    {'file_id': directoryId, 'file_name': '新 ＋ 目录'},
                    {'file_id': '0', 'file_name': '根目录'},
                  ],
                },
              ],
            });
          case '/open/ufile/downurl':
            expect(request.method, 'POST');
            expect(utf8.decode(request.form), 'pick_code=pick-code');
            links++;
            if (!linkStarted.isCompleted) linkStarted.complete();
            await linkGate?.future;
            return _Response.json({
              'state': true,
              'data': {
                fileId: {
                  'file_size': content.length,
                  'pick_code': 'pick-code',
                  'sha1': hash.toUpperCase(),
                  'url': {'url': 'https://dl.115.test/file?signature=$links'},
                },
              },
            });
        }
      case 'passportapi.115.com':
        refreshes++;
        expect(request.method, 'POST');
        expect(request.uri.path, '/open/refreshToken');
        expect(request.headers.one('authorization'), isNull);
        expect(utf8.decode(request.form), 'refresh_token=$_refresh');
        if (!refreshStarted.isCompleted) refreshStarted.complete();
        await refreshGate?.future;
        if (refreshResponseLost) throw const SocketException('Response lost');
        if (malformedRotation) {
          return _Response(200, data: () => utf8.encode('{"state":1,"data":'));
        }
        return _Response.json(
          refreshError != null
              ? {'state': 0, 'errno': refreshError}
              : {
                  'state': 1,
                  'data': {
                    'access_token': 'access-2',
                    if (!incompleteRotation) 'refresh_token': 'refresh-2',
                    'expires_in': 3600,
                  },
                },
        );
      case 'dl.115.test':
        if (expiredSignature == uri.queryParameters['signature']) {
          if (++expiredReads == 2) twoExpiredReads.complete();
          return _Response(403);
        }
        if (expired) {
          expired = false;
          return _Response(403);
        }
        return _Response(
          302,
          headers: {'location': 'https://cdn.115.test/data'},
        );
      case 'cdn.115.test':
        final range = request.headers.one('range');
        if (range == null || rangeMode == 'full') {
          final bytes = corruptDownload
              ? (Uint8List.fromList(content)..[0] ^= 1)
              : content;
          return _Response(
            200,
            data: () => bytes,
            onRead: (length) => transferred += length,
          );
        }
        final parts = range.substring(6).split('-').map(int.parse).toList();
        final start = parts.first;
        final end = parts.last;
        if (rangeMode == 'changed-size') {
          return _Response(
            416,
            headers: {'content-range': 'bytes */${content.length - 1}'},
          );
        }
        return _Response(
          206,
          headers: {
            'content-range':
                'bytes ${rangeMode == 'bounds' ? start + 1 : start}-$end/${content.length}',
          },
          data: () =>
              content.sublist(start, rangeMode == 'short' ? end : end + 1),
          onRead: (length) => transferred += length,
        );
    }
    fail('Unexpected request: ${uri.host}${uri.path}');
  }
}

final class _Client implements HttpClient {
  _Client(this._respond, {this.beforeOpen});

  final Future<_Response> Function(_Request) _respond;
  final void Function(Uri)? beforeOpen;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    beforeOpen?.call(url);
    return _Request(method, url, _respond);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Request implements HttpClientRequest {
  _Request(this.method, this.uri, this._respond);

  @override
  final String method;
  @override
  final Uri uri;
  final Future<_Response> Function(_Request) _respond;
  final form = <int>[];
  bool aborted = false;

  @override
  final _Headers headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  int contentLength = -1;

  @override
  void add(List<int> data) => form.addAll(data);

  @override
  void abort([Object? exception, StackTrace? stackTrace]) => aborted = true;

  @override
  Future<HttpClientResponse> close() {
    expect(followRedirects, isFalse);
    return _respond(this);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(
    this.statusCode, {
    Map<String, String> headers = const {},
    List<int> Function()? data,
    void Function(int)? onRead,
  }) : headers = _Headers(headers),
       _data = data,
       _onRead = onRead;

  _Response.json(Map<String, Object?> data)
    : this(200, data: () => utf8.encode(jsonEncode(data)));

  @override
  final int statusCode;
  @override
  final _Headers headers;
  final List<int> Function()? _data;
  final void Function(int)? _onRead;

  Stream<List<int>> _stream() async* {
    if (_data case final data?) yield data();
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _stream().listen(
    onData == null
        ? null
        : (bytes) {
            _onRead?.call(bytes.length);
            onData(bytes);
          },
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Headers implements HttpHeaders {
  _Headers([Map<String, String> initial = const {}])
    : _values = initial.map((name, value) => MapEntry(name, [value]));

  final Map<String, List<String>> _values;

  String? one(String name) => this[name]?.single;

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  set contentType(ContentType? value) => set('content-type', value.toString());

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = [value.toString()];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
