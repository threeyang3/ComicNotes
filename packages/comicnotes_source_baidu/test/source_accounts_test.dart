import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'fixtures.dart';
import 'auth_lifecycle_test.dart' show bundle, problem;

class MemoryAccounts implements SourceAccountStore {
  final rows = <SourceId, SourceAccount>{};
  SourceLifecycle? failState;
  @override
  List<SourceAccount> all() => rows.values.toList();
  @override
  void save(SourceAccount a) {
    if (a.lifecycle == failState)
      throw StateError('synthetic database failure');
    rows[a.id] = a;
  }
}

class FakeCredentials implements CredentialStore {
  final values = <String, CredentialBundle>{};
  AccountProblem? readError, writeError, deleteError;
  Completer<void>? writing, continueWrite;
  int writes = 0, deletes = 0;
  Future<void> Function(String)? beforeRead;
  @override
  Future<CredentialBundle?> read(String key) async {
    await beforeRead?.call(key);
    if (readError != null) throw AccountException(readError!);
    return values[key];
  }

  @override
  Future<void> write(String key, CredentialBundle value) async {
    writes++;
    if (writeError != null) throw AccountException(writeError!);
    writing?.complete();
    if (continueWrite != null) await continueWrite!.future;
    values[key] = CredentialBundle.decode(value.encode());
  }

  @override
  Future<void> delete(String key) async {
    deletes++;
    if (deleteError != null) throw AccountException(deleteError!);
    values.remove(key);
  }
}

class TestStorage implements StorageSource {
  TestStorage(this.id, this.bytes);
  @override
  final SourceId id;
  final Uint8List bytes;
  @override
  String get displayName => 'Synthetic';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(randomAccess: true);
  @override
  Future<List<SourceEntry>> list(
    SourceLocator l, {
    CancellationToken? cancellation,
  }) async => [];
  @override
  Future<SourceStat> stat(
    SourceLocator l, {
    CancellationToken? cancellation,
  }) async =>
      SourceStat(locator: l, kind: SourceEntryKind.file, size: bytes.length);
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator l, {
    CancellationToken? cancellation,
  }) async => TestData(bytes);
}

class TestData implements RandomAccessDataSource {
  TestData(this.bytes);
  final Uint8List bytes;
  @override
  String get identifier => 'fixture';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int o, int n) async =>
      Uint8List.sublistView(bytes, o, (o + n).clamp(0, bytes.length));
  @override
  Future<void> close() async {}
}

