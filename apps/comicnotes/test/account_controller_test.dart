import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:flutter_test/flutter_test.dart';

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

class Exchange implements BaiduTokenExchange {
  @override
  bool get configured => true;
  @override
  String get profileId => 'development:fixture';
  int begins = 0;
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
  ) async => const ProviderIdentity('100', 'Fixture');
}

void main() {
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
      final controller = AccountController(
        records: records,
        credentials: credentials,
        registry: registry,
        exchange: Exchange(),
        debug: true,
        browser: (_) async {
          fail('startup must not open browser');
        },
      );
      addTearDown(controller.dispose);
      await controller.connect();
      credentials.error = AccountProblem.locked;
      await controller.restore();
      expect(controller.rows.single.status, contains('Keychain 已锁定'));
      expect(registry.contains(const SourceId('local')), isTrue);
      expect(credentials.data, isNotEmpty);
    },
  );
}
