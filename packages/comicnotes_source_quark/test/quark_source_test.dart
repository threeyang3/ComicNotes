import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

const _fid = 'opaque/日本%+甲 书';
const _mtime = 1748904000000;
const _cdn = 'dl-pc-zb-cf.pds.quark.cn';
const _url = 'https://$_cdn/object?signature=fixture';
const _originalHost = 'dl-pc-zb.drive.quark.cn';
const _originalUrl = 'https://$_originalHost/signed?signature=fixture';
const _comparisonDownloadHost = 'dl-pc-sz.drive.quark.cn';
const _comparisonDownloadUrl =
    'https://$_comparisonDownloadHost/signed?signature=fixture';
const _previewHost = 'dl-c-zb-u.drive.quark.cn';
const _previewUrl = 'https://$_previewHost/object?signature=fixture';

void main() {
  test(
    'initial digest is fresh per open and reuses the acquired link',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.linkMd5 = md5.convert(fixture.content).toString();
      final first = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(first.close);
      final initial = first as InitialSourceRevision;
      final revision = 'md5:${fixture.linkMd5}';
      expect(
        await Future.wait([
          initial.initialContentRevision(),
          initial.initialContentRevision(),
        ]),
        [revision, revision],
      );
      expect(fixture.linkRequests, 1);
      expect(fixture.downloaded, 0);
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/info')),
        hasLength(1),
      );
      expect(await first.read(1, 2), [1, 2]);
      expect(fixture.linkRequests, 1);
      await first.close();
      await expectLater(
        initial.initialContentRevision(),
        _sourceFailure(SourceErrorKind.cancelled),
      );

      fixture.content[0] = 201;
      fixture.linkMd5 = md5.convert(fixture.content).toString();
      final second = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(second.close);
      final next = second as InitialSourceRevision;
      expect(await next.initialContentRevision(), isNot(revision));
      expect(fixture.linkRequests, 2);
      expect(fixture.downloaded, 2);
      fixture.session.revoke();
      await expectLater(
        next.initialContentRevision(),
        _sourceFailure(SourceErrorKind.cancelled),
      );
    },
  );

  test(
    'mtime or invalid digests never authorize persistent byte reuse',
    () async {
      for (final value in [null, '', 'mtime:$_mtime', 'not-a-digest']) {
        final fixture = _Fixture()..linkMd5 = value;
        addTearDown(fixture.close);
        final input = await fixture.source.openRandomAccess(
          QuarkLocator.file(_fid),
        );
        addTearDown(input.close);
        final initial = input as InitialSourceRevision;
        expect(await initial.initialContentRevision(), isNull);
        expect(await initial.initialContentRevision(), isNull);
        expect(fixture.linkRequests, 1);
        expect(fixture.downloaded, 0);
      }
    },
  );

  test('renewal cannot lose or change a pinned content digest', () async {
    for (final nextDigest in [null, '0' * 32]) {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.linkMd5 = md5.convert(fixture.content).toString();
      final input = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(input.close);
      expect(
        await (input as InitialSourceRevision).initialContentRevision(),
        isNotNull,
      );
      fixture
        ..linkMd5 = nextDigest
        ..downloadReply = (_) =>
            QuarkResponse(statusCode: 403, body: const Stream.empty());
      await expectLater(
        input.read(0, 2),
        _sourceFailure(SourceErrorKind.integrity),
      );
      expect(fixture.linkRequests, 2);
      expect(fixture.downloaded, 0);
    }
  });

  test(
    'PDF preview requires a validator for the rendered representation',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.row['file_name'] = '漫画.pdf';
      fixture.previewReply = () => _json({
        'code': 0,
        'data': {
          'fid': _fid,
          'download_url': _previewUrl,
          'size': fixture.content.length,
          'page_number': 1,
          'md5': md5.convert(fixture.content).toString(),
        },
      });
      final preview = await fixture.source.openPdfPreview(
        QuarkLocator.file(_fid),
      );
      addTearDown(preview.source.close);
      expect(
        await (preview.source as InitialSourceRevision)
            .initialContentRevision(),
        isNull,
      );
      expect(fixture.linkRequests, 0);
      expect(fixture.downloaded, 0);
    },
  );

  test(
    'preserves original FIDs, separates directories and validates locators',
    () {
      final file = QuarkLocator.file(_fid);
      expect(QuarkLocator.fileId(file), _fid);
      expect(QuarkLocator.directoryId(file), isNull);
      expect(QuarkLocator.fileId(SourceLocator('quark:file/%oops')), isNull);
      expect(QuarkLocator.fileId(SourceLocator('quark:file/%41')), isNull);
      expect(QuarkLocator.directoryId(QuarkLocator.root), '0');
      expect(() => QuarkLocator.file('bad\u0000id'), throwsArgumentError);
    },
  );

  test(
    'uses authoritative UID, checks drive and rejects account mismatch',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final verified = await fixture.api.verifyAccount();
      expect(verified.accountId, startsWith('uid-sha256:'));
      expect(verified.displayName, '测试账号');
      expect(fixture.requests.map((r) => r.uri.host), [
        'pan.quark.cn',
        'drive-pc.quark.cn',
      ]);
      expect(fixture.requests.last.uri.queryParameters['_size'], '1');

      final other = _Fixture(
        uid: 'other',
        expectedAccountId: verified.accountId,
      );
      addTearDown(other.close);
      await expectLater(
        other.source.list(QuarkLocator.root),
        throwsA(
          isA<AccountException>().having(
            (e) => e.problem,
            'problem',
            AccountProblem.accountMismatch,
          ),
        ),
      );
      expect(other.requests, hasLength(1));
    },
  );

  test(
    'an OK account envelope still requires a UID and directory access',
    () async {
      final fixture = _Fixture()
        ..accountReply = () => _json({
          'code': 'OK',
          'data': {'uid': 'account-fixture', 'nickname': '测试账号'},
        });
      addTearDown(fixture.close);
      expect((await fixture.api.verifyAccount()).displayName, '测试账号');
      expect(fixture.requests.last.uri.host, 'drive-pc.quark.cn');

      final missingUid = _Fixture()
        ..accountReply = () => _json({
          'code': 'OK',
          'data': {'nickname': '测试账号'},
        });
      addTearDown(missingUid.close);
      await expectLater(
        missingUid.api.verifyAccount(),
        throwsA(
          isA<SourceException>()
              .having((error) => error.kind, 'kind', SourceErrorKind.protocol)
              .having(
                (error) => (error.cause as QuarkAccountDiagnostic).issue,
                'issue',
                QuarkAccountIssue.missingUid,
              )
              .having(
                (error) => (error.cause as QuarkAccountDiagnostic).profileShape,
                'redacted shape',
                'fields:1,nickname:string',
              ),
        ),
      );
      expect(missingUid.requests, hasLength(1));

      final rejected = _Fixture()
        ..accountReply = () => _json({
          'code': 'OK',
          'success': false,
          'data': {'uid': 'account-fixture'},
        });
      addTearDown(rejected.close);
      await expectLater(
        rejected.api.verifyAccount(),
        _sourceFailure(SourceErrorKind.unauthorized),
      );
      expect(rejected.requests, hasLength(1));
    },
  );

  test('a successful envelope with an empty profile is logged out', () async {
    final fixture = _Fixture()
      ..accountReply = () => _json({'success': true, 'code': 'OK', 'data': {}});
    addTearDown(fixture.close);
    await expectLater(
      fixture.api.verifyAccount(),
      throwsA(
        isA<SourceException>()
            .having((error) => error.kind, 'kind', SourceErrorKind.unauthorized)
            .having(
              (error) => (error.cause as QuarkAccountDiagnostic).issue,
              'issue',
              QuarkAccountIssue.emptyProfile,
            ),
      ),
    );
    expect(fixture.requests, hasLength(1));
  });

  test(
    'session verification accepts a signed-in profile without a UID',
    () async {
      final fixture = _Fixture()..pages = [];
      fixture.accountReply = () => _json({
        'success': true,
        'code': 'OK',
        'data': {'nickname': ' 测试账号 ', 'config': <String, Object?>{}},
      });
      addTearDown(fixture.close);
      var profileVerified = false;
      final profile = await fixture.api.verifySession(
        onProfileVerified: () => profileVerified = true,
      );
      expect(profile, (accountId: null, displayName: '测试账号'));
      expect(profileVerified, isTrue);
      expect(fixture.requests.map((request) => request.uri.path), [
        '/account/info',
        '/1/clouddrive/file/sort',
      ]);
      expect(fixture.requests.last.uri.queryParameters['pdir_fid'], '0');
      expect(fixture.requests.last.uri.queryParameters['_size'], '1');

      fixture.sortReply = () => _json({'code': 0, 'data': {}});
      await expectLater(
        fixture.api.verifySession(),
        _sourceFailure(SourceErrorKind.protocol),
      );

      final requestCount = fixture.requests.length;
      fixture.accountReply = () => _json({
        'success': true,
        'data': {'config': <String, Object?>{}},
      });
      await expectLater(
        fixture.api.verifySession(),
        _sourceFailure(SourceErrorKind.protocol),
      );
      expect(fixture.requests.length, requestCount + 1);
    },
  );

  test(
    'local session restore checks the profile before drive operations',
    () async {
      final fixture = _Fixture(requireVerifiedSession: true)
        ..accountReply = () => _json({
          'success': true,
          'data': {'nickname': '测试账号'},
        });
      addTearDown(fixture.close);
      expect(await fixture.source.list(QuarkLocator.root), hasLength(1));
      expect(await fixture.source.list(QuarkLocator.root), hasLength(1));
      expect(fixture.requests.map((request) => request.uri.path), [
        '/account/info',
        '/1/clouddrive/file/sort',
        '/1/clouddrive/file/sort',
        '/1/clouddrive/file/sort',
      ]);

      final loggedOut = _Fixture(requireVerifiedSession: true)
        ..accountReply = () => _json({'success': true, 'data': {}});
      addTearDown(loggedOut.close);
      await expectLater(
        loggedOut.source.list(QuarkLocator.root),
        _sourceFailure(SourceErrorKind.unauthorized),
      );
      expect(loggedOut.requests, hasLength(1));
    },
  );

  test('session verification cannot bypass trusted account binding', () async {
    final first = _Fixture();
    first.accountReply = () => _json({
      'success': true,
      'data': {'uid': first.uid},
    });
    addTearDown(first.close);
    final trusted = await first.api.verifyAccount();
    expect(trusted.displayName, '夸克网盘');
    expect((await first.api.verifySession()).accountId, trusted.accountId);

    final updates = <String>[];
    final other =
        _Fixture(
            uid: 'other',
            expectedAccountId: trusted.accountId,
            onCookieChanged: (snapshot) async => updates.add(snapshot),
          )
          ..accountHeaders = {
            'Set-Cookie': ['auth=other; Path=/; Secure'],
          };
    addTearDown(other.close);
    await expectLater(
      other.api.verifySession(),
      throwsA(
        isA<AccountException>().having(
          (error) => error.problem,
          'problem',
          AccountProblem.accountMismatch,
        ),
      ),
    );
    expect(other.requests, hasLength(1));
    expect(updates, isEmpty);

    other.accountReply = () => _json({
      'success': true,
      'data': {'nickname': '测试账号'},
    }, headers: other.accountHeaders);
    await expectLater(
      other.api.verifySession(),
      _sourceFailure(SourceErrorKind.protocol),
    );
    expect(other.requests, hasLength(2));
    expect(updates, isEmpty);
  });

  test(
    'two accounts with the same FID retain independent identities and sessions',
    () async {
      final a = _Fixture(cookie: 'auth=first', sourceId: 'first');
      final b = _Fixture(cookie: 'auth=second', sourceId: 'second', uid: '2');
      addTearDown(a.close);
      addTearDown(b.close);
      expect(
        (await a.api.verifyAccount()).accountId,
        isNot((await b.api.verifyAccount()).accountId),
      );
      final locator = QuarkLocator.file(_fid);
      final inputA = await a.source.openRandomAccess(locator);
      final inputB = await b.source.openRandomAccess(locator);
      addTearDown(inputA.close);
      addTearDown(inputB.close);
      expect(inputA.identifier, isNot(inputB.identifier));
      expect(a.requests.last.headers['Cookie'], 'auth=first');
      expect(b.requests.last.headers['Cookie'], 'auth=second');
      a.session.revoke();
      expect(a.transport.closed, isTrue);
      await expectLater(
        inputA.read(0, 1),
        _sourceFailure(SourceErrorKind.cancelled),
      );
      expect(await inputB.read(0, 1), [0]);
    },
  );

  test(
    'paginates a directory and stats a renamed or moved FID directly',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final row = fixture.row;
      fixture.pages = [
        [
          for (var index = 0; index < 100; index++)
            _directory('folder-$index', '文件夹 $index'),
        ],
        [row],
      ];
      final files = await fixture.source.list(QuarkLocator.root);
      expect(files, hasLength(101));
      expect(files.first.kind, SourceEntryKind.directory);
      expect(files.last.name, '漫画 日本 & #?.cbz');
      expect(files.last.path, '/漫画 日本 & #?.cbz');
      expect(files.last.size, fixture.content.length);
      expect(files.last.revision, 'mtime:$_mtime');
      expect(fixture.requests.map((r) => r.uri.queryParameters['_page']), [
        '1',
        '2',
      ]);

      fixture.row = {
        ...row,
        'file_name': '重命名.cbz',
        'pdir_fid': 'folder-0',
        'file_path': '/文件夹 0/重命名.cbz',
      };
      final stat = await fixture.source.stat(files.last.locator);
      expect(stat.locator, files.last.locator);
      expect(stat.name, '重命名.cbz');
      expect(stat.path, '/文件夹 0/重命名.cbz');
      final request = fixture.requests.last;
      expect(request.method, 'GET');
      expect(request.uri.path, '/1/clouddrive/file/info');
      expect(request.uri.queryParameters['fid'], _fid);
      expect(request.uri.queryParameters['_fetch_full_path'], '0');
      expect(request.uri.queryParameters['need_profile_tags'], '1');
      expect(fixture.source.knownFiles.single.path, stat.path);

      await expectLater(
        fixture.source.stat(QuarkLocator.file('unlisted-fid')),
        _sourceFailure(SourceErrorKind.protocol),
      );
    },
  );

  test(
    'fallback metadata matches FID in a refreshed known directory',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      await fixture.source.list(QuarkLocator.root);
      fixture.statReply = () => _json({
        'code': 0,
        'data': {'status': 0},
      });
      fixture.pages = [
        [
          {...fixture.row, 'file_name': 'renamed.cbz'},
        ],
      ];
      final locator = QuarkLocator.file(_fid);
      expect((await fixture.source.stat(locator)).name, 'renamed.cbz');
      fixture.pages = [
        [
          {...fixture.row, 'fid': 'other', 'file_name': 'renamed.cbz'},
        ],
      ];
      await expectLater(
        fixture.source.stat(locator),
        _sourceFailure(SourceErrorKind.notFound),
      );
      // The metadata route may be unsupported. Retain the last verified
      // parent across the first miss so recovery can confirm it again.
      fixture.statReply = () => _json({'code': 0, 'data': {}});
      await expectLater(
        fixture.source.stat(locator),
        _sourceFailure(SourceErrorKind.notFound),
      );
    },
  );

  test('search query is encoded and preserves returned FID', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    final entries = await fixture.source.search(' 日本 & 漫画 ');
    expect(fixture.requests.single.uri.queryParameters['q'], '日本 & 漫画');
    expect(entries.single.locator, QuarkLocator.file(_fid));
  });

  test(
    'reports the web original size limit before any content request',
    () async {
      final failures = <QuarkFileDiagnostic>[];
      final fixture = _Fixture(onFileFailure: failures.add);
      addTearDown(fixture.close);
      fixture.linkReply = () => _json({
        'code': 23018,
        'message': 'private response text',
      }, statusCode: 400);

      await expectLater(
        fixture.source.openDownload(QuarkLocator.file(_fid)).drain<void>(),
        throwsA(same(QuarkStorageSource.originalDownloadTooLarge)),
      );
      expect(failures, [
        (
          stage: QuarkFileStage.downloadLink,
          kind: SourceErrorKind.protocol,
          httpStatus: 400,
          providerCode: 23018,
          linkIssue: null,
        ),
      ]);
      expect(fixture.requests.where((r) => r.uri.host == _cdn), isEmpty);

      final withoutDiagnostics = _Fixture()..linkReply = fixture.linkReply;
      addTearDown(withoutDiagnostics.close);
      final reader = await withoutDiagnostics.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(reader.close);
      await expectLater(
        reader.read(0, 8),
        throwsA(same(QuarkStorageSource.originalDownloadTooLarge)),
      );
      expect(
        withoutDiagnostics.requests.where((r) => r.uri.host == _cdn),
        isEmpty,
      );
    },
  );

  for (final (shape, data) in <(String, Object)>[
    (
      'list',
      {
        'list': [
          {'fid': _fid, 'download_url': '', 'downloadUrl': _url},
        ],
      },
    ),
    (
      'FID-keyed',
      {
        _fid: {'url': _url},
      },
    ),
    ('singleton', {'fid': _fid, 'download_url': _url}),
  ]) {
    test('reads a signed link from the $shape response', () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.linkReply = () => _json({'code': 0, 'data': data});
      final source = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(source.close);

      expect(await source.read(11, 3), [11, 12, 13]);
      expect(fixture.requests.last.uri, Uri.parse(_url));
    });
  }

  for (final (shape, data, issue) in <(String, Object, QuarkLinkIssue)>[
    (
      'mismatched FID',
      {
        _fid: {'fid': 'other', 'download_url': _url},
      },
      QuarkLinkIssue.invalidData,
    ),
    (
      'multiple rows',
      {
        'list': [
          {'fid': _fid, 'download_url': _url},
          {'fid': 'other', 'download_url': _url},
        ],
      },
      QuarkLinkIssue.invalidData,
    ),
    ('empty URL', {'downloadUrl': ''}, QuarkLinkIssue.invalidUrl),
    (
      'unsafe target',
      {'url': 'https://example.org/signed'},
      QuarkLinkIssue.rejectedTarget,
    ),
    (
      'comparison-only target on the default route',
      {'url': _comparisonDownloadUrl},
      QuarkLinkIssue.rejectedTarget,
    ),
  ]) {
    test(
      'rejects a signed link with $shape without making a content request',
      () async {
        final failures = <QuarkFileDiagnostic>[];
        final fixture = _Fixture(onFileFailure: failures.add);
        addTearDown(fixture.close);
        fixture.linkReply = () => _json({'code': 0, 'data': data});
        final source = await fixture.source.openRandomAccess(
          QuarkLocator.file(_fid),
        );
        addTearDown(source.close);

        await expectLater(
          source.read(11, 3),
          _sourceFailure(SourceErrorKind.protocol),
        );
        expect(failures.single.stage, QuarkFileStage.downloadLink);
        expect(failures.single.linkIssue, issue);
        expect(fixture.requests.last.uri.path, '/1/clouddrive/file/download');
      },
    );
  }

  test(
    'PDF preview reads a distinct representation and refreshes only its link',
    () async {
      final previewBytes = _previewPdf();
      final samples = <QuarkReadSample>[];
      final sourceSamples = <QuarkReadSample>[];
      final fixture = _Fixture(
        cookies: [
          _cookie('account', 'fixture', '.quark.cn', '/'),
          _cookie('preview', 'fixture', _previewHost, '/'),
          _cookie('unrelatedHost', 'fixture', 'other.quark.cn', '/'),
          _cookie('unrelatedPath', 'fixture', _previewHost, '/private'),
        ],
        onReadSample: sourceSamples.add,
      );
      addTearDown(fixture.close);
      fixture.row = {...fixture.row, 'file_name': '漫画.pdf'};
      var previewRequests = 0;
      fixture.previewReply = () => _pdfPreviewResponse(
        previewBytes.length,
        url: previewRequests++ == 0
            ? _previewUrl
            : 'https://$_previewHost/renewed',
      );
      fixture.downloadReply = (request) =>
          fixture.range(request, payload: previewBytes);
      final locator = QuarkLocator.file(_fid);
      final original = await fixture.source.openRandomAccess(locator);
      addTearDown(original.close);

      final preview = await fixture.source.openPdfPreview(
        locator,
        onReadSample: samples.add,
      );
      addTearDown(preview.source.close);
      expect(preview.pageCount, 1);
      expect(await original.length(), fixture.content.length);
      expect(await preview.source.length(), previewBytes.length);
      expect(preview.source.identifier, isNot(original.identifier));
      expect(
        await (preview.source as VersionedRandomAccessDataSource)
            .contentRevision(),
        startsWith('pdf-preview:mtime:$_mtime:'),
      );
      expect(await preview.source.read(0, 8), previewBytes.sublist(0, 8));

      fixture.downloadReply = (request) => request.uri.path == '/object'
          ? QuarkResponse(statusCode: 403, body: const Stream.empty())
          : fixture.range(request, payload: previewBytes);
      final middle = previewBytes.length ~/ 2;
      expect(
        await preview.source.read(middle, 6),
        previewBytes.sublist(middle, middle + 6),
      );
      final end = previewBytes.length - 10;
      expect(await preview.source.read(end, 20), previewBytes.sublist(end));
      expect(previewRequests, 2);
      final apiRequests = fixture.requests.where(
        (r) => r.uri.path.endsWith('/pdf/preview'),
      );
      expect(apiRequests.map((r) => r.method), ['POST', 'POST']);
      expect(
        apiRequests.map((r) => r.headers['Cookie']),
        everyElement('account=fixture'),
      );
      expect(
        apiRequests.map((r) => jsonDecode(r.body!)),
        everyElement({'fid': _fid}),
      );
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/download')),
        isEmpty,
      );
      final previewGets = fixture.requests.where(
        (r) => r.uri.host == _previewHost,
      );
      expect(
        previewGets.map((r) => r.headers['Cookie']?.split('; ')),
        everyElement(unorderedEquals(['account=fixture', 'preview=fixture'])),
      );
      expect(
        previewGets.map((r) => r.headers['Origin']),
        everyElement('https://pan.quark.cn'),
      );
      expect(previewGets.map((r) => r.headers['Range']), [
        'bytes=0-7',
        'bytes=$middle-${middle + 5}',
        'bytes=$middle-${middle + 5}',
        'bytes=$end-${previewBytes.length - 1}',
      ]);
      expect(
        samples.map((r) => r.totalBytes),
        everyElement(previewBytes.length),
      );
      expect(samples.map((r) => r.bytes), [8, 6, 10]);
      expect(samples.map((r) => r.contentRequests), [1, 2, 1]);
      expect(samples.map((r) => r.fullDownload), everyElement(isFalse));
      expect(sourceSamples, isEmpty);

      fixture.links[0] = _previewUrl;
      await expectLater(
        original.read(0, 1),
        _sourceFailure(SourceErrorKind.protocol),
      );
      expect(previewGets, hasLength(4));

      fixture.session.revoke();
      await expectLater(
        preview.source.read(0, 1),
        _sourceFailure(SourceErrorKind.cancelled),
      );
    },
  );

  test(
    'PDF preview closes an ignored Range without consuming or falling back',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.row = {...fixture.row, 'file_name': '漫画.pdf'};
      fixture.previewReply = () => _pdfPreviewResponse(fixture.content.length);
      var bodyOpened = false;
      var closed = false;
      Stream<List<int>> body() async* {
        bodyOpened = true;
        yield fixture.content;
      }

      fixture.downloadReply = (_) => QuarkResponse(
        statusCode: 200,
        body: body(),
        onClose: () async => closed = true,
      );
      final preview = await fixture.source.openPdfPreview(
        QuarkLocator.file(_fid),
      );
      addTearDown(preview.source.close);
      await expectLater(
        preview.source.read(10, 8),
        _sourceFailure(SourceErrorKind.rangeUnsupported),
      );
      expect(bodyOpened, isFalse);
      expect(closed, isTrue);
      expect(fixture.requests.where((r) => r.uri.host == _cdn), hasLength(1));
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/download')),
        isEmpty,
      );
    },
  );

  test(
    'PDF preview reports numeric API failure and rejects unsafe targets',
    () async {
      final failures = <QuarkFileDiagnostic>[];
      final fixture = _Fixture(
        compareOriginalLinkRoute: true,
        onFileFailure: failures.add,
      );
      addTearDown(fixture.close);
      fixture.row = {...fixture.row, 'file_name': '漫画.pdf'};
      fixture.previewReply = () => _json({
        'code': 23018,
        'message': 'redacted provider text',
      }, statusCode: 400);
      final locator = QuarkLocator.file(_fid);
      await expectLater(
        fixture.source.openPdfPreview(locator),
        _sourceFailure(SourceErrorKind.protocol),
      );
      expect(failures.single.stage, QuarkFileStage.pdfPreview);
      expect(failures.single.httpStatus, 400);
      expect(failures.single.providerCode, 23018);
      for (final url in [
        'https://example.org/preview',
        _originalUrl,
        _comparisonDownloadUrl,
      ]) {
        fixture.previewReply = () => _pdfPreviewResponse(64, url: url);
        await expectLater(
          fixture.source.openPdfPreview(locator),
          _sourceFailure(SourceErrorKind.protocol),
        );
        expect(failures.last.stage, QuarkFileStage.pdfPreview);
        expect(failures.last.linkIssue, QuarkLinkIssue.rejectedTarget);
      }
      expect(
        fixture.requests.map((r) => r.uri.host),
        everyElement('drive-pc.quark.cn'),
      );
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/download')),
        isEmpty,
      );
    },
  );

  test(
    'streams validated noncontiguous ranges and refreshes an expired link',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final source = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(source.close);
      expect(await source.length(), fixture.content.length);
      expect(await source.read(0, 3), fixture.content.sublist(0, 3));
      fixture.links.add('https://$_cdn/reissued?signature=fixture');
      fixture.downloadReply = (request) {
        if (request.uri.path == '/object') {
          return QuarkResponse(statusCode: 403, body: const Stream.empty());
        }
        return fixture.range(request);
      };
      expect(await source.read(127, 4), fixture.content.sublist(127, 131));
      expect(await source.read(255, 7), fixture.content.sublist(255));
      expect(await source.read(256, 7), isEmpty);
      expect(
        fixture.requests
            .where((r) => r.uri.host == _cdn)
            .map((r) => r.headers['Range']),
        ['bytes=0-2', 'bytes=127-130', 'bytes=127-130', 'bytes=255-255'],
      );
      expect(fixture.linkRequests, 2);
      expect(
        fixture.requests
            .where((r) => r.uri.path.endsWith('/file/download'))
            .map((r) => jsonDecode(r.body!)),
        everyElement({
          'fids': [_fid],
        }),
      );
    },
  );

  test(
    'first reader and companion lookup share a restored session verification',
    () async {
      final fixture = _Fixture(requireVerifiedSession: true);
      addTearDown(fixture.close);
      final locator = QuarkLocator.file(_fid);
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.accountReply = () {
        if (!started.isCompleted) started.complete();
        return _heldJson({
          'success': true,
          'data': {'uid': fixture.uid},
        }, release.future);
      };

      final cancel = CancellationController();
      final abandoned = expectLater(
        fixture.source.openRandomAccess(locator, cancellation: cancel.token),
        _sourceFailure(SourceErrorKind.cancelled),
      );
      final opening = fixture.source.openRandomAccess(locator);
      final companion = fixture.source.siblingWithSuffix(
        locator,
        '.mangatag.json',
      );
      await started.future;
      await Future<void>.delayed(Duration.zero);
      final profileRequests = fixture.requests
          .where((request) => request.uri.path == '/account/info')
          .toList();
      cancel.cancel();
      await abandoned;
      final activeProfiles = profileRequests
          .where((request) => !request.cancellation.isCancelled)
          .length;
      release.complete();

      final document = await opening;
      addTearDown(document.close);
      expect(await companion, isNull);
      expect(await document.length(), fixture.content.length);
      expect(profileRequests, hasLength(1));
      expect(activeProfiles, 1);
      expect(
        fixture.requests.where(
          (request) =>
              request.uri.path.endsWith('/file/sort') &&
              request.uri.queryParameters['_size'] == '1',
        ),
        hasLength(1),
      );

      await fixture.api.verifySession();
      expect(
        fixture.requests.where(
          (request) => request.uri.path == '/account/info',
        ),
        hasLength(2),
        reason: 'Explicit verification still checks the provider',
      );
    },
  );

  test(
    'parallel open and companion lookup share only in-flight metadata',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final locator = QuarkLocator.file(_fid);
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.statReply = () {
        if (!started.isCompleted) started.complete();
        return _heldJson({'code': 0, 'data': fixture.row}, release.future);
      };
      final cancel = CancellationController();
      final cancelled = expectLater(
        fixture.source.stat(locator, cancellation: cancel.token),
        _sourceFailure(SourceErrorKind.cancelled),
      );
      final opening = fixture.source.openRandomAccess(locator);
      final companion = fixture.source.siblingWithSuffix(
        locator,
        '.mangatag.json',
      );
      await started.future;
      await Future<void>.delayed(Duration.zero);
      final metadata = fixture.requests.single;
      cancel.cancel();
      await cancelled;
      expect(metadata.cancellation.isCancelled, isFalse);
      release.complete();
      final input = await opening;
      addTearDown(input.close);
      expect(await companion, isNull);
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/info')),
        hasLength(1),
      );
      fixture
        ..statReply = null
        ..row = {...fixture.row, 'updated_at': _mtime + 1};
      await expectLater(
        (input as VersionedRandomAccessDataSource).contentRevision(),
        _sourceFailure(SourceErrorKind.integrity),
      );
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/info')),
        hasLength(2),
        reason: 'A later version check must fetch fresh metadata',
      );
    },
  );

  test(
    'browse and companion callers share pagination without caching absence',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.sortReply = () {
        final page = fixture.requests.last.uri.queryParameters['_page'];
        final payload = {
          'code': 0,
          'data': {
            'list': page == '1'
                ? [_directory('other-folder', '其他文件夹')]
                : [fixture.row],
          },
          'metadata': {'_total': 2},
        };
        if (page != '1') return _json(payload);
        if (!started.isCompleted) started.complete();
        return _heldJson(payload, release.future);
      };
      final companion = fixture.source.siblingWithSuffix(
        QuarkLocator.file(_fid),
        '.mangatag.json',
      );
      await started.future;
      final cancellation = CancellationController();
      final rejected = expectLater(
        fixture.source.list(
          QuarkLocator.root,
          cancellation: cancellation.token,
        ),
        _sourceFailure(SourceErrorKind.cancelled),
      );
      final browsing = fixture.source.list(QuarkLocator.root);
      await Future<void>.delayed(Duration.zero);
      final firstPageRequests = fixture.requests
          .where((request) => request.uri.path.endsWith('/file/sort'))
          .toList();
      cancellation.cancel();
      await rejected;
      final survivors = firstPageRequests
          .where((request) => !request.cancellation.isCancelled)
          .length;
      release.complete();
      expect(await browsing, hasLength(2));
      expect(await companion, isNull);
      expect(firstPageRequests, hasLength(1));
      expect(survivors, 1);
      expect(
        fixture.requests
            .where((request) => request.uri.path.endsWith('/file/sort'))
            .map((request) => request.uri.queryParameters['_page']),
        ['1', '2'],
      );

      fixture
        ..sortReply = null
        ..pages = [
          [
            fixture.row,
            {
              ...fixture.row,
              'fid': 'new-sidecar',
              'file_name': '${fixture.row['file_name']}.mangatag.json',
            },
          ],
        ];
      expect(
        await fixture.source.siblingWithSuffix(
          QuarkLocator.file(_fid),
          '.mangatag.json',
        ),
        QuarkLocator.file('new-sidecar'),
        reason: 'Unchanged comic metadata does not prove companion absence',
      );
      expect(
        fixture.requests.where(
          (request) => request.uri.path.endsWith('/file/sort'),
        ),
        hasLength(3),
      );
    },
  );

  test('last directory waiter cancels IO and retry starts fresh', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    final started = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    fixture.sortReply = () {
      if (!started.isCompleted) started.complete();
      return _heldJson({
        'code': 0,
        'data': {'list': []},
        'metadata': {'_total': 0},
      }, release.future);
    };
    final cancellation = CancellationController();
    final rejected = expectLater(
      fixture.source.list(QuarkLocator.root, cancellation: cancellation.token),
      _sourceFailure(SourceErrorKind.cancelled),
    );
    await started.future;
    final request = fixture.requests.single;
    cancellation.cancel();
    await rejected;
    expect(request.cancellation.isCancelled, isTrue);
    fixture.sortReply = null;
    expect(await fixture.source.list(QuarkLocator.root), hasLength(1));
    expect(fixture.requests, hasLength(2));
    release.complete();
  });

  test('failed shared directory scan is not retained', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    fixture.sortReply = () => _json({}, statusCode: 503);
    await Future.wait([
      for (var i = 0; i < 2; i++)
        expectLater(
          fixture.source.list(QuarkLocator.root),
          _sourceFailure(SourceErrorKind.unavailable),
        ),
    ]);
    expect(fixture.requests, hasLength(1));
    fixture.sortReply = null;
    expect(await fixture.source.list(QuarkLocator.root), hasLength(1));
    expect(fixture.requests, hasLength(2));
  });

  test(
    'last metadata waiter cancels IO and a later caller starts fresh',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final locator = QuarkLocator.file(_fid);
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.statReply = () {
        if (!started.isCompleted) started.complete();
        return _heldJson({'code': 0, 'data': fixture.row}, release.future);
      };
      final first = CancellationController();
      final second = CancellationController();
      final checks = [
        expectLater(
          fixture.source.stat(locator, cancellation: first.token),
          _sourceFailure(SourceErrorKind.cancelled),
        ),
        expectLater(
          fixture.source.stat(locator, cancellation: second.token),
          _sourceFailure(SourceErrorKind.cancelled),
        ),
      ];
      await started.future;
      await Future<void>.delayed(Duration.zero);
      final metadata = fixture.requests.single;
      first.cancel();
      second.cancel();
      await Future.wait(checks);
      expect(metadata.cancellation.isCancelled, isTrue);
      fixture.statReply = null;
      expect((await fixture.source.stat(locator)).size, fixture.content.length);
      expect(fixture.requests, hasLength(2));
      release.complete();
    },
  );

  test('failed shared metadata is not retained', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    final locator = QuarkLocator.file(_fid);
    fixture.statReply = () => _json({}, statusCode: 503);
    await Future.wait([
      expectLater(
        fixture.source.stat(locator),
        _sourceFailure(SourceErrorKind.unavailable),
      ),
      expectLater(
        fixture.source.openRandomAccess(locator),
        _sourceFailure(SourceErrorKind.unavailable),
      ),
    ]);
    expect(fixture.requests, hasLength(1));
    fixture.statReply = null;
    expect((await fixture.source.stat(locator)).size, fixture.content.length);
    expect(fixture.requests, hasLength(2));
  });

  test(
    'concurrent cold ranges share a link while page cancellation is isolated',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final input = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(input.close);
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.linkReply = () {
        if (!started.isCompleted) started.complete();
        return _heldLink(fixture, release.future);
      };
      final cancel = CancellationController();
      final first = input.readExact(0, 3, cancellation: cancel.token);
      final cancelled = expectLater(
        first,
        _sourceFailure(SourceErrorKind.cancelled),
      );
      final second = input.read(8, 3);
      await started.future;
      expect(fixture.linkRequests, 1);
      cancel.cancel();
      await cancelled;
      expect(
        fixture.requests.last.cancellation.isCancelled,
        isFalse,
        reason: 'The remaining page still owns the shared link request',
      );
      release.complete();
      expect(await second, [8, 9, 10]);
      expect(await input.read(16, 2), [16, 17]);
      expect(fixture.linkRequests, 1);
      expect(fixture.downloaded, 5);
    },
  );

  test(
    'concurrent expired ranges share validation and ignore late old rejections',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final input = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(input.close);
      expect(await input.read(0, 1), [0]);
      final renewing = Completer<void>();
      final release = Completer<void>();
      final lateRejection = Completer<QuarkResponse>();
      fixture.linkReply = () {
        if (!renewing.isCompleted) renewing.complete();
        return _heldLink(fixture, release.future, url: 'https://$_cdn/renewed');
      };
      fixture.downloadReply = (request) {
        if (request.uri.path == '/object') {
          if (request.headers['Range'] == 'bytes=32-34') {
            return lateRejection.future;
          }
          return QuarkResponse(statusCode: 403, body: const Stream.empty());
        }
        return fixture.range(request);
      };
      final first = input.read(16, 3);
      final second = input.read(24, 3);
      final late = input.read(32, 3);
      await renewing.future;
      release.complete();
      expect(await first, [16, 17, 18]);
      expect(await second, [24, 25, 26]);
      lateRejection.complete(
        QuarkResponse(statusCode: 403, body: const Stream.empty()),
      );
      expect(await late, [32, 33, 34]);
      expect(fixture.linkRequests, 2);
      expect(
        fixture.requests.where((r) => r.uri.path.endsWith('/file/info')),
        hasLength(2),
        reason: 'One initial stat and one renewal stat cover all three pages',
      );
      expect(fixture.downloaded, 10);
    },
  );

  test('failed shared link creation can be retried', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    final input = await fixture.source.openRandomAccess(
      QuarkLocator.file(_fid),
    );
    addTearDown(input.close);
    fixture.linkReply = () => _json({}, statusCode: 503);
    await Future.wait([
      expectLater(
        input.read(0, 3),
        _sourceFailure(SourceErrorKind.unavailable),
      ),
      expectLater(
        input.read(8, 3),
        _sourceFailure(SourceErrorKind.unavailable),
      ),
    ]);
    expect(fixture.linkRequests, 1);
    fixture.linkReply = null;
    expect(await input.read(8, 3), [8, 9, 10]);
    expect(fixture.linkRequests, 2);
  });

  for (final revokeSession in [false, true]) {
    test(
      '${revokeSession ? 'revoking the session' : 'closing the document'} cancels a shared pending link',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.close);
        final input = await fixture.source.openRandomAccess(
          QuarkLocator.file(_fid),
        );
        addTearDown(input.close);
        final started = Completer<void>();
        final release = Completer<void>();
        fixture.linkReply = () {
          if (!started.isCompleted) started.complete();
          return _heldLink(fixture, release.future);
        };
        final first = expectLater(
          input.read(0, 3),
          _sourceFailure(SourceErrorKind.cancelled),
        );
        final second = expectLater(
          input.read(8, 3),
          _sourceFailure(SourceErrorKind.cancelled),
        );
        await started.future;
        final linkRequest = fixture.requests.last;
        if (revokeSession) {
          fixture.session.revoke();
        } else {
          await input.close();
        }
        await Future.wait([first, second]);
        expect(linkRequest.cancellation.isCancelled, isTrue);
        release.complete();
        await Future<void>.delayed(Duration.zero);
        expect(fixture.linkRequests, 1);
        expect(fixture.downloaded, 0);
        await expectLater(
          input.read(0, 1),
          _sourceFailure(SourceErrorKind.cancelled),
        );
      },
    );
  }

  test(
    'original link route comparison preserves account and cookie scope',
    () async {
      final accountId =
          'uid-sha256:${sha256.convert(utf8.encode('uid-fixture'))}';
      final cookies = [
        _cookie('account', 'fixture', 'pan.quark.cn', '/'),
        _cookie('primary', 'fixture', 'drive-pc.quark.cn', '/'),
        _cookie(
          'comparison',
          'fixture',
          'drive.quark.cn',
          '/1/clouddrive/file',
        ),
        _cookie('unrelated', 'fixture', 'drive.quark.cn', '/private'),
        _cookie('content', 'fixture', _comparisonDownloadHost, '/signed'),
      ];
      final fixture = _Fixture(
        expectedAccountId: accountId,
        cookies: cookies,
        compareOriginalLinkRoute: true,
      )..links[0] = _comparisonDownloadUrl;
      addTearDown(fixture.close);
      final locator = QuarkLocator.file(_fid);
      final input = await fixture.source.openRandomAccess(locator);
      addTearDown(input.close);
      expect(await input.read(12, 3), [12, 13, 14]);
      expect(fixture.downloaded, 3);
      expect(fixture.requests.map((request) => request.uri.host), [
        'pan.quark.cn',
        'drive-pc.quark.cn',
        'drive-pc.quark.cn',
        'drive.quark.cn',
        _comparisonDownloadHost,
      ]);
      final link = fixture.requests[3];
      expect(link.method, 'POST');
      expect(
        link.uri,
        Uri.parse(
          'https://drive.quark.cn/1/clouddrive/file/download?pr=ucpro&fr=pc',
        ),
      );
      expect(jsonDecode(link.body!), {
        'fids': [_fid],
      });
      expect(link.headers, {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Encoding': 'identity',
        'Referer': 'https://pan.quark.cn',
        'Content-Type': 'application/json',
        'Cookie': 'comparison=fixture',
        'User-Agent': 'Manjian/Quark-Experimental',
      });
      final range = fixture.requests.last;
      expect(range.uri, Uri.parse(_comparisonDownloadUrl));
      expect(range.headers['Range'], 'bytes=12-14');
      expect(range.headers['Cookie'], 'content=fixture');

      final other = _Fixture(
        uid: 'other',
        expectedAccountId: accountId,
        cookies: cookies,
        compareOriginalLinkRoute: true,
      );
      addTearDown(other.close);
      await expectLater(
        other.source.openRandomAccess(locator),
        throwsA(
          isA<AccountException>().having(
            (error) => error.problem,
            'problem',
            AccountProblem.accountMismatch,
          ),
        ),
      );
      expect(other.requests.single.uri.host, 'pan.quark.cn');
    },
  );

  for (final (format, fileName, size) in [
    ('EPUB', '任意图片书 04.EpUb', 73000013),
    ('CBZ', 'Other Vol 93.CbZ', 98377209),
  ]) {
    test(
      'original link route comparison changes only identity after the $format size limit',
      () async {
        final fixture = _Fixture(
          cookies: [_cookie('auth', 'fixture', '.quark.cn', '/')],
          compareOriginalLinkRoute: true,
          allowLegacyDownloadIdentityForComparison: true,
        );
        addTearDown(fixture.close);
        fixture.row['file_name'] = fileName;
        fixture.row['size'] = size;
        fixture.linkReply = () => fixture.linkRequests == 1
            ? _json({'code': 23018}, statusCode: 400)
            : _json({'code': 403}, statusCode: 403);

        final input = await fixture.source.openRandomAccess(
          QuarkLocator.file(_fid),
        );
        addTearDown(input.close);
        expect(await input.length(), size);
        await expectLater(
          input.read(0, 1),
          _sourceFailure(SourceErrorKind.forbidden),
        );

        final comparisons = fixture.requests
            .where((request) => request.uri.host == 'drive.quark.cn')
            .toList();
        expect(comparisons, hasLength(2));
        final [ordinary, legacy] = comparisons;
        expect(ordinary.headers['User-Agent'], 'Manjian/Quark-Experimental');
        expect(
          legacy.headers['User-Agent'],
          contains('quark-cloud-drive/2.5.20'),
        );
        expect(legacy.uri, ordinary.uri);
        expect(legacy.method, ordinary.method);
        expect(legacy.body, ordinary.body);
        expect(legacy.headers, {
          ...ordinary.headers,
          'User-Agent': legacy.headers['User-Agent'],
        });
        expect(fixture.requests.map((request) => request.uri.host), [
          'drive-pc.quark.cn',
          'drive.quark.cn',
          'drive.quark.cn',
        ]);
        expect(fixture.downloaded, 0);
      },
    );
  }

  for (final (reason, fileName, compareRoute, allowLegacy, status, download)
      in [
        ('a PDF file', 'Other Vol 93.pdf', true, true, 400, false),
        (
          'the legacy flag is disabled',
          'Other Vol 93.CbZ',
          true,
          false,
          400,
          false,
        ),
        (
          'the comparison route is disabled',
          'Other Vol 93.CbZ',
          false,
          true,
          400,
          false,
        ),
        ('HTTP status is not 400', 'Other Vol 93.CbZ', true, true, 403, false),
        (
          'explicitly downloading a CBZ',
          'Other Vol 93.CbZ',
          true,
          true,
          400,
          true,
        ),
      ]) {
    test(
      'original link route comparison does not retry when $reason',
      () async {
        final fixture = _Fixture(
          cookies: [_cookie('auth', 'fixture', '.quark.cn', '/')],
          compareOriginalLinkRoute: compareRoute,
          allowLegacyDownloadIdentityForComparison: allowLegacy,
        );
        addTearDown(fixture.close);
        fixture.row['file_name'] = fileName;
        fixture.row['size'] = 98377209;
        fixture.linkReply = () => _json({'code': 23018}, statusCode: status);

        final locator = QuarkLocator.file(_fid);
        final failure = status == 400
            ? throwsA(same(QuarkStorageSource.originalDownloadTooLarge))
            : _sourceFailure(SourceErrorKind.forbidden);
        if (download) {
          await expectLater(
            fixture.source.openDownload(locator).drain<void>(),
            failure,
          );
        } else {
          final input = await fixture.source.openRandomAccess(locator);
          addTearDown(input.close);
          await expectLater(input.read(0, 1), failure);
        }
        expect(fixture.linkRequests, 1);
        expect(
          fixture.requests.last.headers['User-Agent'],
          'Manjian/Quark-Experimental',
        );
        expect(fixture.downloaded, 0);
      },
    );
  }

  test(
    'rejects 200 without consuming the body, but explicit download streams it',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      var consumed = 0;
      Stream<List<int>> body() async* {
        consumed += fixture.content.length;
        yield fixture.content;
      }

      fixture.downloadReply = (request) => QuarkResponse(
        statusCode: 200,
        headers: {
          'Content-Length': ['${fixture.content.length}'],
        },
        body: body(),
      );
      final locator = QuarkLocator.file(_fid);
      final source = await fixture.source.openRandomAccess(locator);
      addTearDown(source.close);
      await expectLater(
        source.read(0, 2),
        _sourceFailure(SourceErrorKind.rangeUnsupported),
      );
      expect(consumed, 0);
      final downloaded = await fixture.source
          .openDownload(locator)
          .expand((bytes) => bytes)
          .toList();
      expect(downloaded, fixture.content);
      expect(consumed, fixture.content.length);
      expect(
        fixture.requests.where((r) => r.uri.host == _cdn).last.headers['Range'],
        isNull,
      );
    },
  );

  test(
    'rejects a complete body with the wrong MD5 and reports verified bytes',
    () async {
      final samples = <QuarkReadSample>[];
      final fixture = _Fixture(onReadSample: samples.add);
      addTearDown(fixture.close);
      final locator = QuarkLocator.file(_fid);
      fixture.linkMd5 = md5.convert(fixture.content).toString();
      fixture.downloadReply = (request) => request.headers.containsKey('Range')
          ? fixture.range(request)
          : QuarkResponse(statusCode: 200, body: Stream.value(fixture.content));
      final input = await fixture.source.openRandomAccess(locator);
      addTearDown(input.close);
      expect(await input.read(19, 4), [19, 20, 21, 22]);
      expect(samples.single.offset, 19);
      expect(samples.single.bytes, 4);
      expect(samples.single.totalBytes, fixture.content.length);
      expect(samples.single.contentRequests, 1);
      expect(samples.single.fullDownload, isFalse);

      expect(
        await fixture.source
            .openDownload(locator)
            .expand((chunk) => chunk)
            .toList(),
        fixture.content,
      );
      expect(samples.last.fullDownload, isTrue);
      expect(samples.last.bytes, fixture.content.length);
      expect(samples.last.contentRequests, 1);
      fixture.linkMd5 = '0' * 32;
      await expectLater(
        fixture.source.openDownload(locator).toList(),
        _sourceFailure(SourceErrorKind.integrity),
      );
      expect(samples, hasLength(2));
    },
  );

  for (final renewal in [false, true]) {
    test(
      'cancelling download during ${renewal ? 'link renewal' : 'initial link creation'} stops owned IO',
      () async {
        final fixture = _Fixture();
        addTearDown(fixture.close);
        final started = Completer<void>();
        final release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        fixture.linkReply = () {
          if (renewal && fixture.linkRequests == 1) return null;
          if (!started.isCompleted) started.complete();
          return _heldLink(fixture, release.future);
        };
        fixture.downloadReply = (_) =>
            QuarkResponse(statusCode: 403, body: const Stream.empty());
        final cancellation = CancellationController();
        final stream = StreamIterator(
          fixture.source.openDownload(
            QuarkLocator.file(_fid),
            cancellation: cancellation.token,
          ),
        );
        addTearDown(stream.cancel);
        final cancelled = expectLater(
          stream.moveNext(),
          _sourceFailure(SourceErrorKind.cancelled),
        );
        await started.future;
        final linkRequest = fixture.requests.last;
        final requests = fixture.requests.length;
        expect(linkRequest.uri.path, endsWith('/file/download'));
        cancellation.cancel();
        await cancelled;
        await Future<void>.delayed(Duration.zero);
        expect(linkRequest.cancellation.isCancelled, isTrue);
        release.complete();
        await Future<void>.delayed(Duration.zero);
        expect(fixture.requests, hasLength(requests));
        expect(fixture.linkRequests, renewal ? 2 : 1);
        expect(fixture.downloaded, 0);
        expect(fixture.transport.closed, isFalse);
      },
    );
  }

  for (final (description, headers, bytes, expected) in [
    (
      'wrong interval',
      {
        'content-range': ['bytes 6-7/256'],
      },
      [5, 6],
      SourceErrorKind.protocol,
    ),
    (
      'wrong file size',
      {
        'content-range': ['bytes 5-6/257'],
      },
      [5, 6],
      SourceErrorKind.protocol,
    ),
    (
      'compressed',
      {
        'content-range': ['bytes 5-6/256'],
        'content-encoding': ['gzip'],
      },
      [5, 6],
      SourceErrorKind.protocol,
    ),
    (
      'truncated',
      {
        'content-range': ['bytes 5-6/256'],
      },
      [5],
      SourceErrorKind.integrity,
    ),
    (
      'oversized',
      {
        'content-range': ['bytes 5-6/256'],
      },
      [5, 6, 7],
      SourceErrorKind.protocol,
    ),
  ]) {
    test('rejects $description range responses', () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      fixture.downloadReply = (_) => QuarkResponse(
        statusCode: 206,
        headers: headers,
        body: Stream.value(bytes),
      );
      final source = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(source.close);
      await expectLater(source.read(5, 2), _sourceFailure(expected));
    });
  }

  test('old open handle rejects changed metadata and strong ETags', () async {
    final fixture = _Fixture();
    addTearDown(fixture.close);
    fixture.downloadReply = (request) =>
        fixture.range(request, etag: '"version1"');
    final input = await fixture.source.openRandomAccess(
      QuarkLocator.file(_fid),
    );
    addTearDown(input.close);
    expect(await input.read(0, 1), [0]);
    fixture.downloadReply = (request) =>
        fixture.range(request, etag: '"version2"');
    await expectLater(
      input.read(1, 1),
      _sourceFailure(SourceErrorKind.integrity),
    );
    expect(fixture.requests.last.headers['If-Match'], '"version1"');
    fixture.row = {...fixture.row, 'updated_at': _mtime + 1};
    await expectLater(
      (input as VersionedRandomAccessDataSource).contentRevision(),
      _sourceFailure(SourceErrorKind.integrity),
    );
  });

  test(
    'scopes original download cookies on both trusted hosts and strips them on external CDN',
    () async {
      final fixture = _Fixture(
        cookies: [
          _cookie('domain', 'applies', '.quark.cn', '/'),
          _cookie('drive', 'host-only', 'drive-pc.quark.cn', '/'),
          _cookie('cdn', 'path-only', _originalHost, '/signed'),
          _cookie('elsewhere', 'not-on-this-path', _originalHost, '/another'),
          _cookie('expired', 'removed', '.quark.cn', '/', expiresAt: 1),
        ],
      );
      addTearDown(fixture.close);

      QuarkResponse redirect(String location) => QuarkResponse(
        statusCode: 302,
        headers: {
          'location': [location],
        },
        body: const Stream.empty(),
      );

      fixture.downloadReply = (request) {
        if (request.uri.host == _cdn) {
          expect(request.headers['Cookie'], 'domain=applies');
          return redirect(_originalUrl);
        }
        if (request.uri.host == _originalHost) {
          expect(request.headers['Cookie'], 'cdn=path-only; domain=applies');
          return redirect('https://bucket.oss-cn-hangzhou.aliyuncs.com/object');
        }
        expect(request.headers.containsKey('Cookie'), isFalse);
        return fixture.range(request);
      };

      final locator = QuarkLocator.file(_fid);
      final redirected = await fixture.source.openRandomAccess(locator);
      addTearDown(redirected.close);
      expect(await redirected.read(15, 3), [15, 16, 17]);
      expect(
        fixture.requests.map((request) => request.uri.host),
        containsAllInOrder([
          _cdn,
          _originalHost,
          'bucket.oss-cn-hangzhou.aliyuncs.com',
        ]),
      );

      fixture.links[0] = _originalUrl;
      final direct = await fixture.source.openRandomAccess(locator);
      addTearDown(direct.close);
      expect(await direct.read(27, 3), [27, 28, 29]);
      expect(
        fixture.requests.where((r) => r.uri.host == _originalHost),
        hasLength(2),
      );

      for (final blocked in [
        'https://drive-pc.quark.cn.example.org/object',
        _comparisonDownloadUrl,
        'http://$_originalHost/signed',
      ]) {
        fixture.downloadReply = (_) => redirect(blocked);
        final count = fixture.requests.length;
        await expectLater(
          direct.read(0, 1),
          _sourceFailure(SourceErrorKind.protocol),
        );
        expect(fixture.requests, hasLength(count + 1));
        expect(fixture.requests.last.uri.host, _originalHost);
      }
    },
  );

  test(
    'applies all scoped rotations, deletions and persists a restorable snapshot',
    () async {
      final updates = <String>[];
      final fixture = _Fixture(
        cookie: 'auth=old; remove=old',
        onCookieChanged: (snapshot) async {
          updates.add(snapshot);
        },
      );
      addTearDown(fixture.close);
      fixture.accountHeaders = {
        'Set-Cookie': [
          'auth=new; Domain=.quark.cn; Path=/; Secure; HttpOnly',
          'newonly=ok; Path=/account; Secure',
          'remove=; Path=/; Max-Age=0; Secure',
          'foreign=ignore; Domain=example.org; Path=/',
        ],
      };
      await fixture.api.verifyAccount();
      expect(updates, hasLength(1));
      final restored = QuarkSession.restore(updates.single);
      final other = _Fixture(sessionCookies: restored);
      addTearDown(other.close);
      await other.api.verifyAccount();
      expect(other.requests.first.headers['Cookie'], 'newonly=ok; auth=new');
      expect(other.requests.last.headers['Cookie'], contains('auth=new'));
      expect(other.requests.last.headers['Cookie'], isNot(contains('newonly')));
      expect(restored.toString(), 'QuarkSession(redacted)');
      expect(
        () => QuarkSession.fromCookieHeader('auth=value\r\nx: y'),
        throwsA(isA<AccountException>()),
      );
    },
  );

  test(
    'cancels a caller request and revokes a live account transport',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.close);
      final input = await fixture.source.openRandomAccess(
        QuarkLocator.file(_fid),
      );
      addTearDown(input.close);
      var started = Completer<void>();
      fixture.downloadReply = (request) {
        started.complete();
        return request.cancellation.wait(Completer<QuarkResponse>().future);
      };
      final cancel = CancellationController();
      final first = input.readExact(2, 5, cancellation: cancel.token);
      final firstCheck = expectLater(
        first,
        _sourceFailure(SourceErrorKind.cancelled),
      );
      await started.future;
      cancel.cancel();
      await firstCheck;
      started = Completer<void>();
      final second = input.read(2, 5);
      final secondCheck = expectLater(
        second,
        _sourceFailure(SourceErrorKind.cancelled),
      );
      await started.future;
      fixture.session.revoke();
      await secondCheck;
      expect(fixture.transport.closed, isTrue);
    },
  );

  test(
    'expires rejected sessions once without allowing more requests',
    () async {
      var unauthorized = 0;
      final fixture = _Fixture(onUnauthorized: () async => unauthorized++);
      addTearDown(fixture.close);
      fixture.statReply = () =>
          QuarkResponse(statusCode: 401, body: const Stream.empty());
      await expectLater(
        fixture.source.stat(QuarkLocator.file(_fid)),
        _sourceFailure(SourceErrorKind.unauthorized),
      );
      await expectLater(
        fixture.source.list(QuarkLocator.root),
        _sourceFailure(SourceErrorKind.unauthorized),
      );
      expect(unauthorized, 1);
      expect(fixture.requests, hasLength(1));
    },
  );

  test(
    'real CBZ parser reads first, middle and last pages without full download',
    () async {
      final pages = <Uint8List>[];
      final archive = Archive();
      final random = Random(901);
      for (var index = 0; index < 9; index++) {
        final bytes = Uint8List.fromList(
          List.generate(90000, (_) => random.nextInt(256)),
        );
        pages.add(bytes);
        archive.addFile(ArchiveFile('page-$index.png', bytes.length, bytes));
      }
      final fixture = _Fixture.forLegacyComparison(
        content: Uint8List.fromList(ZipEncoder().encode(archive)),
        fileName: 'Island comics Volume 2.CbZ',
      );
      addTearDown(fixture.close);
      final documentId = DocumentId('cbz-fixture');
      Future<CbzDocument> open() async => CbzDocument.openSource(
        CachedRandomAccessDataSource(
          await fixture.source.openRandomAccess(QuarkLocator.file(_fid)),
          blockSize: 4096,
          maxCachedBytes: 65536,
        ),
        id: documentId,
      );
      final doc = await open();
      try {
        expect(doc.pageCount, 9);
        for (final index in [0, 4, 8, 7, 6]) {
          expect(await doc.readPage(index), pages[index]);
        }
        expect(fixture.downloaded, lessThan(fixture.content.length));
      } finally {
        await doc.close();
      }
      final reopened = await open();
      addTearDown(reopened.close);
      expect(reopened.fingerprint, doc.fingerprint);
      expect(await reopened.readPage(4), pages[4]);
      _expectLegacyComparisonRanges(fixture, opens: 2);
    },
  );

  test(
    'remote EPUB batches its page index and fetches only selected images',
    () async {
      const block = 256 * 1024;
      const order = [2, 0, 3, 1];
      final archive = Archive();
      void add(String name, List<int> bytes) =>
          archive.addFile(ArchiveFile.noCompress(name, bytes.length, bytes));
      add('mimetype', ascii.encode('application/epub+zip'));
      add(
        'META-INF/container.xml',
        ascii.encode(
          '''
<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>''',
        ),
      );
      add(
        'OPS/book.opf',
        ascii.encode('''
<package><manifest>
${[for (var i = 0; i < order.length; i++) '''
<item id="page$i" href="$i.xhtml" media-type="application/xhtml+xml"/>
<item id="img$i" href="$i.jpg" media-type="image/jpeg"/>'''].join()}
</manifest><spine page-progression-direction="rtl">
${order.map((i) => '<itemref idref="page$i"/>').join()}
</spine></package>'''),
      );
      final images = [
        for (var i = 0; i < order.length; i++)
          Uint8List(4 * block)..fillRange(0, 4 * block, 20 + i),
      ];
      add('OPS/0.jpg', images[0]);
      // Four adjacent markup entries cross a cache boundary. Image 0 keeps
      // this run away from the package header, and the other images separate
      // it from the ZIP directory at the end.
      for (var i = 0; i < order.length; i++) {
        add(
          'OPS/$i.xhtml',
          ascii.encode(
            '<html><body><!--${'x' * 100000}--><img src="$i.jpg"/></body></html>',
          ),
        );
      }
      for (var i = 1; i < order.length; i++) {
        add('OPS/$i.jpg', images[i]);
      }
      add('padding.bin', Uint8List(3 * block));
      final fixture = _Fixture.forLegacyComparison(
        content: ZipEncoder().encodeBytes(archive),
        fileName: 'Cloud panels 05.EpUb',
      );
      addTearDown(fixture.close);
      final doc = await EpubComicDocument.openSource(
        CachedRandomAccessDataSource(
          await fixture.source.openRandomAccess(QuarkLocator.file(_fid)),
        ),
        id: const DocumentId('remote-epub'),
      );
      addTearDown(doc.close);
      List<String?> ranges() => fixture.requests
          .where((request) => request.uri.host == _cdn)
          .map((request) => request.headers['Range'])
          .toList();

      expect(doc.pageCount, 4);
      expect(doc.rightToLeft, isTrue);
      expect(ranges(), hasLength(3));
      expect(ranges().last, 'bytes=${4 * block}-${6 * block - 1}');
      expect(fixture.downloaded, lessThan(2 * 1024 * 1024));
      for (final index in [0, 2, 3]) {
        expect(await doc.readPage(index), images[order[index]]);
      }
      expect(fixture.downloaded, lessThan(fixture.content.length));
      _expectLegacyComparisonRanges(fixture, opens: 1);
    },
  );
}