void main() {
  late MemoryAccounts records;
  late FakeCredentials credentials;
  late SourceRegistry registry;
  late SourceAccounts accounts;
  late Uint8List archive;
  late Future<void> Function(CredentialBundle) save;
  late Future<void> Function() repair;
  late SourceSession session;
  AccountRuntime factory(
    SourceAccount a,
    CredentialBundle b,
    SourceSession s,
    Future<void> Function(CredentialBundle) commit,
    Future<void> Function() mark,
  ) {
    session = s;
    save = commit;
    repair = mark;
    return AccountRuntime(
      SessionStorageSource(TestStorage(a.id, archive), s),
      () {},
    );
  }

  setUp(() {
    records = MemoryAccounts();
    credentials = FakeCredentials();
    registry = SourceRegistry([const LocalStorageSource()]);
    archive = Uint8List.fromList(
      ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.bytes('page.png', fixturePage(1))),
      ),
    );
    accounts = SourceAccounts(
      records: records,
      credentials: credentials,
      registry: registry,
      factory: factory,
    );
  });
  Future<SourceAccount> connect({
    String provider = 'baidu',
    CredentialBundle? value,
    SourceId? reconnect,
    CancellationController? controller,
    bool replaceVerifiedBaiduProfile = false,
  }) => accounts.connect(
    provider: provider,
    name: 'Synthetic',
    bundle: value ?? bundle(DateTime.utc(2026)),
    operation: (controller ?? CancellationController()).token,
    reconnect: reconnect,
    replaceVerifiedBaiduProfile: replaceVerifiedBaiduProfile,
  );
  test(
    'verified profile switch keeps SQLite source id and rolls back failed storage',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final sqlite = SqliteSourceAccountStore(db);
      accounts = SourceAccounts(
        records: sqlite,
        credentials: credentials,
        registry: registry,
        factory: factory,
      );
      final first = await connect();
      final next = CredentialBundle(
        accessToken: 'synthetic-web-access',
        refreshToken: 'synthetic-web-refresh',
        receivedAt: DateTime.utc(2026),
        expiresAt: null,
        scope: '',
        accountId: first.accountId,
        authProfileId: 'openlist:baiduyun_go',
        revision: 1,
      );
      final firstSource = registry.require(first.id);
      credentials.writeError = AccountProblem.writeFailed;
      await expectLater(
        connect(
          value: next,
          reconnect: first.id,
          replaceVerifiedBaiduProfile: true,
        ),
        problem(AccountProblem.writeFailed),
      );
      expect(registry.require(first.id), same(firstSource));
      expect(sqlite.all().single.authProfileId, first.authProfileId);
      expect(credentials.values.keys, [first.credentialRef]);
      credentials.writeError = null;
      final upgraded = await connect(
        value: next,
        reconnect: first.id,
        replaceVerifiedBaiduProfile: true,
      );
      expect(upgraded.id, first.id);
      expect(upgraded.authProfileId, next.authProfileId);
      expect(sqlite.all().single.credentialRef, upgraded.credentialRef);
      expect(credentials.values.keys, [upgraded.credentialRef]);
      await accounts.restore();
      expect(registry.contains(first.id), isTrue);
    },
  );
  test(
    'failed reauthorization preserves the renewal intent and active session',
    () async {
      final first = await connect();
      final firstSource = registry.require(first.id);
      final firstSession = session;
      final commitRenewal = save;
      final original = credentials.values[first.credentialRef]!;
      final renewed = CredentialBundle(
        accessToken: 'synthetic-renewed-access',
        refreshToken: 'synthetic-renewed-refresh',
        receivedAt: original.receivedAt,
        expiresAt: original.expiresAt,
        scope: original.scope,
        accountId: original.accountId,
        authProfileId: original.authProfileId,
        revision: original.revision + 1,
      );
      await repair();
      credentials.writeError = AccountProblem.writeFailed;
      await expectLater(
        connect(reconnect: first.id),
        problem(AccountProblem.writeFailed),
      );
      expect(records.all().single.lifecycle, SourceLifecycle.repairRequired);
      expect(registry.require(first.id), same(firstSource));
      expect(firstSession.check, returnsNormally);
      expect(credentials.values, {first.credentialRef: original});

      final restarted = SourceAccounts(
        records: records,
        credentials: credentials,
        registry: SourceRegistry(),
        factory: factory,
      );
      await restarted.restore();
      expect(restarted.problems[first.id], AccountProblem.repairRequired);
      expect(restarted.registry.contains(first.id), isFalse);

      credentials.writeError = null;
      await commitRenewal(renewed);
      expect(records.all().single.lifecycle, SourceLifecycle.configured);
      expect(credentials.values.keys, [first.credentialRef]);
      expect(
        credentials.values[first.credentialRef]!.revision,
        renewed.revision,
      );
    },
  );
  test(
    'R2 disconnect of a later restore row never registers it again',
    () async {
      final a = await connect();
      final b = await connect(
        value: bundle(DateTime.utc(2026)).copyForTest('200'),
      );
      final c = await connect(
        value: bundle(DateTime.utc(2026)).copyForTest('300'),
      );
      final readingA = Completer<void>(), releaseA = Completer<void>();
      final readingC = Completer<void>(), releaseC = Completer<void>();
      credentials.beforeRead = (key) async {
        if (key == a.credentialRef) {
          readingA.complete();
          await releaseA.future;
        }
        if (key == c.credentialRef) {
          readingC.complete();
          await releaseC.future;
        }
      };
      final restoring = accounts.restore();
      await readingA.future;
      final disconnecting = accounts.disconnect(b.id);
      expect(registry.contains(b.id), isFalse);
      releaseA.complete();
      await readingC.future;
      // Disconnect is still queued behind C: inspect the vulnerable window.
      final resurrected = registry.contains(b.id);
      releaseC.complete();
      await restoring;
      await disconnecting;
      expect(resurrected, isFalse);
      expect(registry.contains(b.id), isFalse);
    },
  );
  test(
    'R2 queued restore cannot resurrect a source disconnected before it starts',
    () async {
      final a = await connect();
      final saveA = save;
      final b = await connect(
        value: bundle(DateTime.utc(2026)).copyForTest('200'),
      );
      final c = await connect(
        value: bundle(DateTime.utc(2026)).copyForTest('300'),
      );
      credentials.writing = Completer<void>();
      credentials.continueWrite = Completer<void>();
      final saving = saveA(credentials.values[a.credentialRef]!);
      await credentials.writing!.future;
      final readingC = Completer<void>(), releaseC = Completer<void>();
      credentials.beforeRead = (key) async {
        if (key == c.credentialRef) {
          readingC.complete();
          await releaseC.future;
        }
      };
      final restoring = accounts.restore();
      final disconnecting = accounts.disconnect(b.id);
      expect(registry.contains(b.id), isFalse);
      credentials.continueWrite!.complete();
      await saving;
      await readingC.future;
      final resurrected = registry.contains(b.id);
      releaseC.complete();
      await restoring;
      await disconnecting;
      expect(resurrected, isFalse);
      expect(registry.contains(b.id), isFalse);
      expect(credentials.values.containsKey(b.credentialRef), isFalse);
      expect(records.rows[b.id]!.lifecycle, SourceLifecycle.disconnected);
    },
  );
  test(
    'R2 failed disconnect cleanup does not block explicit reauthorization',
    () async {
      final original = await connect();
      credentials.deleteError = AccountProblem.deleteFailed;
      await expectLater(
        accounts.disconnect(original.id),
        problem(AccountProblem.deleteFailed),
      );
      await accounts.restore();
      expect(registry.contains(original.id), isFalse);
      final reauthorized = await connect(reconnect: original.id);
      expect(reauthorized.id, original.id);
      expect(reauthorized.lifecycle, SourceLifecycle.configured);
      await accounts.restore();
      expect(registry.contains(original.id), isTrue);
    },
  );
  for (final error in [
    AccountProblem.corrupt,
    AccountProblem.locked,
    AccountProblem.denied,
  ]) {
    test('N1 same-account reauthorization handles $error explicitly', () async {
      final original = await connect();
      credentials.readError = error;
      final writes = credentials.writes;
      if (error == AccountProblem.corrupt) {
        final restored = await connect(reconnect: original.id);
        expect(restored.id, original.id);
        expect(restored.lifecycle, SourceLifecycle.configured);
        expect(credentials.writes, writes + 1);
        expect(registry.contains(original.id), isTrue);
      } else {
        await expectLater(connect(reconnect: original.id), problem(error));
        expect(credentials.writes, writes);
      }
    });
  }
  test('C10 stable source identity and account/profile separation', () async {
    final first = await connect();
    final again = await connect();
    expect(again.id, first.id);
    final base = bundle(DateTime.utc(2026));
    for (final binding in [
      ('200', base.authProfileId),
      ('100', 'development:other'),
    ]) {
      final other = await connect(
        value: CredentialBundle(
          accessToken: base.accessToken,
          refreshToken: base.refreshToken,
          receivedAt: base.receivedAt,
          expiresAt: base.expiresAt,
          scope: base.scope,
          accountId: binding.$1,
          authProfileId: binding.$2,
          revision: 1,
        ),
      );
      expect(other.id, isNot(first.id));
      expect(other.credentialRef, isNot(first.credentialRef));
    }
    expect(records.all(), hasLength(3));
    expect(credentials.values, hasLength(3));
    expect(records.all().any((r) => r.id.value == 'baidu-netdisk'), isFalse);
  });
  test('C11 reconnect A as B is refused without overwriting A', () async {
    final first = await connect();
    final original = credentials.values[first.credentialRef]!;
    final other = CredentialBundle(
      accessToken: 'B',
      refreshToken: 'B',
      receivedAt: original.receivedAt,
      expiresAt: original.expiresAt,
      scope: original.scope,
      accountId: '200',
      authProfileId: original.authProfileId,
      revision: 1,
    );
    await expectLater(
      connect(value: other, reconnect: first.id),
      problem(AccountProblem.accountMismatch),
    );
    expect(credentials.writes, 1);
    expect(registry.contains(first.id), isTrue);
  });
  test(
    'C02 cancelled reconnect before commit leaves original binding',
    () async {
      final first = await connect();
      final controller = CancellationController()..cancel();
      await expectLater(
        connect(reconnect: first.id, controller: controller),
        throwsA(isA<SourceException>()),
      );
      expect(credentials.writes, 1);
      expect(registry.contains(first.id), isTrue);
    },
  );
  test(
    'failed SQLite commit disposes the candidate before activation',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final sqlite = SqliteSourceAccountStore(db);
      final prepared = <SourceSession>[];
      final activated = <SourceSession>[];
      final disposed = <SourceSession>[];
      accounts = SourceAccounts(
        records: sqlite,
        credentials: credentials,
        registry: registry,
        factory: (account, _, session, _, _) {
          prepared.add(session);
          return AccountRuntime(
            SessionStorageSource(TestStorage(account.id, archive), session),
            () => disposed.add(session),
            onRegister: () => activated.add(session),
          );
        },
      );
      final first = await connect();
      final original = prepared.single;
      final originalSource = registry.require(first.id);
      final originalPair = credentials.values[first.credentialRef]!;
      db.execute('''
      CREATE TRIGGER reject_reauthorization
      BEFORE UPDATE OF credential_ref ON source_accounts
      WHEN NEW.credential_ref != OLD.credential_ref
      BEGIN SELECT RAISE(ABORT, 'synthetic final save failure'); END
    ''');
      final replacement = bundle(DateTime.utc(2026), revision: 2);
      await expectLater(
        connect(reconnect: first.id, value: replacement),
        throwsA(isA<SqliteException>()),
      );
      expect(prepared, hasLength(2));
      final rejected = prepared.last;
      expect(rejected.active, isFalse);
      expect(disposed, [rejected]);
      expect(activated, [original]);
      expect(original.active, isTrue);
      expect(registry.require(first.id), same(originalSource));
      expect(sqlite.all().single.credentialRef, first.credentialRef);
      expect(credentials.values, {first.credentialRef: originalPair});

      db.execute('DROP TRIGGER reject_reauthorization');
      final updated = await connect(reconnect: first.id, value: replacement);
      expect(prepared, hasLength(3));
      final committed = prepared.last;
      expect(activated, [original, committed]);
      expect(disposed, [rejected, original]);
      expect(original.active, isFalse);
      expect(committed.active, isTrue);
      expect(registry.require(first.id), isNot(same(originalSource)));
      expect(updated.id, first.id);
      expect(credentials.values.keys, [updated.credentialRef]);
    },
  );
  for (final (provider, profile) in [
    ('baidu', 'development:fixture'),
    ('115', 'openlist:115cloud_go'),
  ]) {
    test(
      '$provider keeps the original source when its new runtime fails',
      () async {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final sqlite = SqliteSourceAccountStore(db);
        SourceSession? rejectedSession;
        accounts = SourceAccounts(
          records: sqlite,
          credentials: credentials,
          registry: registry,
          factory: (account, bundle, session, commit, mark) {
            if (bundle.revision == 2) {
              rejectedSession = session;
              throw StateError('synthetic runtime initialization failure');
            }
            return factory(account, bundle, session, commit, mark);
          },
        );
        final now = DateTime.utc(2026);
        final first = await connect(
          provider: provider,
          value: bundle(now, authProfileId: profile),
        );
        final originalSource = registry.require(first.id);
        final originalSession = session;
        final originalPair = credentials.values[first.credentialRef]!;
        final events = <bool>[];
        final subscription = registry.changes.listen(
          (_) => events.add(registry.contains(first.id)),
        );
        addTearDown(subscription.cancel);

        await expectLater(
          connect(
            provider: provider,
            reconnect: first.id,
            value: bundle(now, revision: 2, authProfileId: profile),
          ),
          throwsStateError,
        );
        final stored = sqlite.all().single;
        expect(stored.id, first.id);
        expect(stored.lifecycle, SourceLifecycle.configured);
        expect(stored.generation, first.generation);
        expect(stored.credentialRef, first.credentialRef);
        expect(credentials.values, {first.credentialRef: originalPair});
        expect(events, isEmpty);
        expect(registry.require(first.id), same(originalSource));
        expect(originalSession.active, isTrue);
        expect(rejectedSession!.active, isFalse);
      },
    );

    test(
      '$provider immediate disconnect prevents queued reauthorization',
      () async {
        final now = DateTime.utc(2026);
        final first = await connect(
          provider: provider,
          value: bundle(now, authProfileId: profile),
        );
        final originalSession = session;
        final initialWrites = credentials.writes;
        final events = <bool>[];
        final subscription = registry.changes.listen(
          (_) => events.add(registry.contains(first.id)),
        );
        addTearDown(subscription.cancel);

        final reconnecting = connect(
          provider: provider,
          reconnect: first.id,
          value: bundle(now, revision: 2, authProfileId: profile),
        ).then<Object>((row) => row, onError: (Object error) => error);
        final disconnecting = accounts.disconnect(first.id);
        expect(registry.contains(first.id), isFalse);
        expect(originalSession.active, isFalse);
        final reconnectResult = await reconnecting;
        await disconnecting;

        expect(records.all().single.lifecycle, SourceLifecycle.disconnected);
        expect(registry.contains(first.id), isFalse);
        expect(credentials.values, isEmpty);
        expect(
          [events, credentials.writes],
          [
            [false],
            initialWrites,
          ],
        );
        expect(
          reconnectResult,
          isA<AccountException>().having(
            (error) => error.problem,
            'problem',
            AccountProblem.cancelled,
          ),
        );
      },
    );

    test(
      'C02 $provider keeps the active binding until reauthorization commits',
      () async {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final sqlite = SqliteSourceAccountStore(db);
        accounts = SourceAccounts(
          records: sqlite,
          credentials: credentials,
          registry: registry,
          factory: factory,
        );
        final now = DateTime.utc(2026);
        final first = await connect(
          provider: provider,
          value: bundle(now, authProfileId: profile),
        );
        final firstSource = registry.require(first.id);
        final firstSession = session;
        final before = credentials.values[first.credentialRef]!;
        final controller = CancellationController();
        credentials.writing = Completer();
        credentials.continueWrite = Completer();
        final replacement = bundle(now, revision: 2, authProfileId: profile);
        final pending = connect(
          provider: provider,
          reconnect: first.id,
          controller: controller,
          value: replacement,
        );
        final assertion = expectLater(pending, throwsA(isA<SourceException>()));
        await credentials.writing!.future;
        final remainedAvailable = registry.contains(first.id);
        controller.cancel();
        final barrier = credentials.continueWrite!;
        credentials.writing = null;
        credentials.continueWrite = null;
        barrier.complete();
        await assertion;
        expect(remainedAvailable, isTrue);
        expect(credentials.values, {first.credentialRef: before});
        expect(registry.require(first.id), same(firstSource));
        expect(firstSession.check, returnsNormally);
        expect(sqlite.all().single.lifecycle, SourceLifecycle.configured);

        final committed = await connect(
          provider: provider,
          reconnect: first.id,
          value: replacement,
        );
        expect(committed.id, first.id);
        expect(committed.credentialRef, isNot(first.credentialRef));
        expect(sqlite.all().single.credentialRef, committed.credentialRef);
        expect(credentials.values.keys, [committed.credentialRef]);
        expect(firstSession.active, isFalse);
        expect(registry.require(first.id), isNot(same(firstSource)));
      },
    );
  }
  test(
    'C09 disconnect serializes after in-progress refresh write and cannot resurrect',
    () async {
      final first = await connect();
      credentials.writing = Completer();
      credentials.continueWrite = Completer();
      final pending = save(bundle(DateTime.utc(2026), revision: 2));
      final assertion = expectLater(pending, throwsA(isA<SourceException>()));
      await credentials.writing!.future;
      final disconnected = accounts.disconnect(first.id);
      expect(session.active, isFalse);
      expect(registry.contains(first.id), isFalse);
      credentials.continueWrite!.complete();
      await assertion;
      await disconnected;
      expect(credentials.values, isEmpty);
      expect(records.all().single.lifecycle, SourceLifecycle.disconnected);
    },
  );
  test(
    'C09 disconnect during initial connect prevents late registration',
    () async {
      credentials.writing = Completer();
      credentials.continueWrite = Completer();
      final pending = connect();
      final assertion = expectLater(pending, problem(AccountProblem.cancelled));
      await credentials.writing!.future;
      final id = records.all().single.id;
      final disconnected = accounts.disconnect(id);
      credentials.continueWrite!.complete();
      await assertion;
      await disconnected;
      expect(registry.contains(id), isFalse);
      expect(credentials.values, isEmpty);
    },
  );
  test(
    'C13 crash after pending intent with no credential is recoverable missing',
    () async {
      credentials.writeError = AccountProblem.writeFailed;
      await expectLater(connect(), problem(AccountProblem.writeFailed));
      expect(records.all().single.lifecycle, SourceLifecycle.pending);
      credentials.writeError = null;
      await accounts.restore();
      expect(accounts.problems.values, [AccountProblem.missing]);
      expect(registry.sources, hasLength(1));
    },
  );
  test(
    'C13 crash after Keychain before configured record recovers exactly once',
    () async {
      records.failState = SourceLifecycle.configured;
      await expectLater(connect(), throwsStateError);
      expect(credentials.values, hasLength(1));
      expect(records.all().single.lifecycle, SourceLifecycle.pending);
      records.failState = null;
      await accounts.restore();
      await accounts.restore();
      expect(records.all().single.lifecycle, SourceLifecycle.configured);
      expect(registry.sources, hasLength(2));
    },
  );
  for (final (provider, profile) in [
    ('baidu', 'development:fixture'),
    ('115', 'openlist:115cloud_go'),
  ]) {
    test('C08 $provider cold restore never reads an uncertain pair', () async {
      final work = await Directory.systemTemp.createTemp('source-restore-');
      addTearDown(() => work.delete(recursive: true));
      final path = '${work.path}/accounts.sqlite';
      final db = sqlite3.open(path);
      late final SourceAccount first;
      try {
        accounts = SourceAccounts(
          records: SqliteSourceAccountStore(db),
          credentials: credentials,
          registry: registry,
          factory: factory,
        );
        first = await connect(
          provider: provider,
          value: bundle(DateTime.utc(2026), authProfileId: profile),
        );
        await repair();
        session.revoke();
      } finally {
        db.dispose();
      }

      final reopened = sqlite3.open(path);
      addTearDown(reopened.dispose);
      final stored = SqliteSourceAccountStore(reopened);
      var credentialReads = 0;
      credentials.beforeRead = (_) async => credentialReads++;
      final restarted = SourceAccounts(
        records: stored,
        credentials: credentials,
        registry: SourceRegistry(),
        factory: factory,
      );
      await restarted.restore();
      expect(stored.all().single.lifecycle, SourceLifecycle.repairRequired);
      expect(restarted.problems[first.id], AccountProblem.repairRequired);
      expect(restarted.registry.contains(first.id), isFalse);
      expect(credentialReads, 0);
      expect(credentials.values[first.credentialRef]!.revision, 1);
    });
  }
  test(
    'C14 delete failure stays disabled through restart then retries cleanup',
    () async {
      final first = await connect();
      credentials.deleteError = AccountProblem.deleteFailed;
      await expectLater(
        accounts.disconnect(first.id),
        problem(AccountProblem.deleteFailed),
      );
      await accounts.restore();
      expect(registry.contains(first.id), isFalse);
      expect(records.all().single.enabled, isFalse);
      expect(credentials.values, hasLength(1));
      credentials.deleteError = null;
      await accounts.restore();
      expect(credentials.values, isEmpty);
      expect(records.all().single.lifecycle, SourceLifecycle.disconnected);
    },
  );
  for (final error in [
    AccountProblem.locked,
    AccountProblem.denied,
    AccountProblem.corrupt,
  ]) {
    test(
      'C16 C17 $error preserves credentials and Local Source during restore',
      () async {
        final first = await connect();
        credentials.readError = error;
        await accounts.restore();
        expect(accounts.problems[first.id], error);
        expect(registry.contains(const SourceId('local')), isTrue);
        expect(credentials.values, hasLength(1));
      },
    );
  }
  test(
    'C19 cached document rejects page reads after disconnect; catalog retained',
    () async {
      final first = await connect();
      const id = DocumentId('document');
      final replica = DocumentReplica(
        id: const DocumentReplicaId('replica'),
        documentId: id,
        sourceId: first.id,
        locator: SourceLocator('file:1'),
        kind: DocumentReplicaKind.remote,
      );
      final store = MemoryDocumentStore(
        documents: [Document(id: id, format: DocumentFormat.cbz, pageCount: 1)],
        replicas: [replica],
      );
      final catalog = MemoryLibraryCatalog();
      final opened = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      ).execute(id);
      await opened.readPage(0);
      catalog.saveDocumentPages(id, opened.documentPages);
      await accounts.disconnect(first.id);
      await expectLater(opened.readPage(0), throwsA(isA<SourceException>()));
      expect(store.documentById(id), isNotNull);
      expect(catalog.pagesForDocument(id), hasLength(1));
      expect(store.replicasForDocument(id).single.id, replica.id);
      await opened.close();
    },
  );
  test('C15 v4 migration preserves existing data and source records reopen', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE want_to_read_series');
    db.execute('DROP TABLE source_accounts');
    db.execute('DROP TABLE offline_operations');
    for (final table in [
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'download_queue_items',
      'comic_scan_reports',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    db.execute('DROP INDEX IF EXISTS documents_companion_identity');
    db.execute('DROP TABLE IF EXISTS document_companion_publications');
    db.execute('DROP TABLE IF EXISTS document_companion_identities');
    db.execute('ALTER TABLE publications DROP COLUMN full_title');
    db.execute('ALTER TABLE publications DROP COLUMN custom_display_title');
    db.execute('ALTER TABLE documents DROP COLUMN original_filename');
    db.execute('PRAGMA user_version=4');
    db.execute(
      "INSERT INTO documents (id,format,title,page_count,fingerprint,created_at,updated_at) VALUES ('document','cbz','fixture',1,NULL,'2026-01-01','2026-01-01')",
    );
    db.execute(
      "INSERT INTO document_pages VALUES ('document','page',0,'fixture',NULL,NULL)",
    );
    db.execute(
      "INSERT INTO reading_progress VALUES ('document','page',0,'2026-01-01',0)",
    );
    db.execute(
      "INSERT INTO annotations (id,document_id,page_id,publication_id,page_index,kind,body,region_left,region_top,region_right,region_bottom,style_json,coordinate_space_version,tags_json,created_at,updated_at) VALUES ('note','document','page',NULL,0,'text','keep',NULL,NULL,NULL,NULL,'{}',1,'[]','2026-01-01','2026-01-01')",
    );
    final store = SqliteSourceAccountStore(db);
    final first = await connect();
    store.save(first);
    final restored = SqliteSourceAccountStore(db).all().single;
    expect(restored.id, first.id);
    store.save(
      first.change(lifecycle: SourceLifecycle.disconnected, enabled: false),
    );
    expect(
      db.select('SELECT page_id FROM document_pages').single['page_id'],
      'page',
    );
    expect(
      db.select('SELECT page_id FROM reading_progress').single['page_id'],
      'page',
    );
    expect(db.select('SELECT body FROM annotations').single['body'], 'keep');
    expect(db.select('SELECT id FROM documents').single['id'], 'document');
    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    final columns = db
        .select('PRAGMA table_info(source_accounts)')
        .map((r) => r['name']);
    for (final secret in [
      'access_token',
      'refresh_token',
      'client_secret',
      'device_code',
      'dlink',
    ]) {
      expect(columns, isNot(contains(secret)));
    }
  });
}

extension on CredentialBundle {
  CredentialBundle copyForTest(String account) => CredentialBundle(
    accessToken: accessToken,
    refreshToken: refreshToken,
    scope: scope,
    receivedAt: receivedAt,
    expiresAt: expiresAt,
    accountId: account,
    authProfileId: authProfileId,
    revision: revision,
  );
}
