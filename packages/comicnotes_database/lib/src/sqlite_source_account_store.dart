import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';
import 'database_schema.dart';

class SqliteSourceAccountStore implements SourceAccountStore {
  SqliteSourceAccountStore(this.database) {
    migrateComicNotesDatabase(database);
  }
  final Database database;
  @override
  List<SourceAccount> all() => [
    for (final r in database.select(
      'SELECT * FROM source_accounts ORDER BY created_at, id',
    ))
      SourceAccount(
        id: SourceId(r['id'] as String),
        provider: r['provider'] as String,
        accountId: r['account_id'] as String,
        authProfileId: r['auth_profile_id'] as String,
        displayName: r['display_name'] as String,
        credentialRef: r['credential_ref'] as String,
        quarkLoginKey: r['quark_login_key'] as String?,
        quarkPinVerifier: r['quark_pin_verifier'] as String?,
        lifecycle: SourceLifecycle.values.byName(r['lifecycle'] as String),
        enabled: r['enabled'] == 1,
        generation: r['generation'] as int,
        createdAt: DateTime.parse(r['created_at'] as String),
        updatedAt: DateTime.parse(r['updated_at'] as String),
      ),
  ];
  @override
  void save(SourceAccount a) {
    database.execute(
      '''INSERT INTO source_accounts
        (id,provider,account_id,auth_profile_id,display_name,credential_ref,lifecycle,
         enabled,generation,created_at,updated_at,quark_login_key,quark_pin_verifier)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET display_name=excluded.display_name,
      auth_profile_id=excluded.auth_profile_id, credential_ref=excluded.credential_ref,
      lifecycle=excluded.lifecycle, enabled=excluded.enabled,
      generation=excluded.generation, updated_at=excluded.updated_at,
      quark_login_key=COALESCE(source_accounts.quark_login_key,excluded.quark_login_key),
      quark_pin_verifier=COALESCE(NULLIF(source_accounts.quark_pin_verifier,'legacy'),
        excluded.quark_pin_verifier,source_accounts.quark_pin_verifier)
      WHERE source_accounts.provider=excluded.provider
        AND source_accounts.account_id=excluded.account_id
        AND (source_accounts.provider='baidu' OR
          (source_accounts.auth_profile_id=excluded.auth_profile_id AND
            (source_accounts.provider='115' OR
              source_accounts.credential_ref=excluded.credential_ref)))
        AND (source_accounts.quark_login_key IS NULL OR excluded.quark_login_key IS NULL
        OR source_accounts.quark_login_key=excluded.quark_login_key)
        AND (source_accounts.quark_pin_verifier IS NULL OR source_accounts.quark_pin_verifier='legacy'
        OR excluded.quark_pin_verifier IS NULL
        OR source_accounts.quark_pin_verifier=excluded.quark_pin_verifier)''',
      [
        a.id.value,
        a.provider,
        a.accountId,
        a.authProfileId,
        a.displayName,
        a.credentialRef,
        a.lifecycle.name,
        a.enabled ? 1 : 0,
        a.generation,
        a.createdAt.toIso8601String(),
        a.updatedAt.toIso8601String(),
        a.quarkLoginKey,
        a.quarkPinVerifier,
      ],
    );
    if (database.updatedRows == 0) {
      throw const AccountException(AccountProblem.accountMismatch);
    }
  }
}
