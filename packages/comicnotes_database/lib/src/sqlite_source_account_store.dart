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
      '''INSERT INTO source_accounts VALUES (?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET display_name=excluded.display_name,
      lifecycle=excluded.lifecycle, enabled=excluded.enabled,
      generation=excluded.generation, updated_at=excluded.updated_at''',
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
      ],
    );
  }
}
