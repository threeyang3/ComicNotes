import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart';
import 'package:comicnotes/features/sync/quark_source_sync_configs.dart';
import 'package:comicnotes/platform/openlist_web_authorization.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

class Records implements SourceAccountStore {
  final rows = <SourceId, SourceAccount>{};
  @override
  List<SourceAccount> all() => rows.values.toList();
  @override
  void save(SourceAccount a) {
    rows[a.id] = a;
  }
}

class Credentials implements CredentialStore {
  final data = <String, CredentialBundle>{};
  AccountProblem? error;
  @override
  Future<CredentialBundle?> read(String ref) async {
    if (error != null) throw AccountException(error!);
    return data[ref];
  }

  @override
  Future<void> write(String ref, CredentialBundle value) async {
    data[ref] = value;
  }

  @override
  Future<void> delete(String ref) async {
    data.remove(ref);
  }
}

Future<SourceAccount> _connectFixture115(AccountController controller) =>
    controller.accounts.connect(
      provider: CloudSourceKind.pan115.id,
      name: '115 fixture',
      bundle: CredentialBundle(
        accessToken: 'fixture-115-access',
        refreshToken: 'fixture-115-refresh',
        receivedAt: DateTime.utc(2026, 1, 1),
        expiresAt: null,
        scope: '',
        accountId: '200',
        authProfileId: 'openlist:115cloud_go',
        revision: 1,
      ),
      operation: CancellationController().token,
    );

class Exchange implements BaiduTokenExchange {
  @override
  bool get configured => true;
  @override
  String get profileId => 'development:fixture';
  int begins = 0;
  ProviderIdentity profile = const ProviderIdentity('100', 'Fixture');
  bool profileFails = false;
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async {
    begins++;
    return DeviceChallenge(
      code: 'private-device',
      userCode: 'PUBLIC-CODE',
      url: Uri.parse('https://openapi.baidu.com/oauth/2.0/device'),
      deadline: DateTime.now().add(const Duration(minutes: 1)),
      interval: Duration.zero,
    );
  }

  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) async => TokenResult(
    'private-access',
    'private-refresh',
    'basic netdisk',
    DateTime.now(),
    DateTime.now().add(const Duration(hours: 1)),
  );
  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async => throw StateError('unexpected refresh');
  @override
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  ) async {
    if (profileFails) throw StateError('offline');
    return profile;
  }
}

class QrExchange extends Exchange {
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async =>
      DeviceChallenge(
        code: 'private-device',
        userCode: 'PUBLIC-CODE',
        url: Uri.parse('https://openapi.baidu.com/device'),
        qrCodeUrl: Uri.parse(
          'https://openapi.baidu.com/device/qrcode/fixture/code',
        ),
        deadline: DateTime.now().add(const Duration(minutes: 1)),
        interval: Duration.zero,
      );
  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) => token.wait(Completer<TokenResult>().future);
}

class _QuarkLoginTransport implements QuarkTransport {
  _QuarkLoginTransport({this.files = const {}, this.onRequest});

  final Map<String, Uint8List> files;
  final void Function(Uri)? onRequest;
  static const accountA = 'verified-fixture-account';
  static const accountB = 'other-fixture-account';
  static const localBook = 'local-fixture-book';
  static const fid = 'same-opaque-FID';
  static const _cdn = 'dl-pc-zb-cf.pds.quark.cn';

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    onRequest?.call(uri);
    if (uri.host == _cdn) {
      final bytes = files[uri.pathSegments.single]!;
      expect(headers['Cookie'], isNull);
      final range = RegExp(
        r'^bytes=(\d+)-(\d+)$',
      ).firstMatch(headers['Range']!)!;
      final start = int.parse(range[1]!);
      final end = int.parse(range[2]!);
      return QuarkResponse(
        statusCode: 206,
        headers: {
          'content-range': ['bytes $start-$end/${bytes.length}'],
        },
        body: Stream.value(Uint8List.sublistView(bytes, start, end + 1)),
      );
    }