void _expectLegacyComparisonRanges(_Fixture fixture, {required int opens}) {
  final linkRequests = fixture.requests.where(
    (request) => request.uri.host == 'drive.quark.cn',
  );
  expect(fixture.linkRequests, opens * 2);
  expect(linkRequests.map((request) => request.headers['User-Agent']), [
    for (var open = 0; open < opens; open++) ...[
      'Manjian/Quark-Experimental',
      contains('quark-cloud-drive/2.5.20'),
    ],
  ]);
  final contentRequests = fixture.requests.where(
    (request) => request.uri.host == _cdn,
  );
  expect(contentRequests, isNotEmpty);
  for (final request in contentRequests) {
    expect(request.uri, Uri.parse(_url));
    expect(request.method, 'GET');
    expect(request.headers['User-Agent'], 'Manjian/Quark-Experimental');
    expect(request.headers['Range'], matches(r'^bytes=\d+-\d+$'));
  }
}

Matcher _sourceFailure(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind));

Map<String, Object?> _cookie(
  String name,
  String value,
  String domain,
  String path, {
  int? expiresAt,
}) => {
  'name': name,
  'value': value,
  'domain': domain,
  'path': path,
  'secure': true,
  'expiresAt': expiresAt,
};

Map<String, Object?> _directory(String fid, String name) => {
  'fid': fid,
  'dir': true,
  'file': false,
  'file_name': name,
};

