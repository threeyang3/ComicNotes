import 'dart:async';
import 'dart:convert';

import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_progress.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_library.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cloud_fixtures.dart';

final _session = (
  accountId: '0dfb5072-7f30-436d-a886-b38c3780e5aa',
  username: 'reader',
  token: 'd' * 64,
  expiresAt: DateTime.now()
      .add(const Duration(days: 30))
      .millisecondsSinceEpoch,
);

const _email = 'reader@example.invalid';
const _code = '001234';
final _here = (
  id: 'a' * 32,
  platform: 'macos',
  createdAt: 10,
  expiresAt: 20,
  current: true,
);
final _other = (
  id: 'b' * 32,
  platform: 'ios',
  createdAt: 10,
  expiresAt: 20,
  current: false,
);

class _Api extends Fake implements CloudApi {
  _Api([this.origin = 'https://account.example.org']);
  @override
  final String origin;
  int restores = 0, reads = 0, signIns = 0, exits = 0;
  bool offline = false;
  String? restoreError, readError, writeError;
  final writes = <List<Map<String, Object>>>[];
  List<Map<String, Object?>> remote = [];
  Completer<void>? waitForRead, waitForWrite;
  void Function()? onWrite;

  int probes = 0, resets = 0, securityReads = 0;
  String? securityError, email;
  final revoked = <String>[];
  final codes = <(String, String?, String?, String?)>[];
  Completer<void>? waitForOptions;

  @override
  Future<CloudOptions> loadOptions() async {
    probes++;
    await waitForOptions?.future;
    if (offline) throw const CloudApiException('unavailable');
    return (emailEnabled: true, inviteRequired: false);
  }

  @override
  Future<void> requestCode(
    String purpose,
    String email, {
    String? invite,
    String? password,
    String? token,
  }) async {
    codes.add((purpose, invite, password, token));
    if (offline) throw const CloudApiException('emailUnavailable');
  }

  @override
  Future<CloudSession> registerEmail(
    String username,
    String password,
    String invite,
    String email,
    String code,
  ) async {
    expect((username, invite, code), ('reader', 'invite', _code));
    return signIn(username, password);
  }

  @override
  Future<CloudSession> signInWithCode(String email, String code) async {
    if (code != _code) throw const CloudApiException('invalidCode');
    return _session;
  }

  @override
  Future<void> resetPassword(String email, String code, String password) async {
    if (code != _code) throw const CloudApiException('invalidCode');
    resets++;
  }

  @override
  Future<CloudSecurity> loadSecurity(String token) async {
    securityReads++;
    if (securityError case final code?) throw CloudApiException(code);
    return (email: email, devices: [_here, if (email == null) _other]);
  }

  @override
  Future<void> bindEmail(
    String token,
    String email,
    String code,
    String password,
  ) async {
    if (token != _session.token) throw const CloudApiException('expired');
    if (code != _code) throw const CloudApiException('invalidCode');
    this.email = email;
  }

  @override
  Future<void> revokeDevice(String token, String id) async {
    if (token != _session.token) throw const CloudApiException('expired');
    revoked.add(id);
  }

  @override
  Future<CloudSession> signIn(String username, String password) async {
    signIns++;
    return _session;
  }

  @override
  Future<CloudSession> register(
    String username,
    String password,
    String invite,
  ) => signIn(username, password);
  @override
  Future<CloudSession> restore(String token) async {
    restores++;
    if (restoreError case final error?) throw CloudApiException(error);
    if (offline) throw const CloudApiException('unavailable');
    return _session;
  }

  @override
  Future<void> signOut(String token) async {
    exits++;
    if (offline) throw const CloudApiException('unavailable');
  }

  @override
  Future<void> deleteAccount(String token, String password) async {
    throw const CloudApiException('invalidCredentials');
  }

  @override
  Future<List<Map<String, Object?>>> readProgress(
    String token, {
    bool Function()? shouldPause,
  }) async {
    reads++;
    await waitForRead?.future;
    if (shouldPause?.call() == true) throw const CloudApiException('paused');
    if (readError case final error?) throw CloudApiException(error);
    return remote;
  }

