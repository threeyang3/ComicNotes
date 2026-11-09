import 'dart:async';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:test/test.dart';

class FakeExchange implements BaiduTokenExchange {
  FakeExchange(this.now);
  DateTime now;
  int polls = 0, refreshes = 0, begins = 0;
  final steps = <Object>[];
  Completer<TokenResult>? refreshResult, pollResult;
  AccountProblem? refreshError;
  @override
  bool configured = true;
  @override
  String profileId = 'development:fixture';
  TokenResult result([String name = 'new']) => TokenResult(
    'access-$name',
    'refresh-$name',
    'basic netdisk',
    now,
    now.add(const Duration(seconds: 40)),
  );
  @override
  Future<DeviceChallenge> begin(CancellationToken token) async {
    begins++;
    return DeviceChallenge(
      code: 'device-secret',
      userCode: 'USER',
      url: Uri.parse('https://openapi.baidu.com/device'),
      deadline: now.add(const Duration(seconds: 20)),
      interval: const Duration(seconds: 2),
    );
  }

  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) async {
    polls++;
    if (pollResult != null) return pollResult!.future;
    if (steps.isNotEmpty) {
      final step = steps.removeAt(0);
      if (step is TokenResult) return step;
      throw step;
    }
    return result();
  }

  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async {
    refreshes++;
    if (refreshError != null) throw AccountException(refreshError!);
    if (refreshResult != null) return refreshResult!.future;
    return result();
  }

  @override
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  ) async => const ProviderIdentity('100', 'Synthetic');
}

CredentialBundle bundle(
  DateTime now, {
  int revision = 1,
  String authProfileId = 'development:fixture',
}) => CredentialBundle(
  accessToken: 'access-old',
  refreshToken: 'refresh-old',
  scope: 'basic netdisk',
  receivedAt: now,
  expiresAt: now.add(const Duration(seconds: 40)),
  accountId: '100',
  authProfileId: authProfileId,
  revision: revision,
);
Matcher problem(AccountProblem p) =>
    throwsA(isA<AccountException>().having((e) => e.problem, 'problem', p));