QuarkResponse _json(
  Object payload, {
  int statusCode = 200,
  Map<String, List<String>> headers = const {},
}) => QuarkResponse(
  statusCode: statusCode,
  headers: headers,
  body: Stream.value(utf8.encode(jsonEncode(payload))),
);

QuarkResponse _pdfPreviewResponse(int size, {String url = _url}) => _json({
  'code': 0,
  'data': {'fid': _fid, 'download_url': url, 'size': size, 'page_number': 1},
});

QuarkResponse _heldLink(
  _Fixture fixture,
  Future<void> release, {
  String url = _url,
}) => _heldJson({
  'code': 0,
  'data': [
    {
      'fid': _fid,
      'download_url': url,
      'size': fixture.content.length,
      'updated_at': _mtime,
    },
  ],
}, release);

QuarkResponse _heldJson(Object payload, Future<void> release) => QuarkResponse(
  statusCode: 200,
  body: Stream.fromFuture(
    release.then((_) => utf8.encode(jsonEncode(payload))),
  ),
);

Uint8List _previewPdf() {
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>',
  ];
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(output.length);
    output.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xref = output.length;
  output.write('xref\n0 4\n0000000000 65535 f \n');
  for (final offset in offsets) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output.write('trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return Uint8List.fromList(ascii.encode(output.toString()));
}

