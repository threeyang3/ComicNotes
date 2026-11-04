import 'dart:convert';

import 'package:comicnotes/features/sync/source_sync_configs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  SqliteSourceAccountStore openStore() {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    return SqliteSourceAccountStore(db);
  }

  test(
    'all supported providers sync labels and identity without credentials',
    () {
      final original = openStore();
      final target = openStore();
      final accounts = [
        _account('baidu', '1800', 'development:fixture-client', '漫画网盘'),
        _account(
          'nutstore',
          'reader@example.test',
          WebDavStorageSource.nutstoreEndpoint.toString(),
          '我的坚果云',
        ),
        _account(
          'webdav',
          'reader',
          'https://dav.example.test/library/',
          '自建盘',
        ),
        _account(
          'onedrive',
          'b!fixture-drive',
          '2a7da884-2c59-4fd9-941e-1a729a7d664d',
          'OneDrive 漫画',
        ),
      ];
      for (final row in accounts) {
        original.save(row);
      }
      final wire = jsonEncode(exportSourceSyncConfigs(original));
      expect(wire, isNot(contains('local-keychain-identifier')));
      expect(wire, isNot(contains('credentialRef')));
      expect(wire, isNot(contains('enabled')));
      expect(wire, isNot(contains('lifecycle')));
      expect(mergeSourceSyncConfigs(target, jsonDecode(wire)), 4);
      expect(mergeSourceSyncConfigs(target, jsonDecode(wire)), 0);
      for (final original in accounts) {
        final restored = target.all().singleWhere(
          (row) => row.provider == original.provider,
        );
        expect(restored.id, isNot(original.id));
        expect(
          restored.credentialRef,
          'comicnotes/${restored.provider}/${restored.id.value}',
        );
        expect(restored.accountId, original.accountId);
        expect(restored.authProfileId, original.authProfileId);
        expect(restored.displayName, original.displayName);
        expect(restored.lifecycle, SourceLifecycle.disconnected);
        expect(restored.enabled, isFalse);
      }
      expect(jsonEncode(exportSourceSyncConfigs(target)), wire);
    },
  );

  test(
    'an incoming snapshot cannot overwrite local state or carry credentials',
    () {
      final target = openStore();
      final local = _account(
        'webdav',
        'owner',
        'https://dav.example.test/dav/',
        '本机名称',
      );
      target.save(local);
      final safe = <String, Object?>{
        'provider': 'webdav',
        'accountId': 'owner',
        'authProfileId': 'https://dav.example.test/dav',
        'displayName': '异机名称',
      };
      final wire = [
        safe,
        {
          ...safe,
          'accountId': 'credential',
          'credentialRef': 'imported-secret',
        },
        {...safe, 'accountId': 'password', 'password': 'imported-secret'},
        {...safe, 'accountId': 'enabled', 'enabled': true},
        {
          ...safe,
          'accountId': 'query',
          'authProfileId': 'https://dav.example.test/?token=secret',
        },
        {
          ...safe,
          'accountId': 'user-info',
          'authProfileId': 'https://user:secret@dav.example.test/',
        },
        {...safe, 'accountId': 'https://user:secret@dav.example.test/'},
        {
          ...safe,
          'accountId': 'label',
          'displayName': '请勿复制 https://host.test/?key=secret',
        },
        {...safe, 'provider': 'nutstore', 'accountId': 'other@example.test'},
      ];
      expect(mergeSourceSyncConfigs(target, wire), 0);
      final unchanged = target.all().single;
      expect(unchanged.id, local.id);
      expect(unchanged.displayName, local.displayName);
      expect(unchanged.credentialRef, local.credentialRef);
      expect(unchanged.lifecycle, SourceLifecycle.configured);
      expect(unchanged.enabled, isTrue);
      expect(unchanged.generation, local.generation);
    },
  );

  test('local records with URL credentials are excluded from export', () {
    final target = openStore();
    target.save(
      _account(
        'webdav',
        'owner',
        'https://dav.example.test/?key=secret',
        '查询凭据',
      ),
    );
    target.save(
      _account(
        'webdav',
        'other',
        'https://user:secret@dav.example.test/',
        '网址凭据',
      ),
    );
    expect(exportSourceSyncConfigs(target), isEmpty);
  });
}

SourceAccount _account(
  String provider,
  String accountId,
  String profile,
  String displayName,
) {
  final id = SourceId(generateUuidV4());
  final now = DateTime.utc(2026, 11, 4);
  return SourceAccount(
    id: id,
    provider: provider,
    accountId: accountId,
    authProfileId: profile,
    displayName: displayName,
    credentialRef: 'comicnotes/$provider/local-keychain-identifier-${id.value}',
    createdAt: now,
    updatedAt: now,
    generation: 5,
    lifecycle: SourceLifecycle.configured,
    enabled: true,
  );
}