  @override
  Future<void> writeProgress(
    String token,
    List<Map<String, Object>> rows,
  ) async {
    writes.add(rows);
    onWrite?.call();
    await waitForWrite?.future;
    if (writeError case final error?) throw CloudApiException(error);
  }

  @override
  void close() {}
}

class _Locked extends MemoryLogin {
  bool locked = true;
  bool readLocked = false, deleteLocked = false;

  @override
  Future<String?> readSecret(String reference) async {
    if (readLocked) throw StateError('storage locked');
    return super.readSecret(reference);
  }

  @override
  Future<void> delete(String reference) async {
    if (deleteLocked) throw StateError('storage locked');
    return super.delete(reference);
  }

  @override
  Future<void> writeSecret(String reference, String value) async {
    if (locked) throw StateError('storage locked');
    return super.writeSecret(reference, value);
  }
}

class _Snapshots extends Fake implements CloudLibrary {
  @override
  void clearCheckpoint() {}
  @override
  int snapshotBytes = 0;
  @override
  int coverBytes = 0;
  @override
  EpubStudySyncData? get study => null;
  @override
  String? get syncedSettings => 'baseline';
  final calls = <String?>[];
  @override
  Future<void> exchange(
    CloudApi api,
    String token, {
    required bool useLocalSettings,
    required bool Function() active,
    String? previousSettings,
    Future<void> Function(String digest)? onCommitted,
  }) async {
    if (!active()) throw StateError("Inactive session");
    calls.add(previousSettings);
    await onCommitted?.call(syncedSettings!);
  }
}

class _ReadyAccount extends CloudAccount {
  _ReadyAccount({
    required super.api,
    required super.progress,
    required super.credentials,
  });
  @override
  bool get libraryAvailable => true;
}

class _Many extends Fake implements CloudProgressStore {
  @override
  final privacy = PrivateLibraryStore();
  @override
  int mergeRows(String accountId, List<Map<String, Object?>> rows) => 0;
  @override
  List<Map<String, Object>> exportRows(String accountId) => List.generate(
    501,
    (i) => {
      'id': i.toRadixString(16).padLeft(64, '0'),
      'page': 0,
      'completed': false,
      'updated': 1,
    },
  );
}