class _Fixture {
  factory _Fixture.forLegacyComparison({
    required Uint8List content,
    required String fileName,
  }) {
    final fixture = _Fixture(
      content: content,
      cookies: [_cookie('auth', 'fixture', '.quark.cn', '/')],
      compareOriginalLinkRoute: true,
      allowLegacyDownloadIdentityForComparison: true,
    );
    fixture.row['file_name'] = fileName;
    fixture.linkReply = () =>
        fixture.requests.last.headers['User-Agent'] ==
            'Manjian/Quark-Experimental'
        ? _json({'code': 23018}, statusCode: 400)
        : null;
    return fixture;
  }

  _Fixture({
    Uint8List? content,
    String cookie = 'auth=fixture',
    List<Map<String, Object?>>? cookies,
    QuarkSession? sessionCookies,
    String sourceId = 'fixture',
    this.uid = 'uid-fixture',
    String? expectedAccountId,
    bool requireVerifiedSession = false,
    bool compareOriginalLinkRoute = false,
    bool allowLegacyDownloadIdentityForComparison = false,
    Future<void> Function(String)? onCookieChanged,
    Future<void> Function()? onUnauthorized,
    void Function(QuarkReadSample)? onReadSample,
    void Function(QuarkFileDiagnostic)? onFileFailure,
  }) : content =
           content ?? Uint8List.fromList(List.generate(256, (index) => index)) {
    row = {
      'fid': _fid,
      'file': true,
      'dir': false,
      'file_name': '漫画 日本 &amp; #?.cbz',
      'pdir_fid': '0',
      'updated_at': _mtime,
      'size': this.content.length,
    };
    transport = _Transport(_dispatch);
    api = QuarkApi(
      session:
          sessionCookies ??
          (cookies == null
              ? QuarkSession.fromCookieHeader(
                  cookie,
                  onCookieChanged: onCookieChanged,
                )
              : QuarkSession.fromCookies(
                  cookies,
                  onCookieChanged: onCookieChanged,
                )),
      transport: transport,
      expectedAccountId: expectedAccountId,
      requireVerifiedSession: requireVerifiedSession,
      compareOriginalLinkRoute: compareOriginalLinkRoute,
      allowLegacyDownloadIdentityForComparison:
          allowLegacyDownloadIdentityForComparison,
      onUnauthorized: onUnauthorized,
      onFileFailure: onFileFailure,
    );
    source = QuarkStorageSource(
      id: SourceId(sourceId),
      displayName: 'fixture',
      api: api,
      session: session,
      onReadSample: onReadSample,
    );
  }