    final cookie = headers['Cookie'];
    final account = switch (cookie) {
      'session=verified' ||
      'session=verified-rotated' ||
      'session=verified-fresh' => accountA,
      'session=verified-other' => accountB,
      _ => null,
    };
    final bookKey = switch (cookie) {
      'session=local-legacy' ||
      'session=local-enrolled' ||
      'session=local-rotated' => localBook,
      _ => account,
    };
    final book = files[bookKey];
    final item = {
      'fid': fid,
      'file': true,
      'dir': false,
      'file_name': '同名漫画.cbz',
      'pdir_fid': '0',
      'updated_at': 1794096000000,
      if (book != null) 'size': book.length,
    };
    final Object data = switch (uri.path) {
      '/account/info' => {
        'success': true,
        'data': {
          'nickname': cookie == 'session=local-other-name' ? '另一个读者' : '同名读者',
          'uid': ?account,
        },
      },
      '/1/clouddrive/file/sort' => {
        'code': 0,
        'data': {
          'list': [if (book != null) item],
        },
      },
      '/1/clouddrive/file/info'
          when book != null && uri.queryParameters['fid'] == fid =>
        {'code': 0, 'data': item},
      '/1/clouddrive/file/download' when book != null => {
        'code': 0,
        'data': [
          {...item, 'download_url': 'https://$_cdn/$bookKey'},
        ],
      },
      _ => throw StateError('Unexpected Quark request'),
    };
    return QuarkResponse(
      statusCode: 200,
      body: Stream.value(utf8.encode(jsonEncode(data))),
    );
  }

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Quark without a UID creates separate local sources and cannot replace one',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry();
      final accounts = SourceAccounts(
        records: records,
        credentials: credentials,
        registry: registry,
        factory: CloudAccounts.runtime,
      );
      final cloud = CloudAccounts(
        accounts,
        quarkTransport: _QuarkLoginTransport.new,
      );
      addTearDown(cloud.dispose);
      addTearDown(() async {
        for (final row in records.all()) {
          await accounts.disconnect(row.id);
        }
      });

      expect(await cloud.connectQuark(cookie: 'session=first'), isTrue);
      final first = records.all().single;
      final firstCredential = credentials.data[first.credentialRef];
      expect(isLocalQuarkSource(first), isTrue);
      expect(registry.contains(first.id), isTrue);
      expect(first.displayName, '同名读者');
      expect(
        await cloud.connectQuark(cookie: 'session=second', reconnect: first.id),
        isFalse,
      );
      expect(records.all(), [first]);
      expect(credentials.data[first.credentialRef], same(firstCredential));

      expect(await cloud.connectQuark(cookie: 'session=second'), isTrue);
      final second = records.all().singleWhere((row) => row.id != first.id);
      expect(second.displayName, first.displayName);
      expect(second.accountId, isNot(first.accountId));
      expect(second.credentialRef, isNot(first.credentialRef));
      expect(credentials.data[first.credentialRef], same(firstCredential));

      expect(await cloud.connectQuark(cookie: 'session=verified'), isTrue);
      final verified = records.all().singleWhere(
        (row) => !isLocalQuarkSource(row),
      );
      expect(
        await cloud.connectQuark(
          cookie: 'session=second',
          reconnect: verified.id,
        ),
        isFalse,
      );
      expect(
        await cloud.connectQuark(
          cookie: 'session=verified',
          reconnect: verified.id,
        ),
        isTrue,
      );
      expect(records.all(), hasLength(3));
    },
    skip: !quarkEnabled ? 'Requires Quark Debug opt-in' : false,
  );

  test(
    'Quark local nickname and PIN can explicitly reconnect the existing library source',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final records = SqliteSourceAccountStore(db);
      final catalog = SqliteLibraryCatalog(db);
      final store = SqliteDocumentStore(db);
      final credentials = Credentials();
      final registry = SourceRegistry();
      final files = {_QuarkLoginTransport.localBook: remoteArchive(count: 2)};
      final accounts = SourceAccounts(
        records: records,
        credentials: credentials,
        registry: registry,
        factory: (record, bundle, session, _, _) {
          final api = QuarkApi(
            session: QuarkSession.restore(bundle.accessToken),
            requireVerifiedSession: true,
            transport: _QuarkLoginTransport(files: files),
          );
          return AccountRuntime(
            QuarkStorageSource(
              id: record.id,
              displayName: record.displayName,
              api: api,
              session: session,
            ),
            api.close,
          );
        },
      );
      const pin = '012345';
      const otherPin = '654321';
      final loginRequests = <Uri>[];
      final cloud = CloudAccounts(
        accounts,
        quarkTransport: () =>
            _QuarkLoginTransport(files: files, onRequest: loginRequests.add),
      );
      addTearDown(cloud.dispose);
      addTearDown(() async {
        for (final row in records.all()) {
          await accounts.disconnect(row.id);
        }
      });

      expect(await cloud.connectQuark(cookie: 'session=local-legacy'), isTrue);
      final legacy = records.all().single;
      expect(isLocalQuarkSource(legacy), isTrue);
      expect(legacy.quarkLoginKey, isNull);
      expect(legacy.quarkPinVerifier, isNull);
      final binding = SourceBinding(registry, registry.require(legacy.id));
      final token = CancellationController().token;
      final entries = await const BrowseDirectory().execute(
        binding,
        QuarkLocator.root,
        cancellation: token,
      );
      final original =
          (await AddRemotePublication(
                catalog: catalog,
                validateFirstPage: checkImage,
              ).execute(
                binding: binding,
                entry: entries.single,
                title: '同名漫画',
                newSeriesTitle: '本机夸克',
                cancellation: token,
              ))
              .entry;
      final id = original.document.id;
      final page = catalog.pagesForDocument(id)[1];
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: page.id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026, 11, 8),
        ),
      );
      await cloud.disconnect(legacy.id);
      expect(registry.contains(legacy.id), isFalse);
      expect(credentials.data, isEmpty);

      expect(
        await cloud.connectQuark(
          cookie: 'session=local-enrolled',
          reconnect: legacy.id,
          pin: pin,
        ),
        isFalse,
      );
      expect(records.all().single.quarkPinVerifier, isNull);
      expect(credentials.data, isEmpty);
      expect(
        await cloud.connectQuark(
          cookie: 'session=local-enrolled',
          reconnect: legacy.id,
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      final enrolled = records.all().single;
      expect(enrolled.id, legacy.id);
      expect(enrolled.accountId, legacy.accountId);
      expect(enrolled.credentialRef, legacy.credentialRef);
      expect(enrolled.quarkLoginKey, isNull);
      expect(isPortableQuarkPinVerifier(enrolled.quarkPinVerifier), isTrue);
      final enrolledCredential = credentials.data[legacy.credentialRef]!;
      expect(enrolledCredential.accessToken, contains('local-enrolled'));
      expect(enrolledCredential.accessToken, isNot(contains(pin)));
      final enrolledRuntime = registry.require(legacy.id);

      expect(
        await cloud.connectQuark(cookie: 'session=local-rotated', pin: pin),
        isFalse,
      );
      for (final (cookie, rejectedPin) in [
        ('session=local-rotated', otherPin),
        ('session=local-other-name', pin),
      ]) {
        expect(
          await cloud.connectQuark(
            cookie: cookie,
            reconnect: legacy.id,
            pin: rejectedPin,
            confirmLocalAccount: true,
          ),
          isFalse,
        );
      }
      expect(records.all().single.generation, enrolled.generation);
      expect(credentials.data[legacy.credentialRef], same(enrolledCredential));
      expect(registry.require(legacy.id), same(enrolledRuntime));

      expect(
        await cloud.connectQuark(
          cookie: 'session=local-rotated',
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      expect(records.all().single.id, legacy.id);
      expect(records.all().single.quarkPinVerifier, enrolled.quarkPinVerifier);
      final rotated = credentials.data[legacy.credentialRef]!;
      expect(rotated.accessToken, contains('local-rotated'));
      expect(registry.require(legacy.id), isNot(same(enrolledRuntime)));

      for (final (cookie, separatePin) in [
        ('session=local-same-name', otherPin),
        ('session=local-other-name', pin),
      ]) {
        expect(
          await cloud.connectQuark(
            cookie: cookie,
            pin: separatePin,
            confirmLocalAccount: true,
          ),
          isTrue,
        );
      }
      final verifiers = records
          .all()
          .map((row) => row.quarkPinVerifier)
          .toSet();
      expect(verifiers, hasLength(3));
      expect(verifiers.map(isPortableQuarkPinVerifier), everyElement(isTrue));
      expect(
        records.all().map((row) => row.quarkLoginKey),
        everyElement(isNull),
      );
      expect(records.all().map((row) => row.id).toSet(), hasLength(3));
      expect(credentials.data[legacy.credentialRef], same(rotated));
      expect(
        loginRequests.map((uri) => uri.path),
        everyElement(isIn(['/account/info', '/1/clouddrive/file/sort'])),
      );
      for (final uri in loginRequests.where(
        (uri) => uri.path.endsWith('/sort'),
      )) {
        expect(uri.queryParameters['pdir_fid'], '0');
        expect(uri.queryParameters['_size'], '1');
      }

      final reopened = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      ).execute(id);
      try {
        expect(reopened.documentPages[1].id, page.id);
        await checkImage(await reopened.readPage(1));
      } finally {
        await reopened.close();
      }
      final retained = catalog.browseDocument(id)!;
      expect(retained.replica!.id, original.replica!.id);
      expect(retained.replica!.sourceId, legacy.id);
      expect(retained.progress!.pageId, page.id);
      expect(retained.progress!.pageIndex, 1);
      expect(catalog.entries, hasLength(1));
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: !quarkEnabled ? 'Requires Quark Debug opt-in' : false,
  );

  test(
    'Quark legacy PIN migrates on the original device and reauthorizes on another',
    () async {
      ({
        CloudAccounts cloud,
        Credentials credentials,
        Records records,
        SourceRegistry registry,
      })
      device(Future<String> Function(String, String) legacyKey) {
        final records = Records();
        final credentials = Credentials();
        final registry = SourceRegistry();
        final accounts = SourceAccounts(
          records: records,
          credentials: credentials,
          registry: registry,
          factory: CloudAccounts.runtime,
        );
        final cloud = CloudAccounts(
          accounts,
          quarkLoginKey: legacyKey,
          quarkTransport: _QuarkLoginTransport.new,
        );
        addTearDown(cloud.dispose);
        addTearDown(() async {
          for (final row in records.all()) {
            await accounts.disconnect(row.id);
          }
        });
        return (
          cloud: cloud,
          credentials: credentials,
          records: records,
          registry: registry,
        );
      }

      const pin = '246801';
      const wrongPin = '135790';
      final legacyKey = 'a' * 64;
      final original = device((nickname, enteredPin) async {
        expect(nickname, '同名读者');
        return enteredPin == pin ? legacyKey : 'b' * 64;
      });
      final receiving = device((_, _) async {
        fail('The new device must never attempt to read the old HMAC key');
      });
      final time = DateTime.utc(2026, 11, 8);
      final old = SourceAccount(
        id: const SourceId('original-device-source'),
        provider: 'quark',
        accountId: 'local:${generateUuidV4()}',
        authProfileId: quarkLocalAuthProfileId,
        displayName: '同名读者',
        credentialRef: 'comicnotes/quark/original-credential',
        createdAt: time,
        updatedAt: time,
        lifecycle: SourceLifecycle.disconnected,
        quarkLoginKey: legacyKey,
        quarkPinVerifier: quarkLegacyPinVerifier,
      );
      original.records.save(old);
      expect(
        mergeQuarkSourceSyncConfigs(
          receiving.records,
          exportQuarkSourceSyncConfigs(original.records),
        ),
        1,
      );
      final placeholder = receiving.records.all().single;
      expect(placeholder.id, isNot(old.id));
      expect(placeholder.quarkPinVerifier, quarkLegacyPinVerifier);
      expect(receiving.cloud.rowStatus(placeholder), '等待原设备更新连接密码并同步');
      expect(
        await receiving.cloud.connectQuark(
          cookie: 'session=receiver-fixture',
          reconnect: placeholder.id,
          pin: pin,
          confirmLocalAccount: true,
        ),
        isFalse,
      );
      expect(receiving.credentials.data, isEmpty);

      expect(
        await original.cloud.connectQuark(
          cookie: 'session=origin-fixture',
          reconnect: old.id,
          pin: wrongPin,
          confirmLocalAccount: true,
        ),
        isFalse,
      );
      expect(original.credentials.data, isEmpty);
      expect(
        original.records.all().single.quarkPinVerifier,
        quarkLegacyPinVerifier,
      );
      expect(
        await original.cloud.connectQuark(
          cookie: 'session=origin-fixture',
          reconnect: old.id,
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      final migrated = original.records.all().single;
      expect(migrated.id, old.id);
      expect(migrated.quarkLoginKey, legacyKey);
      expect(isPortableQuarkPinVerifier(migrated.quarkPinVerifier), isTrue);
      expect(
        mergeQuarkSourceSyncConfigs(
          receiving.records,
          exportQuarkSourceSyncConfigs(original.records),
        ),
        1,
      );
      final portable = receiving.records.all().single;
      expect(portable.id, placeholder.id);
      expect(portable.quarkPinVerifier, migrated.quarkPinVerifier);
      expect(portable.quarkLoginKey, isNull);
      expect(receiving.cloud.rowStatus(portable), '未授权此设备');
      expect(receiving.registry.contains(placeholder.id), isFalse);
      expect(receiving.credentials.data, isEmpty);

      expect(
        await receiving.cloud.connectQuark(
          cookie: 'session=receiver-fixture',
          reconnect: placeholder.id,
          pin: wrongPin,
          confirmLocalAccount: true,
        ),
        isFalse,
      );
      expect(receiving.credentials.data, isEmpty);
      expect(receiving.registry.contains(placeholder.id), isFalse);
      expect(
        await receiving.cloud.connectQuark(
          cookie: 'session=receiver-fixture',
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      expect(receiving.records.all().single.id, placeholder.id);
      expect(receiving.registry.contains(placeholder.id), isTrue);
      expect(receiving.cloud.rowStatus(receiving.records.all().single), '已连接');
      expect(
        receiving.credentials.data[placeholder.credentialRef]!.accessToken,
        contains('receiver-fixture'),
      );
      expect(
        original.credentials.data[old.credentialRef]!.accessToken,
        contains('origin-fixture'),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: !quarkEnabled ? 'Requires Quark Debug opt-in' : false,
  );

  test(
    'Quark verified re-login reconnects the library to the same account and FID',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final records = SqliteSourceAccountStore(db);
      final catalog = SqliteLibraryCatalog(db);
      final store = SqliteDocumentStore(db);
      final credentials = Credentials();
      final registry = SourceRegistry();
      final files = {
        _QuarkLoginTransport.accountA: remoteArchive(count: 2),
        _QuarkLoginTransport.accountB: remoteArchive(count: 3),
      };
      final accounts = SourceAccounts(
        records: records,
        credentials: credentials,
        registry: registry,
        factory: (record, bundle, session, _, _) {
          final api = QuarkApi(
            session: QuarkSession.restore(bundle.accessToken),
            expectedAccountId: record.accountId,
            transport: _QuarkLoginTransport(files: files),
          );
          return AccountRuntime(
            QuarkStorageSource(
              id: record.id,
              displayName: record.displayName,
              api: api,
              session: session,
            ),
            api.close,
          );
        },
      );
      final cloud = CloudAccounts(
        accounts,
        quarkTransport: () => _QuarkLoginTransport(files: files),
      );
      addTearDown(cloud.dispose);
      addTearDown(() async {
        for (final account in records.all()) {
          await accounts.disconnect(account.id);
        }
      });
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      Future<RemoteImportResult> add(SourceId sourceId, String series) async {
        final source = registry.require(sourceId);
        final token = CancellationController().token;
        final binding = SourceBinding(registry, source);
        final entries = await const BrowseDirectory().execute(
          binding,
          QuarkLocator.root,
          cancellation: token,
        );
        return importer.execute(
          binding: binding,
          entry: entries.single,
          title: '同名漫画',
          newSeriesTitle: series,
          cancellation: token,
        );
      }

      expect(await cloud.connectQuark(cookie: 'session=verified'), isTrue);
      final a = records.all().single;
      final originalCredential = credentials.data[a.credentialRef];
      final initial = (await add(a.id, '账号甲')).entry;
      final id = initial.document.id;
      final page = catalog.pagesForDocument(id)[1];
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: page.id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026, 11, 8),
        ),
      );
      final oldRuntime = registry.require(a.id);
      expect(
        await cloud.connectQuark(
          cookie: 'session=verified-other',
          reconnect: a.id,
        ),
        isFalse,
      );
      expect(registry.require(a.id), same(oldRuntime));
      expect(credentials.data[a.credentialRef], same(originalCredential));

      await cloud.disconnect(a.id);
      expect(registry.contains(a.id), isFalse);
      expect(credentials.data, isEmpty);
      expect(
        await cloud.connectQuark(cookie: 'session=verified-other'),
        isTrue,
      );
      final b = records.all().singleWhere((row) => row.id != a.id);
      expect(b.displayName, a.displayName);
      expect(b.accountId, isNot(a.accountId));
      final other = (await add(b.id, '账号乙')).entry;
      expect(other.replica!.locator, initial.replica!.locator);
      expect(other.document.id, isNot(id));
      expect(other.document.pageCount, 3);
      await expectLater(
        opener.execute(id),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.unauthorized,
          ),
        ),
      );

      expect(
        await cloud.connectQuark(
          cookie: 'session=verified-rotated',
          reconnect: a.id,
        ),
        isTrue,
      );
      final restored = records.all().singleWhere((row) => row.id == a.id);
      expect(restored.accountId, a.accountId);
      expect(restored.credentialRef, a.credentialRef);
      expect(restored.lifecycle, SourceLifecycle.configured);
      expect(
        credentials.data[a.credentialRef],
        isNot(same(originalCredential)),
      );
      expect(registry.require(a.id), isNot(same(oldRuntime)));
      expect(registry.contains(b.id), isTrue);

      // A fresh login through the normal add-account flow also reuses A.
      final restoredRuntime = registry.require(a.id);
      expect(
        await cloud.connectQuark(cookie: 'session=verified-fresh'),
        isTrue,
      );
      expect(records.all().map((row) => row.id), unorderedEquals([a.id, b.id]));
      expect(registry.require(a.id), isNot(same(restoredRuntime)));

      final reopened = await opener.execute(id);
      try {
        expect(reopened.pageCount, 2);
        expect(reopened.documentPages[1].id, page.id);
        await checkImage(await reopened.readPage(1));
      } finally {
        await reopened.close();
      }
      final retained = catalog.browseDocument(id)!;
      expect(retained.replica!.id, initial.replica!.id);
      expect(retained.replica!.sourceId, a.id);
      expect(retained.progress!.pageId, page.id);
      expect(retained.progress!.pageIndex, 1);
      expect(catalog.entries, hasLength(2));
    },
    skip: !quarkEnabled ? 'Requires Quark Debug opt-in' : false,
  );

  test(
    'restores WebDAV and OneDrive separately from Baidu and revokes a disconnected source',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry();
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        debug: false,
      );
      addTearDown(controller.dispose);
      final now = DateTime.now().toUtc();
      final nutstore = await controller.accounts.connect(
        provider: 'nutstore',
        name: '漫画目录',
        bundle: CredentialBundle(
          accessToken: 'test-app-password',
          refreshToken: 'webdav',
          scope: 'webdav.read',
          accountId: 'reader@example.test',
          authProfileId: 'https://dav.jianguoyun.com/dav/',
          revision: 1,
          receivedAt: now,
          expiresAt: now.add(const Duration(hours: 1)),
        ),
        operation: CancellationController().token,
      );
      final oneDrive = await controller.accounts.connect(
        provider: 'onedrive',
        name: 'OneDrive',
        bundle: CredentialBundle(
          accessToken: 'test-access',
          refreshToken: 'test-refresh',
          scope: 'Files.Read offline_access',
          accountId: 'fixture-drive',
          authProfileId: '12345678-1234-1234-1234-123456789abc',
          revision: 1,
          receivedAt: now,
          expiresAt: now.add(const Duration(hours: 1)),
        ),
        operation: CancellationController().token,
      );
      final previousSession = SourceBinding(
        registry,
        registry.require(nutstore.id),
      );
      await controller.restore();
      expect(previousSession.check, throwsA(isA<SourceException>()));
      expect(registry.require(nutstore.id), isA<WebDavStorageSource>());
      expect(registry.require(oneDrive.id), isA<SessionStorageSource>());
      expect(controller.rows, isEmpty);
      expect(
        controller.cloud.rows(CloudSourceKind.nutstore).single.id,
        nutstore.id,
      );
      expect(
        controller.cloud.rows(CloudSourceKind.oneDrive).single.id,
        oneDrive.id,
      );
      await controller.cloud.disconnect(nutstore.id);
      expect(registry.contains(nutstore.id), isFalse);
      expect(credentials.data.containsKey(nutstore.credentialRef), isFalse);
      expect(registry.contains(oneDrive.id), isTrue);
      expect(
        records.rows[nutstore.id]?.lifecycle,
        SourceLifecycle.disconnected,
      );
      await controller.cloud.disconnect(oneDrive.id);
    },
  );
  test(
    'OneDrive launches a verified Microsoft URL through the desktop host',
    () async {
      final service = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => service.close(force: true));
      const url = 'https://www.microsoft.com/link';
      service.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'device_code': 'synthetic-device-code',
            'user_code': 'PUBLIC-CODE',
            'verification_uri': url,
            'expires_in': 60,
            'interval': 1,
          }),
        );
        await request.response.close();
      });
      final oauth = HttpOverrides.runWithHttpOverrides(
        () => OneDriveAuth(
          clientId: '00000000-0000-4000-8000-000000000001',
          loopbackPort: service.port,
        ),
        _LoopbackHttpOverrides(),
      );
      addTearDown(oauth.dispose);
      final accounts = AccountController(
        records: Records(),
        credentials: Credentials(),
        registry: SourceRegistry(),
        exchange: Exchange(),
      );
      addTearDown(accounts.dispose);
      accounts.cloud.challenge = await oauth.begin();
      const platform = MethodChannel('comicnotes/platform');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <(String, Object?)>[];
      messenger.setMockMethodCallHandler(platform, (call) async {
        calls.add((call.method, (call.arguments as Map)['url']));
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await accounts.cloud.openBrowser();
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await accounts.cloud.openBrowser();
      expect(calls, [
        ('openAuthorization', url),
        ('openOneDriveAuthorization', url),
      ]);
    },
  );

  test(
    'QR loads in app, web is explicit, cancel clears image and pending login',
    () async {
      var browsers = 0;
      final controller = AccountController(
        records: Records(),
        credentials: Credentials(),
        registry: SourceRegistry(),
        exchange: QrExchange(),
        debug: true,
        browser: (_) async {
          browsers++;
        },
        qrLoader: (_) async => Uint8List.fromList([1, 2, 3]),
      );
      addTearDown(controller.dispose);
      final pending = controller.connect();
      await Future<void>.delayed(Duration.zero);
      expect(controller.authorizationQr, [1, 2, 3]);
      expect(browsers, 0);
      await controller.openBrowser();
      expect(browsers, 1);
      controller.cancel();
      await pending;
      expect(controller.authorizationQr, isNull);
      expect(controller.authorization, isNull);
      expect(controller.busy, isFalse);
    },
  );
  test(
    'profile refresh updates saved name, checks identity and tolerates offline',
    () async {
      final records = Records();
      final exchange = Exchange();
      final controller = AccountController(
        records: records,
        credentials: Credentials(),
        registry: SourceRegistry(),
        exchange: exchange,
        debug: true,
      );
      addTearDown(controller.dispose);
      await controller.connect();
      await Future<void>.delayed(Duration.zero);
      exchange.profile = const ProviderIdentity('100', '更新的昵称');
      await controller.refreshProfiles();
      expect(records.all().single.displayName, '更新的昵称');
      expect(controller.rows.single.accountId, '100');
      exchange.profile = const ProviderIdentity('200', '其他账号');
      await controller.refreshProfiles();
      expect(records.all().single.displayName, '更新的昵称');
      exchange.profileFails = true;
      await controller.refreshProfiles();
      expect(records.all().single.enabled, isTrue);
      expect(records.all().single.displayName, '更新的昵称');
    },
  );
  test(
    'daily quick auth restores a personal Baidu account before any login',
    () async {
      final records = Records(), credentials = Credentials();
      final registry = SourceRegistry();
      final exchange = Exchange();
      final now = DateTime.utc(2026);
      final original = SourceAccount(
        id: const SourceId('legacy-baidu'),
        provider: 'baidu',
        accountId: '100',
        authProfileId: exchange.profileId,
        displayName: 'Existing account',
        credentialRef: 'comicnotes/baidu/legacy-baidu',
        lifecycle: SourceLifecycle.configured,
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final credential = CredentialBundle(
        accessToken: 'legacy-fixture-access',
        refreshToken: 'legacy-fixture-refresh',
        receivedAt: now,
        expiresAt: null,
        scope: 'basic netdisk',
        accountId: original.accountId,
        authProfileId: original.authProfileId,
        revision: 1,
      );
      records.save(original);
      await credentials.write(original.credentialRef, credential);

      const platform = MethodChannel('comicnotes/platform');
      const web = MethodChannel('comicnotes/web-authorization');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final started = <String>[];
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'closeAuthorization') return null;
        expect(call.method, 'cloudAuthLocalInstallAvailable');
        return true;
      });
      messenger.setMockMethodCallHandler(web, (call) async {
        if (call.method == 'start') {
          started.add(call.arguments['provider'] as String);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(web, null);
        messenger.setMockMethodCallHandler(platform, null);
      });
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: exchange,
        webAuthorization: await OpenListWebAuthorization.forLocalInstall(),
      );
      addTearDown(controller.dispose);
      await controller.restore();
      expect(controller.canQuickAuthorize, isTrue);
      expect(controller.canReconnect(original.id.value), isTrue);
      final existingSource = registry.require(original.id);
      expect(started, isEmpty);

      await controller.connect();
      expect(started, ['baidu']);
      expect(exchange.begins, 0);
      expect(registry.require(original.id), same(existingSource));
      expect(records.all().single.authProfileId, original.authProfileId);
      expect(records.all().single.credentialRef, original.credentialRef);
      expect(credentials.data, {original.credentialRef: credential});
    },
    skip: !Platform.isMacOS || !OpenListWebAuthorization.localInstallEnabled,
  );

  test('Baidu downloads use the registered account session', () async {
    final records = Records();
    final registry = SourceRegistry();
    final controller = AccountController(
      records: records,
      credentials: Credentials(),
      registry: registry,
      exchange: Exchange(),
      debug: true,
    );
    addTearDown(controller.dispose);
    await controller.connect();
    final id = records.all().single.id;
    final source = registry.require(id);
    expect(source.capabilities.randomAccess, isTrue);
    expect(source.capabilities.download, isTrue);
    final download = source as DownloadStorageSource;
    final locator = BaiduLocator.file('1');
    final cancellation = CancellationController()..cancel();
    final cancelled = isA<SourceException>().having(
      (error) => error.kind,
      'kind',
      SourceErrorKind.cancelled,
    );
    await expectLater(
      download.openDownload(locator, cancellation: cancellation.token),
      emitsError(cancelled),
    );

    await controller.accounts.disconnect(id);
    expect(registry.contains(id), isFalse);
    await expectLater(download.openDownload(locator), emitsError(cancelled));
  });

  test('Baidu Keychain retry preserves an in-flight 115 renewal', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final records = Records(), credentials = Credentials();
    final registry = SourceRegistry();
    final exchange = Exchange();
    final controller = AccountController(
      records: records,
      credentials: credentials,
      registry: registry,
      exchange: exchange,
      debug: true,
    );
    addTearDown(controller.dispose);
    await controller.connect();
    final baidu = records.all().single;
    credentials.error = AccountProblem.denied;
    await controller.restore();
    expect(registry.contains(baidu.id), isFalse);
    expect(controller.needsRecovery, isTrue);
    expect(controller.recoveryLabel, '允许读取本机登录信息');
    expect(controller.status, isNot(contains('恢复完成')));

    final pan115 = await _connectFixture115(controller);
    addTearDown(() => controller.accounts.disconnect(pan115.id));
    final runtime = registry.require(pan115.id) as SessionBoundSource;
    // A live 115 session can hold this durable marker until rotation commits.
    records.save(pan115.change(lifecycle: SourceLifecycle.repairRequired));
    const channel = MethodChannel('comicnotes/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'closeAuthorization') return null;
      expect(call.method, 'authorizeAccountCredentials');
      expect(call.arguments['keys'], [baidu.credentialRef]);
      credentials.error = null;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await controller.retry();
    expect(registry.contains(baidu.id), isTrue);
    expect(runtime.session.active, isTrue);
    expect(registry.require(pan115.id), same(runtime));
    expect(records.rows[pan115.id]?.lifecycle, SourceLifecycle.repairRequired);
    expect(controller.accounts.problems[pan115.id], isNull);
    expect(exchange.begins, 1);
    expect(controller.needsRecovery, isFalse);
    expect(controller.status, contains('已连接'));
  });

  test(
    'iPad unlock restores both accounts through the device Keychain',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final records = Records(), credentials = Credentials();
      final registry = SourceRegistry();
      final exchange = Exchange();
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: exchange,
        debug: true,
      );
      addTearDown(controller.dispose);
      await controller.connect();
      final baidu = records.all().single;
      final pan115 = await _connectFixture115(controller);
      addTearDown(() => controller.accounts.disconnect(pan115.id));
      credentials.error = AccountProblem.locked;
      await controller.restore();
      expect(registry.contains(baidu.id), isFalse);
      expect(registry.contains(pan115.id), isFalse);
      expect(controller.recoveryLabel, '解锁后重试');
      expect(controller.cloud.keychainRecoveryLabel, '解锁后重试');

      // The iPad bridge exposes credential reads without a desktop consent
      // command. An unhandled platform command would leave these rows offline.
      credentials.error = null;
      await controller.cloud.allowKeychainAccess(pan115);
      final runtime = registry.require(pan115.id);
      expect(registry.contains(baidu.id), isFalse);
      await controller.retry();
      expect(registry.contains(baidu.id), isTrue);
      expect(registry.require(pan115.id), same(runtime));
      expect(exchange.begins, 1);
      expect(controller.needsRecovery, isFalse);
    },
  );

  test(
    'C20 real controller connects restores and disconnects with safe presentation',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry([const LocalStorageSource()]);
      final exchange = Exchange();
      var browsers = 0;
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: exchange,
        debug: true,
        browser: (_) async {
          browsers++;
        },
      );
      addTearDown(controller.dispose);
      final snapshots = <String>[];
      controller.addListener(() {
        snapshots.add(
          '${controller.status} ${controller.rows.map((r) => r.status).join()} ${controller.authorization?.code}',
        );
      });
      await controller.connect();
      final row = records.all().single;
      expect(controller.status, '连接成功');
      controller.cancel(); // Closing an idle account sheet must retain success.
      expect(controller.status, '连接成功');
      expect(registry.contains(row.id), isTrue);
      expect(browsers, 0);
      expect(exchange.begins, 1);
      await controller.restore();
      expect(records.all().single.id, row.id);
      expect(registry.contains(row.id), isTrue);
      expect(exchange.begins, 1);
      await controller.disconnect(row.id.value);
      expect(registry.contains(row.id), isFalse);
      expect(credentials.data, isEmpty);
      await controller.restore();
      expect(registry.contains(row.id), isFalse);
      expect(registry.contains(const SourceId('local')), isTrue);
      for (final text in snapshots) {
        expect(text, isNot(contains('private-')));
      }
    },
  );
  test(
    'C17 controller startup locked store leaves local source available without browser',
    () async {
      final records = Records();
      final credentials = Credentials();
      final registry = SourceRegistry([const LocalStorageSource()]);
      var browsers = 0;
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: Exchange(),
        debug: true,
        browser: (_) async {
          browsers++;
        },
      );
      addTearDown(controller.dispose);
      await controller.connect();
      expect(browsers, 0);
      credentials.error = AccountProblem.locked;
      await controller.restore();
      expect(browsers, 0); // Restore never opens another login window.
      expect(controller.rows.single.status, contains('Keychain 已锁定'));
      expect(registry.contains(const SourceId('local')), isTrue);
      expect(credentials.data, isNotEmpty);
    },
  );
}

class _LoopbackHttpOverrides extends HttpOverrides {}