void main() {
  late _Api api;
  late CloudProgressStore library;
  late MemoryLogin credentials;
  setUp(() {
    library = cloudTestLibrary();
    credentials = MemoryLogin();
    api = _Api();
  });
  CloudAccount model() {
    final account = CloudAccount(
      api: api,
      progress: library,
      credentials: credentials,
    );
    addTearDown(account.dispose);
    return account;
  }

  _ReadyAccount ready(_Snapshots snapshots) {
    final account = _ReadyAccount(
      api: api,
      progress: library,
      credentials: credentials,
    )..library = snapshots;
    addTearDown(account.dispose);
    return account;
  }

  for (final version in [null, 2]) {
    testWidgets('saved consent $version does not opt in to OPDS metadata', (
      tester,
    ) async {
      final snapshots = _Snapshots();
      final one = ready(snapshots);
      await one.signIn('reader', 'sample-password');
      credentials.entries.updateAll(
        (_, _) => jsonEncode({
          'token': _session.token,
          'autoSync': false,
          'autoLibrary': true,
          'libraryConsentVersion': ?version,
        }),
      );
      final next = ready(snapshots);
      await next.restore();
      await tester.pump(const Duration(minutes: 20));
      expect(next.signedIn, isTrue);
      expect(next.autoLibrary, isFalse);
      expect(next.needsLibraryConsent, isTrue);
      expect(snapshots.calls, isEmpty);
      await next.setAutoLibrary(true);
      expect(next.needsLibraryConsent, isFalse);
      expect(snapshots.calls, [null]);
      await next.setAutoLibrary(false);
    });
  }

  testWidgets(
    'library consent survives restart independently and stops on sign out',
    (tester) async {
      final snapshots = _Snapshots();
      final one = ready(snapshots);
      await one.signIn('reader', 'sample-password');
      expect(one.autoLibrary, isFalse);
      await one.setAutoLibrary(true);
      expect(one.autoSync, isFalse);
      expect(snapshots.calls, [null]);
      one.setPollingPaused(true);
      final two = ready(snapshots);
      await two.restore();
      expect(two.autoLibrary, isTrue);
      await tester.pump(const Duration(seconds: 6));
      expect(snapshots.calls, [null, 'baseline']);
      two.localLibraryChanged();
      two.localLibraryChanged();
      await tester.pump(const Duration(seconds: 119));
      expect(snapshots.calls, hasLength(2));
      await tester.pump(const Duration(seconds: 2));
      expect(snapshots.calls, hasLength(3));
      two.setPollingPaused(true);
      await tester.pump(const Duration(minutes: 16));
      expect(snapshots.calls, hasLength(3));
      two.setPollingPaused(false);
      await tester.pump(const Duration(seconds: 6));
      expect(snapshots.calls, hasLength(4));
      await tester.pump(const Duration(minutes: 15));
      expect(snapshots.calls, hasLength(5));
      expect(api.reads, 0);
      await two.signOut();
      await tester.pump(const Duration(minutes: 20));
      expect(snapshots.calls, hasLength(5));
      expect(two.autoLibrary, isFalse);
    },
  );

  testWidgets(
    'old progress consent never enables library and toggles remain independent',
    (tester) async {
      final snapshots = _Snapshots();
      final account = ready(snapshots);
      await account.signIn('reader', 'sample-password');
      await account.setAutoSync(true);
      await tester.pump(const Duration(minutes: 16));
      expect(snapshots.calls, isEmpty);
      await account.setAutoLibrary(true);
      await account.setAutoSync(false);
      expect(
        jsonDecode(credentials.entries.values.single)['autoLibrary'],
        isTrue,
      );
      await account.setAutoLibrary(false);
      expect(
        jsonDecode(credentials.entries.values.single)['autoLibrary'],
        isNull,
      );
      await tester.pump(const Duration(minutes: 16));
      expect(snapshots.calls, hasLength(1));
    },
  );

  test('library consent must be saved before any exchange', () async {
    credentials = _Locked();
    final snapshots = _Snapshots();
    final account = ready(snapshots);
    await account.signIn('reader', 'sample-password');
    await account.setAutoLibrary(true);
    expect(account.autoLibrary, isFalse);
    expect(snapshots.calls, isEmpty);
  });

  Future<void> savedLogin({bool auto = true}) async {
    await model().signIn('reader', 'sample-password');
    credentials.entries.updateAll(
      (_, _) => jsonEncode({'token': _session.token, 'autoSync': auto}),
    );
  }

  test(
    'no connection until sign-in, no upload until consent, scoped token only',
    () async {
      final first = model();
      await first.restore();
      expect(api.restores, 0);
      expect(api.probes, 0);
      expect(api.securityReads, 0);
      await first.register('reader', 'sample-password', 'one-time-secret');
      expect(first.signedIn, isTrue);
      expect(first.autoSync, isFalse);
      expect(jsonDecode(credentials.entries.values.single), {
        'token': _session.token,
        'autoSync': false,
      });
      expect(credentials.entries.keys.single, isNot(contains('reader')));
      expect(api.reads, 0);
      final second = model();
      await second.restore();
      expect(second.signedIn, isTrue);
      expect(api.restores, 1);
      expect(api.reads, 0);
      api = _Api('https://another.example.org');
      final separate = model();
      await separate.restore();
      expect(separate.signedIn, isFalse);
      expect(api.restores, 0);
    },
  );

  test(
    'a failed restore does not erase, sync or replace the previous login',
    () async {
      await model().signIn('reader', 'sample-password');
      api.offline = true;
      final second = model();
      await second.restore();
      expect(second.canRetryRestore, isTrue);
      final prior = second.error;
      await second.loadOptions();
      expect(second.error, prior);
      await second.signInWithCode(_email, _code);
      await second.resetPassword(_email, _code, 'sample-password');
      await second.requestCode('reset', _email);
      expect(second.signedIn, isFalse);
      expect(api.resets, 0);
      expect(api.codes, isEmpty);
      await second.signIn('new', 'sample-password');
      expect(api.signIns, 1);
      expect(credentials.entries, isNotEmpty);
      api.offline = false;
      await second.restore();
      expect(second.username, 'reader');
      expect(second.canRetryRestore, isFalse);
      expect(api.reads, 0);
      api.offline = true;
      final third = model();
      await third.restore();
      await third.signOut();
      expect(api.exits, 1);
      expect(third.error, contains('未能确认'));
      expect(third.canRetryRestore, isFalse);
      expect(credentials.entries, isEmpty);
    },
  );

  test(
    'options are opt-in, coalesced, and leave login feedback intact',
    () async {
      final account = model();
      expect(account.emailEnabled, isFalse);
      expect(account.inviteRequired, isTrue);
      final gate = api.waitForOptions = Completer<void>();
      final first = account.loadOptions();
      final second = account.loadOptions();
      expect(account.busy, isFalse);
      expect(api.probes, 1);
      await account.signInWithCode(_email, '123456');
      final feedback = account.error;
      expect(feedback, contains('验证码'));
      gate.complete();
      await Future.wait([first, second]);
      expect(account.error, feedback);
      expect(account.emailEnabled, isTrue);
      expect(account.inviteRequired, isFalse);
      api.offline = true;
      await account.loadOptions();
      expect(account.error, feedback);
      expect(account.emailEnabled, isFalse);
      expect(account.inviteRequired, isTrue);
      await account.signIn('reader', 'sample-password');
      expect(account.signedIn, isTrue);
    },
  );

  test(
    'email credentials stay out of the vault and progress stays local',
    () async {
      final account = model();
      await account.requestCode(
        'register',
        _email,
        invite: 'invite',
        password: 'ignored',
      );
      expect(api.codes.single, ('register', 'invite', null, null));
      await account.registerEmail(
        ' reader ',
        'sample-password',
        ' invite ',
        _email,
        _code,
      );
      expect(account.email, _email);
      expect(account.signedIn, isTrue);
      expect(jsonDecode(credentials.entries.values.single), {
        'token': _session.token,
        'autoSync': false,
      });
      await account.signOut();
      expect(account.email, isNull);
      api.offline = true;
      await account.requestCode('reset', _email);
      expect(account.error, contains('暂时无法发送'));
      api.offline = false;
      await account.resetPassword(_email, _code, 'another-password');
      expect(api.resets, 1);
      expect(account.signedIn, isFalse);
      expect(account.error, isNull);
      expect(credentials.entries, isEmpty);
      await account.signInWithCode(_email, _code);
      expect(account.username, 'reader');
      expect(account.autoSync, isFalse);
      expect(account.email, _email);
      await account.signOut();
      await account.signIn(' Reader@EXAMPLE.invalid ', 'another-password');
      expect(account.email, _email);
      expect(account.username, 'reader');
      expect(api.reads, 0);
      expect(api.securityReads, 0);
    },
  );

  test(
    'device management requires a session and never revokes itself',
    () async {
      final account = model();
      await account.loadSecurity();
      await account.requestCode('bind', _email, password: 'password');
      expect(api.securityReads, 0);
      expect(api.codes, isEmpty);
      await account.signIn('reader', 'sample-password');
      await account.loadSecurity();
      await account.revokeDevice(_here.id);
      await account.revokeDevice('e' * 32);
      expect(api.revoked, isEmpty);
      expect(account.devices, [_here, _other]);
      await account.revokeDevice(_other.id);
      expect(api.revoked, [_other.id]);
      expect(account.devices, [_here]);
      await account.signOut();
      expect(account.devices, isEmpty);
    },
  );

  for (final refreshFails in [true, false]) {
    test(
      'binding revokes peers and refreshes security (offline = $refreshFails)',
      () async {
        final account = model();
        await account.signIn('reader', 'sample-password');
        await account.loadSecurity();
        await account.requestCode(
          'bind',
          _email,
          password: 'password',
          invite: 'ignored',
        );
        expect(api.codes.single, ('bind', null, 'password', _session.token));
        await account.bindEmail(_email, '123456', 'password');
        expect(account.error, contains('验证码'));
        expect(account.devices, [_here, _other]);
        if (refreshFails) api.securityError = 'unavailable';
        await account.bindEmail(_email, _code, 'password');
        expect(api.securityReads, 2);
        expect(account.error, isNull);
        expect(account.email, _email);
        expect(account.devices, [_here]);
        expect(credentials.entries.values.single, isNot(contains(_email)));
        api.securityError = 'expired';
        await account.loadSecurity();
        expect(account.signedIn, isFalse);
        expect(account.email, isNull);
        expect(account.devices, isEmpty);
        expect(credentials.entries, isEmpty);
      },
    );
  }

  test('failed keychain writes do not enable automatic uploads', () async {
    credentials = _Locked();
    final account = model();
    await account.signIn('reader', 'sample-password');
    expect(account.error, contains('本次登录'));
    await account.setAutoSync(true);
    expect(account.autoSync, isFalse);
    expect(account.error, isNotNull);
    expect(credentials.entries, isEmpty);
    expect(api.reads, 0);
  });

  testWidgets(
    'opting out stops background access if the keychain becomes locked',
    (tester) async {
      final vault = _Locked()..locked = false;
      credentials = vault;
      final account = model();
      await account.signIn('reader', 'sample-password');
      await account.setAutoSync(true);
      vault.locked = true;
      await account.setAutoSync(false);
      expect(account.autoSync, isFalse);
      expect(account.error, contains('未能保存'));
      account.localProgressChanged();
      await tester.pump(const Duration(minutes: 11));
      expect(api.reads, 1);
    },
  );

  test('corrupt session data never reaches the service', () async {
    await model().signIn('reader', 'sample-password');
    credentials.entries.updateAll((_, _) => '{');
    final restored = model();
    await restored.restore();
    expect(restored.signedIn, isFalse);
    expect(restored.canRetryRestore, isFalse);
    expect(credentials.entries, isEmpty);
    expect(api.restores, 0);
  });

  test(
    'manual exchange merges before upload, sends only changes and expires revoked sessions',
    () async {
      final account = model();
      await account.signIn('reader', 'sample-password');
      final peer = cloudTestLibrary();
      addCloudBook(peer, 'peer', readAt: DateTime.utc(2023));
      addCloudBook(library, 'here');
      addCloudBook(
        library,
        'new',
        fingerprint: 'b' * 64,
        readAt: DateTime.utc(2024),
      );
      api.remote = peer.exportRows(_session.accountId);
      await account.syncNow();
      expect(account.revision, 1);
      expect(account.syncReport!.merged, 1);
      expect(account.syncReport!.sent, 1);
      expect(account.lastSync, isNotNull);
      expect(api.writes.single, hasLength(1));
      expect(
        api.writes.single.first['updated'],
        DateTime.utc(2024).microsecondsSinceEpoch,
      );
      await account.deleteAccount('incorrect password');
      expect(account.signedIn, isTrue);
      expect(account.error, contains('用户名或密码'));
      api.readError = 'expired';
      await account.syncNow();
      expect(account.signedIn, isFalse);
      expect(account.error, contains('过期'));
      expect(credentials.entries, isEmpty);
      expect(library.catalog.readDocumentProgress(), hasLength(2));
    },
  );

  test(
    'only acknowledged batches advance progress and retries compare again',
    () async {
      final many = _Many();
      addTearDown(many.privacy.dispose);
      library = many;
      final account = model();
      await account.signIn('reader', 'sample-password');
      final pending = <int?>[];
      account.addListener(() {
        final report = account.syncReport;
        if (report?.phase == CloudSyncPhase.sending) {
          pending.add(report!.remaining);
        }
      });
      api.onWrite = () {
        if (api.writes.length == 2) api.writeError = 'unavailable';
      };
      await account.syncNow();
      expect(pending, [501, 1]);
      final failure = account.syncReport!;
      expect(failure.phase, CloudSyncPhase.failed);
      expect(failure.sent, 500);
      expect(failure.remaining, 1);
      expect(failure.fraction, 500 / 501);
      expect(failure.summary, '上次同步有 1 条进度未确认');
      expect(account.lastSync, isNull);
      api.onWrite = null;
      api.writeError = null;
      api.remote = api.writes.first;
      await account.syncNow();
      final success = account.syncReport!;
      expect(success.phase, CloudSyncPhase.complete);
      expect(success.total, 1);
      expect(success.sent, 1);
      expect(success.remaining, 0);
      expect(api.writes.last, hasLength(1));
      final last = account.lastSync;
      expect(last, isNotNull);
      api.readError = 'unavailable';
      await account.syncNow();
      expect(account.syncReport!.phase, CloudSyncPhase.failed);
      expect(account.syncReport!.remaining, isNull);
      expect(account.lastSync, last);
      await account.signOut();
      expect(account.syncReport, isNull);
      expect(account.lastSync, isNull);
    },
  );

  test('privacy changes during upload stop all remaining pages', () async {
    final many = _Many();
    addTearDown(many.privacy.dispose);
    library = many;
    final account = model();
    await account.signIn('reader', 'sample-password');
    api.onWrite = () => many.privacy.saveCredentials(
      pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
      recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
    );
    await account.syncNow();
    expect(api.writes.single, hasLength(500));
    expect(account.error, contains('隐私设置'));
    expect(account.lastSync, isNull);
  });

  test('disposal during a download prevents a later merge or upload', () async {
    final account = CloudAccount(
      api: api,
      progress: library,
      credentials: credentials,
    );
    await account.signIn('reader', 'sample-password');
    addCloudBook(library, 'new', readAt: DateTime.utc(2024));
    final gate = api.waitForRead = Completer<void>();
    final pending = account.syncNow();
    await account.syncNow();
    expect(api.reads, 1);
    account.dispose();
    gate.complete();
    await pending;
    expect(api.writes, isEmpty);
    expect(account.lastSync, isNull);
  });

  testWidgets(
    'automatic sync coalesces local edits and pauses polling while hidden',
    (tester) async {
      final account = model();
      await account.signIn('reader', 'sample-password');
      await account.setAutoSync(true);
      expect(api.reads, 1);
      account.localProgressChanged();
      account.localProgressChanged();
      await tester.pump(const Duration(seconds: 21));
      expect(api.reads, 2);
      account.setPollingPaused(true);
      await tester.pump(const Duration(minutes: 11));
      expect(api.reads, 2);
      account.setPollingPaused(false);
      await tester.pump(const Duration(seconds: 21));
      expect(api.reads, 3);
      await account.setAutoSync(false);
      expect(
        jsonDecode(credentials.entries.values.single)['autoSync'],
        isFalse,
      );
      await tester.pump(const Duration(minutes: 11));
      expect(api.reads, 3);
    },
  );

  testWidgets('offline launch retries a saved opt-in with capped delays', (
    tester,
  ) async {
    await savedLogin();
    final account = model();
    api.offline = true;
    await account.restore();
    expect(account.canRetryRestore, isTrue);
    var calls = 1;
    for (final delay in [15, 30, 60, 120, 240, 480, 600, 600]) {
      await tester.pump(Duration(seconds: delay - 1));
      expect(api.restores, calls);
      await tester.pump(const Duration(seconds: 1));
      expect(api.restores, ++calls);
      expect(api.reads, 0);
    }
    account.setPollingPaused(true);
    api.offline = false;
    await tester.pump(const Duration(minutes: 20));
    expect(api.restores, calls);
    account.setPollingPaused(false);
    await tester.pump(Duration.zero);
    expect(account.signedIn, isTrue);
    expect(account.autoSync, isTrue);
    expect(account.lastSync, isNotNull);
    expect(api.reads, 1);
    await account.setAutoSync(false);
  });

  for (final scenario in [
    'manual',
    'opt-out',
    'replaced',
    'locked',
    'delete failed',
    'expired',
  ]) {
    testWidgets('a pending restore cannot upload after $scenario', (
      tester,
    ) async {
      final vault = _Locked()..locked = false;
      credentials = vault;
      await savedLogin(auto: scenario != 'manual');
      final account = model();
      api.offline = true;
      await account.restore();
      api.offline = false;
      switch (scenario) {
        case 'opt-out':
        case 'replaced':
          vault.entries.updateAll(
            (_, _) => jsonEncode({
              'token': scenario == 'replaced' ? 'a' * 64 : _session.token,
              'autoSync': scenario == 'replaced',
            }),
          );
        case 'locked':
          vault.readLocked = true;
        case 'delete failed':
          vault.deleteLocked = true;
          await account.signOut();
        case 'expired':
          api.restoreError = 'expired';
      }
      await tester.pump(const Duration(seconds: 15));
      vault.readLocked = false;
      api.restoreError = null;
      account.setPollingPaused(true);
      account.setPollingPaused(false);
      await tester.pump(const Duration(minutes: 11));
      expect(api.restores, scenario == 'expired' ? 2 : 1);
      expect(account.signedIn, isFalse);
      expect(api.reads, 0);
      expect(api.writes, isEmpty);
      if (scenario == 'locked') {
        await account.signOut();
        expect(api.exits, 1);
        expect(vault.entries, isEmpty);
      }
    });
  }

  testWidgets('closing a reader flushes only pending foreground edits', (
    tester,
  ) async {
    final account = model();
    await account.signIn('reader', 'sample-password');
    account.localProgressChanged();
    account.readerClosed();
    expect(api.reads, 0);
    await account.setAutoSync(true);
    account.readerClosed();
    expect(api.reads, 1);
    addCloudBook(library, 'one', readAt: DateTime.utc(2024));
    account.localProgressChanged();
    await tester.pump(const Duration(seconds: 2));
    account.readerClosed();
    account.readerClosed();
    await tester.pump();
    expect(api.writes, hasLength(1));
    expect(api.reads, 2);
    api.remote = api.writes.single;
    await tester.pump(const Duration(seconds: 25));
    expect(api.reads, 2);

    addCloudBook(
      library,
      'two',
      fingerprint: 'b' * 64,
      readAt: DateTime.utc(2024),
    );
    account.localProgressChanged();
    account.setPollingPaused(true);
    account.readerClosed();
    await tester.pump(const Duration(minutes: 11));
    expect(api.reads, 2);
    account.setPollingPaused(false);
    await tester.pump(Duration.zero);
    expect(api.reads, 3);
    expect(api.writes.last, hasLength(1));
    expect(api.writes.last.single['id'], isNot(api.writes.first.single['id']));
    await account.setAutoSync(false);
  });

  testWidgets(
    'a close during upload sends one fresh snapshot after the first',
    (tester) async {
      final account = model();
      await account.signIn('reader', 'sample-password');
      await account.setAutoSync(true);
      final gate = api.waitForWrite = Completer<void>();
      addCloudBook(library, 'one', readAt: DateTime.utc(2024));
      account.localProgressChanged();
      account.readerClosed();
      await tester.pump();
      expect(api.writes, hasLength(1));
      api.remote = api.writes.single;
      addCloudBook(
        library,
        'two',
        fingerprint: 'b' * 64,
        readAt: DateTime.utc(2024),
      );
      account.localProgressChanged();
      account.readerClosed();
      expect(api.reads, 2);
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(api.reads, 3);
      expect(api.writes, hasLength(2));
      expect(api.writes.last, hasLength(1));
      await account.setAutoSync(false);
    },
  );

  testWidgets('read and upload failures retry without a new edit', (
    tester,
  ) async {
    final account = model();
    await account.signIn('reader', 'sample-password');
    api.readError = 'unavailable';
    await account.setAutoSync(true);
    addCloudBook(library, 'one', readAt: DateTime.utc(2024));
    account.localProgressChanged();
    account.readerClosed();
    expect(api.reads, 1);
    api.readError = null;
    api.writeError = 'unavailable';
    await tester.pump(const Duration(seconds: 15));
    expect(api.writes, hasLength(1));
    expect(account.lastSync, isNull);
    api.writeError = null;
    await tester.pump(const Duration(seconds: 29));
    expect(api.writes, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(api.writes, hasLength(2));
    expect(account.lastSync, isNotNull);
    expect(account.error, isNull);
    await tester.pump(const Duration(minutes: 9));
    expect(api.reads, 3);
    await tester.pump(const Duration(minutes: 1));
    expect(api.reads, 4);
    await account.setAutoSync(false);
  });

  testWidgets('rate limits survive closing and foreground transitions', (
    tester,
  ) async {
    final account = model();
    await account.signIn('reader', 'sample-password');
    api.readError = 'limited';
    await account.setAutoSync(true);
    api.readError = null;
    account.localProgressChanged();
    account.readerClosed();
    await tester.pump(const Duration(seconds: 10));
    account.setPollingPaused(true);
    await tester.pump(const Duration(seconds: 10));
    account.setPollingPaused(false);
    await tester.pump(const Duration(seconds: 39));
    expect(api.reads, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(api.reads, 2);
    api.readError = 'limited';
    await account.syncNow();
    account.setPollingPaused(true);
    await tester.pump(const Duration(minutes: 2));
    expect(api.reads, 3);
    api.readError = null;
    account.setPollingPaused(false);
    await tester.pump(Duration.zero);
    expect(api.reads, 4);
    await account.setAutoSync(false);
  });

  for (final mode in ['manual', 'manual with auto enabled', 'automatic']) {
    testWidgets('pause during $mode download respects the initiating action', (
      tester,
    ) async {
      final account = model();
      await account.signIn('reader', 'sample-password');
      if (mode != 'manual') await account.setAutoSync(true);
      final previousSync = account.lastSync;
      addCloudBook(library, 'one', readAt: DateTime.utc(2024));
      final gate = api.waitForRead = Completer<void>();
      if (mode == 'automatic') {
        account.localProgressChanged();
        account.readerClosed();
      } else {
        unawaited(account.syncNow());
      }
      expect(account.busy, isTrue);
      account.setPollingPaused(true);
      gate.complete();
      await tester.pump();
      expect(account.error, isNull);
      expect(api.writes, hasLength(mode == 'automatic' ? 0 : 1));
      if (mode == 'automatic') {
        expect(account.syncReport?.phase, CloudSyncPhase.paused);
        expect(account.lastSync, previousSync);
        account.setPollingPaused(false);
        await tester.pump(Duration.zero);
        expect(api.writes, hasLength(1));
      }
      expect(account.syncReport?.phase, CloudSyncPhase.complete);
      await account.setAutoSync(false);
    });
  }

  for (final scenario in ['disabled', 'signed out', 'expired']) {
    testWidgets('deferred uploads are dropped when $scenario', (tester) async {
      final account = model();
      await account.signIn('reader', 'sample-password');
      api.readError = 'unavailable';
      await account.setAutoSync(true);
      account.localProgressChanged();
      switch (scenario) {
        case 'disabled':
          await account.setAutoSync(false);
        case 'signed out':
          await account.signOut();
          await account.signIn('another-reader', 'sample-password');
        case 'expired':
          api.readError = 'expired';
          await account.syncNow();
      }
      final calls = api.reads;
      api.readError = null;
      account.readerClosed();
      account.setPollingPaused(true);
      account.setPollingPaused(false);
      await tester.pump(const Duration(minutes: 20));
      expect(api.reads, calls);
      expect(account.autoSync, isFalse);
      expect(api.writes, isEmpty);
    });
  }
}