  final Uint8List content;
  final String uid;
  final SourceSession session = SourceSession();
  late final _Transport transport;
  late final QuarkApi api;
  late final QuarkStorageSource source;
  late Map<String, Object?> row;
  List<List<Map<String, Object?>>>? pages;
  final links = [_url];
  int linkRequests = 0;
  String? linkMd5;
  int downloaded = 0;
  FutureOr<QuarkResponse> Function(_Request)? downloadReply;
  QuarkResponse? Function()? linkReply;
  QuarkResponse Function()? previewReply;
  QuarkResponse Function()? statReply;
  QuarkResponse Function()? sortReply;
  Map<String, List<String>> accountHeaders = {};
  QuarkResponse Function()? accountReply;
  List<_Request> get requests => transport.requests;

  QuarkResponse range(_Request request, {String? etag, Uint8List? payload}) {
    final bytes = payload ?? content;
    final header = request.headers['Range']!;
    final bounds = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(header)!;
    final start = int.parse(bounds[1]!);
    final end = int.parse(bounds[2]!);
    Stream<List<int>> body() async* {
      downloaded += end - start + 1;
      yield bytes.sublist(start, end + 1);
    }

    return QuarkResponse(
      statusCode: 206,
      headers: {
        'content-range': ['bytes $start-$end/${bytes.length}'],
        if (etag != null) 'etag': [etag],
      },
      body: body(),
    );
  }