void main() {
  late FakeExchange exchange;
  setUp(() => exchange = FakeExchange(DateTime.utc(2026)));
  BaiduAuthorization auth(List<int> waits) => BaiduAuthorization(
    exchange,
    clock: () => exchange.now,
    delay: (duration, token) async {
      token.throwIfCancelled();
      waits.add(duration.inSeconds);
      exchange.now = exchange.now.add(duration);
    },
  );
  test(
    'C01 pending slow_down success respects interval and original deadline',
    () async {
      exchange.steps.addAll([
        const PollAgain(),
        const PollAgain(slow: true),
        exchange.result(),
      ]);
      final waits = <int>[];
      var commits = 0;
      await auth(waits).start(
        display: (_) {},
        commit: (_, bundle, token) async {
          commits++;
        },
      );
      expect(waits, [2, 2, 7]);
      expect(commits, 1);
      expect(exchange.polls, 3);
    },
  );
  test('C01 deadline is not restarted by pending or slow_down', () async {
    exchange.steps.addAll(List.filled(20, const PollAgain()));
    final waits = <int>[];
    await expectLater(
      auth(waits).start(
        display: (_) {},
        commit: (_, _, _) async {
          fail('expired');
        },
      ),
      problem(AccountProblem.needsReauth),
    );
    expect(waits.reduce((a, b) => a + b), 20);
    expect(exchange.polls, 9);
  });
  test('C01 denied terminates rather than polling forever', () async {
    exchange.steps.add(const AccountException(AccountProblem.denied));
    await expectLater(
      auth([]).start(display: (_) {}, commit: (_, _, _) async {}),
      problem(AccountProblem.denied),
    );
    expect(exchange.polls, 1);
  });
  test(
    'C02 duplicate start joins; cancel prevents late success and commit',
    () async {
      exchange.pollResult = Completer();
      final service = auth([]);
      var commits = 0;
      final first = service.start(
        display: (_) {},
        commit: (_, _, _) async {
          commits++;
        },
      );
      final second = service.start(
        display: (_) {},
        commit: (_, _, _) async {
          commits++;
        },
      );
      expect(identical(first, second), isTrue);
      final assertion = expectLater(first, throwsA(isA<SourceException>()));
      await Future<void>.delayed(Duration.zero);
      service.cancel();
      await assertion;
      exchange.pollResult!.complete(exchange.result());
      await Future<void>.delayed(Duration.zero);
      expect(exchange.begins, 1);
      expect(commits, 0);
    },
  );
  test(
    'C04 unexpired lease needs no config; short TTL does not loop refresh',
    () async {
      var saved = bundle(exchange.now);
      final session = SourceSession();
      final provider = RefreshingBaiduCredentialProvider(
        initial: saved,
        exchange: exchange,
        session: session,
        save: (b) async {
          saved = b;
        },
        markRepair: () async {},
        clock: () => exchange.now,
      );
      exchange.configured = false;
      expect(await provider.accessToken(), 'access-old');
      exchange.now = exchange.now.add(const Duration(seconds: 35));
      await expectLater(
        provider.accessToken(),
        problem(AccountProblem.configurationRequired),
      );
      expect(exchange.refreshes, 0);
      exchange.configured = true;
      expect(await provider.accessToken(), 'access-new');
      expect(await provider.accessToken(), 'access-new');
      expect(exchange.refreshes, 1);
      expect(saved.revision, 2);
    },
  );
  test(
    'C05 ten concurrent waiters share refresh and one cancellation is isolated',
    () async {
      final initial = bundle(exchange.now);
      exchange.now = exchange.now.add(const Duration(minutes: 1));
      exchange.refreshResult = Completer();
      final provider = RefreshingBaiduCredentialProvider(
        initial: initial,
        exchange: exchange,
        session: SourceSession(),
        save: (_) async {},
        markRepair: () async {},
        clock: () => exchange.now,
      );
      final cancelled = CancellationController();
      final first = provider.accessToken(cancellation: cancelled.token);
      final assertion = expectLater(first, throwsA(isA<SourceException>()));
      final others = [for (var i = 0; i < 9; i++) provider.accessToken()];
      await Future<void>.delayed(Duration.zero);
      cancelled.cancel();
      await assertion;
      exchange.refreshResult!.complete(exchange.result());
      expect(await Future.wait(others), List.filled(9, 'access-new'));
      expect(exchange.refreshes, 1);
    },
  );
  test('C06 rotated bundle is used after provider restart', () async {
    var saved = bundle(exchange.now);
    exchange.now = exchange.now.add(const Duration(minutes: 1));
    final provider = RefreshingBaiduCredentialProvider(
      initial: saved,
      exchange: exchange,
      session: SourceSession(),
      save: (b) async {
        saved = b;
      },
      markRepair: () async {},
      clock: () => exchange.now,
    );
    await provider.accessToken();
    final restored = RefreshingBaiduCredentialProvider(
      initial: CredentialBundle.decode(saved.encode()),
      exchange: exchange,
      session: SourceSession(),
      save: (_) async {},
      markRepair: () async {},
      clock: () => exchange.now,
    );
    expect(await restored.accessToken(), 'access-new');
    expect(saved.refreshToken, 'refresh-new');
    expect(exchange.refreshes, 1);
  });
  for (final (error, expected) in [
    (AccountProblem.offline, AccountProblem.repairRequired),
    (AccountProblem.timeout, AccountProblem.repairRequired),
    (AccountProblem.unavailable, AccountProblem.repairRequired),
    (AccountProblem.protocol, AccountProblem.repairRequired),
    (AccountProblem.needsReauth, AccountProblem.needsReauth),
    (
      AccountProblem.configurationRequired,
      AccountProblem.configurationRequired,
    ),
  ]) {
    test(
      'C07 refresh $error preserves credentials and bounds uncertain replay',
      () async {
        final initial = bundle(exchange.now);
        exchange.now = exchange.now.add(const Duration(minutes: 1));
        exchange.refreshError = error;
        var repairs = 0;
        final provider = RefreshingBaiduCredentialProvider(
          initial: initial,
          exchange: exchange,
          session: SourceSession(),
          save: (_) async {},
          markRepair: () async {
            repairs++;
          },
          clock: () => exchange.now,
        );
        await expectLater(provider.accessToken(), problem(expected));
        expect(provider.problem, expected);
        if (error != AccountProblem.configurationRequired) {
          await expectLater(provider.accessToken(), problem(expected));
          expect(exchange.refreshes, 1);
        }
        expect(repairs, 1);
      },
    );
  }
  for (final (error, expected) in [
    (
      const AccountException(AccountProblem.timeout),
      AccountProblem.repairRequired,
    ),
    (
      const AccountException(AccountProblem.needsReauth),
      AccountProblem.needsReauth,
    ),
    (StateError('synthetic unusable response'), AccountProblem.repairRequired),
  ]) {
    test('R1 late rejection cannot replay refresh after $error', () async {
      exchange.refreshResult = Completer<TokenResult>();
      final provider = RefreshingBaiduCredentialProvider(
        initial: bundle(exchange.now),
        exchange: exchange,
        session: SourceSession(),
        save: (_) async {},
        markRepair: () async {},
        clock: () => exchange.now,
      );
      final a = await provider.lease();
      final b = await provider.lease();
      final first = expectLater(
        provider.rejectRevision(a.revision),
        problem(expected),
      );
      await Future<void>.delayed(Duration.zero);
      exchange.refreshResult!.completeError(error);
      await first;
      // The revision did not advance: another in-flight request now fails.
      await expectLater(provider.rejectRevision(b.revision), problem(expected));
      await expectLater(provider.accessToken(), problem(expected));
      expect(exchange.refreshes, 1);
    });
  }
  test(
    'C08 rotated save failure retries only persistence, never old refresh',
    () async {
      final initial = bundle(exchange.now);
      exchange.now = exchange.now.add(const Duration(minutes: 1));
      var saves = 0;
      CredentialBundle? persisted;
      final provider = RefreshingBaiduCredentialProvider(
        initial: initial,
        exchange: exchange,
        session: SourceSession(),
        save: (b) async {
          if (++saves == 1)
            throw const AccountException(AccountProblem.writeFailed);
          persisted = b;
        },
        markRepair: () async {},
        clock: () => exchange.now,
      );
      await expectLater(
        provider.accessToken(),
        problem(AccountProblem.writeFailed),
      );
      expect(persisted, isNull);
      expect(await provider.accessToken(), 'access-new');
      expect(exchange.refreshes, 1);
      expect(persisted?.refreshToken, 'refresh-new');
    },
  );
  test('C09 revoke during refresh prevents publication and save', () async {
    final initial = bundle(exchange.now);
    exchange.now = exchange.now.add(const Duration(minutes: 1));
    exchange.refreshResult = Completer();
    final session = SourceSession();
    var saves = 0;
    final provider = RefreshingBaiduCredentialProvider(
      initial: initial,
      exchange: exchange,
      session: session,
      save: (_) async {
        saves++;
      },
      markRepair: () async {},
      clock: () => exchange.now,
    );
    final assertion = expectLater(
      provider.accessToken(),
      throwsA(isA<SourceException>()),
    );
    await Future<void>.delayed(Duration.zero);
    session.revoke();
    await assertion;
    exchange.refreshResult!.complete(exchange.result());
    await Future<void>.delayed(Duration.zero);
    expect(saves, 0);
  });
  test(
    'C12 late rejection of revision one does not refresh revision two',
    () async {
      final provider = RefreshingBaiduCredentialProvider(
        initial: bundle(exchange.now),
        exchange: exchange,
        session: SourceSession(),
        save: (_) async {},
        markRepair: () async {},
        clock: () => exchange.now,
      );
      final old = await provider.lease();
      await provider.rejectRevision(old.revision);
      await provider.rejectRevision(old.revision);
      expect(exchange.refreshes, 1);
      expect((await provider.lease()).revision, 2);
    },
  );
}
