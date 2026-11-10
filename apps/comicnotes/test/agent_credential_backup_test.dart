import 'dart:io';

import 'package:comicnotes/features/automation/agent_credential_store.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'library restore preserves current credential instead of reviving the old one',
    () async {
      final f = await _Fixture.create();
      await File('${f.data.path}/agent-enabled').writeAsString('enabled\n');
      await f.credentials.saveToken('token-before-backup');
      final snapshot = await f.backup.create(f.destination.path);
      final manifest = await f.backup.inspect(snapshot);
      expect(manifest['version'], 3);
      expect(manifest['includesCredentials'], isFalse);
      expect((manifest['files'] as Map).containsKey('agent-enabled'), isTrue);
      expect(
        (manifest['files'] as Map).containsKey(
          AgentCredentialStore.referenceFileName,
        ),
        isFalse,
        reason:
            'Active credential references are device state, just like Keychain',
      );
      await f.credentials.saveToken('token-after-backup');
      final current = await f.reference.readAsString();
      await f.backup.prepareRestore(snapshot);
      final previous = (await f.backup.applyPendingRestore())!;
      expect(await f.reference.readAsString(), current);
      expect(await f.credentials.readToken(), 'token-after-backup');
      expect(
        await File('${f.data.path}/agent-enabled').readAsString(),
        'enabled\n',
      );
      expect(
        await File(
          '$previous/${AgentCredentialStore.referenceFileName}',
        ).readAsString(),
        current,
      );
      expect(await f.backup.applyPendingRestore(), isNull);
      f.checkDatabase();
    },
  );

  test(
    'damaged optional credential reference cannot block restoring a library',
    () async {
      final f = await _Fixture.create();
      await f.credentials.saveToken('current');
      final snapshot = await f.backup.create(f.destination.path);
      await f.reference.writeAsString('invalid-reference');
      await f.backup.prepareRestore(snapshot);
      await f.backup.applyPendingRestore();
      f.checkDatabase();
      expect(await f.reference.readAsString(), 'v1:reauthorize\n');
      await expectLater(
        f.credentials.readToken(),
        throwsA(isA<AgentCredentialException>()),
      );
      await f.credentials.saveToken('recovered');
      expect(await f.credentials.readToken(), 'recovered');
    },
  );

  test(
    'pre-reference installations retain the existing restore contract',
    () async {
      final f = await _Fixture.create();
      final snapshot = await f.backup.create(f.destination.path);
      await f.backup.prepareRestore(snapshot);
      await f.backup.applyPendingRestore();
      expect(await f.reference.exists(), isFalse);
      expect(await f.credentials.readToken(), 'legacy');
      f.checkDatabase();
    },
  );
}

class _Fixture {
  _Fixture(this.root, this.data, this.destination);
  final Directory root, data, destination;
  final secrets = <String, String>{'comicnotes/agent/v1/synthetic': 'legacy'};
  LibraryBackup get backup => LibraryBackup(data.path);
  File get reference =>
      File('${data.path}/${AgentCredentialStore.referenceFileName}');
  AgentCredentialStore get credentials => AgentCredentialStore(
    reference: reference,
    legacyKey: 'comicnotes/agent/v1/synthetic',
    readSecret: (key) async => secrets[key],
    writeSecret: (key, value) async {
      secrets[key] = value;
    },
  );

  static Future<_Fixture> create() async {
    final root = await Directory.systemTemp.createTemp('manjian-agent-backup-');
    addTearDown(() => root.delete(recursive: true));
    final data = await Directory('${root.path}/data').create();
    final destination = await Directory('${root.path}/backups').create();
    final db = sqlite3.open('${data.path}/comicnotes.sqlite');
    try {
      migrateComicNotesDatabase(db);
    } finally {
      db.dispose();
    }
    return _Fixture(root, data, destination);
  }

  void checkDatabase() {
    final db = sqlite3.open(
      '${data.path}/comicnotes.sqlite',
      mode: OpenMode.readOnly,
    );
    try {
      expect(db.userVersion, comicNotesSchemaVersion);
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      db.dispose();
    }
  }
}