  FutureOr<QuarkResponse> _dispatch(_Request request) {
    if (request.uri.host == 'pan.quark.cn') {
      return accountReply?.call() ??
          _json({
            'success': true,
            'data': {'uid': uid, 'nickname': '测试账号'},
          }, headers: accountHeaders);
    }
    final comparison =
        request.uri.host == 'drive.quark.cn' &&
        request.uri.path == '/1/clouddrive/file/download';
    if (request.uri.host != 'drive-pc.quark.cn' && !comparison) {
      return downloadReply?.call(request) ?? range(request);
    }
    final path = request.uri.path;
    if (path.endsWith('/file/sort')) {
      if (sortReply case final reply?) return reply();
      final index = int.parse(request.uri.queryParameters['_page']!) - 1;
      final available =
          pages ??
          [
            [row],
          ];
      return _json({
        'status': 200,
        'code': 0,
        'data': {'list': index < available.length ? available[index] : []},
        'metadata': {
          '_total': available.fold(0, (sum, page) => sum + page.length),
        },
      });
    }
    if (path.endsWith('/file/search')) {
      return _json({
        'code': 0,
        'data': {
          'list': [row],
        },
      });
    }
    if (path.endsWith('/file/info')) {
      return statReply?.call() ?? _json({'code': 0, 'data': row});
    }
    if (path.endsWith('/pdf/preview') && previewReply != null) {
      return previewReply!();
    }
    if (path.endsWith('/file/download')) {
      final url = links[min(linkRequests++, links.length - 1)];
      return linkReply?.call() ??
          _json({
            'code': 0,
            'data': [
              {
                'fid': _fid,
                'download_url': url,
                if (linkMd5 != null) 'md5': linkMd5,
                'size': content.length,
                'updated_at': _mtime,
              },
            ],
          });
    }
    throw StateError('Unexpected fixture request');
  }

  void close() => session.revoke();
}

typedef _Request = ({
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
  CancellationToken cancellation,
});

class _Transport implements QuarkTransport {
  _Transport(this.handler);

  final FutureOr<QuarkResponse> Function(_Request) handler;
  final requests = <_Request>[];
  bool closed = false;

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    final request = (
      method: method,
      uri: uri,
      headers: headers,
      body: body,
      cancellation: cancellation,
    );
    requests.add(request);
    return handler(request);
  }

  @override
  void close() => closed = true;
}
