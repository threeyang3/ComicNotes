import 'dart:convert';

import 'package:comicnotes/features/sync/quark_source_sync_configs.dart';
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

  test('Quark metadata round trips without device credentials', () {
    final origin = openStore();
    final target = openStore();
    final legacyKey = 'f' * 64;
    final portable = _verifier('a');
    final unenrolled = _account();
    final sources = [
      _account(accountId: 'uid-sha256:${'c' * 64}'),
      unenrolled,
      _account(loginKey: legacyKey),
      _account(pinVerifier: portable),
    ];
    for (final row in sources) {
      origin.save(row);
    }
    final wire = jsonEncode(exportQuarkSourceSyncConfigs(origin));
    expect(wire, isNot(contains(legacyKey)));
    for (final row in sources) {
      expect(wire, isNot(contains(row.credentialRef)));
      expect(wire, isNot(contains(row.id.value)));
    }
    final rows = jsonDecode(wire) as List<Object?>;
    validateQuarkSourceSyncConfigs(rows);
    expect(mergeQuarkSourceSyncConfigs(target, rows), 4);
    expect(mergeQuarkSourceSyncConfigs(target, rows), 0);
    for (final source in sources) {
      final row = target.all().singleWhere(
        (row) => row.accountId == source.accountId,
      );
      expect(row.id, isNot(source.id));
      expect(row.authProfileId, source.authProfileId);
      expect(row.displayName, source.displayName);
      expect(row.credentialRef, 'comicnotes/quark/${row.id.value}');
      expect(row.lifecycle, SourceLifecycle.disconnected);
      expect(row.enabled, isFalse);
      expect(row.quarkLoginKey, isNull);
      expect(
        row.quarkPinVerifier,
        source.quarkPinVerifier ??
            (source.authProfileId == quarkLocalAuthProfileId
                ? quarkLegacyPinVerifier
                : null),
      );
    }
    final relay = exportQuarkSourceSyncConfigs(target);
    expect(
      relay.singleWhere(
        (row) => row['accountId'] == unenrolled.accountId,
      )['quarkPinVerifier'],
      quarkLegacyPinVerifier,
    );
    expect(mergeQuarkSourceSyncConfigs(origin, relay), 0);
    expect(
      origin
          .all()
          .singleWhere((row) => row.id == unenrolled.id)
          .quarkPinVerifier,
      isNull,
    );
    expect(jsonEncode(exportQuarkSourceSyncConfigs(origin)), wire);
  });

  test('Quark sync adds verifier metadata without changing local binding', () {
    final store = openStore();
    final configured = _account();
    final legacy = _account(loginKey: 'b' * 64);
    store.save(configured);
    store.save(legacy);
    final portable = _verifier('a');
    final marker = _wire(configured, quarkLegacyPinVerifier);
    final pendingUpgrade = _wire(configured, portable);
    expect(mergeQuarkSourceSyncConfigs(store, [marker]), 0);
    expect(
      mergeQuarkSourceSyncConfigs(store, [
        {...pendingUpgrade, 'displayName': '不同昵称'},
        _wire(legacy, _verifier('c')),
      ]),
      0,
    );
    expect(mergeQuarkSourceSyncConfigs(store, [pendingUpgrade]), 1);
    expect(mergeQuarkSourceSyncConfigs(store, [marker]), 0);
    expect(
      mergeQuarkSourceSyncConfigs(store, [_wire(configured, _verifier('c'))]),
      0,
    );
    expect(
      mergeQuarkSourceSyncConfigs(store, [_wire(_account(), portable)]),
      0,
    );
    final restored = store.all().singleWhere((row) => row.id == configured.id);
    expect(restored.quarkPinVerifier, portable);
    expect(restored.accountId, configured.accountId);
    expect(restored.displayName, configured.displayName);
    expect(restored.credentialRef, configured.credentialRef);
    expect(restored.lifecycle, configured.lifecycle);
    expect(restored.enabled, configured.enabled);
    expect(restored.generation, configured.generation);
    final original = store.all().singleWhere((row) => row.id == legacy.id);
    expect(original.quarkLoginKey, legacy.quarkLoginKey);
    expect(original.quarkPinVerifier, legacy.quarkPinVerifier);
  });

  test('Quark malformed and ambiguous snapshots do not import any rows', () {
    final target = openStore();
    final portable = _verifier('d');
    final safe = _wire(_account(), portable);
    final other = _wire(_account(), null);
    for (final invalid in [
      safe,
      {...other, 'quarkPinVerifier': portable},
      {...other, 'credentialRef': 'private'},
      {...other, 'quarkPinVerifier': 'f' * 64},
      {...other, 'accountId': 'local:other'},
      {...other, 'displayName': ' name'},
      {...other, 'displayName': 'n' * 257},
      {...other, 'displayName': 'name\nnext'},
      _wire(_account(accountId: 'uid-sha256:${'e' * 64}'), _verifier('e')),
    ]) {
      expect(
        () => validateQuarkSourceSyncConfigs([safe, invalid]),
        throwsFormatException,
      );
      expect(
        () => mergeQuarkSourceSyncConfigs(target, [safe, invalid]),
        throwsFormatException,
      );
      expect(target.all(), isEmpty);
    }
  });
}

String _verifier(String seed) => 'pbkdf2-sha256-v1:${seed * 32}:${seed * 64}';

SourceAccount _account({
  String? accountId,
  String? loginKey,
  String? pinVerifier,
}) {
  final id = SourceId(generateUuidV4());
  final now = DateTime.utc(2026, 11, 8);
  return SourceAccount(
    id: id,
    provider: 'quark',
    accountId: accountId ?? 'local:${generateUuidV4()}',
    authProfileId: accountId == null
        ? quarkLocalAuthProfileId
        : quarkVerifiedAuthProfileId,
    displayName: '夸克读者',
    credentialRef: 'private/fixture/${id.value}',
    createdAt: now,
    updatedAt: now,
    quarkLoginKey: loginKey,
    quarkPinVerifier: pinVerifier,
    generation: 5,
    lifecycle: SourceLifecycle.configured,
    enabled: true,
  );
}

Map<String, Object?> _wire(SourceAccount row, String? verifier) => {
  'provider': row.provider,
  'accountId': row.accountId,
  'authProfileId': row.authProfileId,
  'displayName': row.displayName,
  'quarkPinVerifier': verifier,
};
