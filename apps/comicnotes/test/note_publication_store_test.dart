import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/notes/note_publication_store.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late String data;
  late String vault;
  late NotePublicationStore store;
  late NotePublicationTarget target;

  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-publication-store-');
    data = p.join(root.path, '应用资料');
    vault = p.join(root.path, '文娱库');
    Directory(data).createSync();
    Directory(vault).createSync();
    store = NotePublicationStore(data);
    target = NotePublicationTarget(
      id: 'stable-target',
      scopeKey: 'series:library-series',
      path: p.join(vault, '作品随记.md'),
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('history survives reopening and moving a verified target', () async {
    await store.save(
      target: target,
      records: [
        NotePublicationRecord(
          annotationId: 'original',
          contentHash: 'a' * 64,
          blockHash: 'b' * 64,
        ),
        const NotePublicationRecord(annotationId: 'legacy'),
      ],
    );
    final reopened = NotePublicationStore(data);
    expect(reopened.targetForScope(target.scopeKey)?.id, target.id);
    expect(reopened.targetForPath(target.path)?.id, target.id);
    final moved = NotePublicationTarget(
      id: target.id,
      scopeKey: target.scopeKey,
      path: p.join(vault, '移到另一个名字.md'),
    );
    await reopened.save(
      target: moved,
      records: [
        NotePublicationRecord(
          annotationId: 'original',
          contentHash: 'c' * 64,
          blockHash: 'd' * 64,
        ),
        NotePublicationRecord(annotationId: 'legacy', blockHash: 'e' * 64),
        const NotePublicationRecord(annotationId: 'added'),
      ],
    );
    final latest = NotePublicationStore(data);
    expect(latest.targetForPath(target.path), isNull);
    expect(latest.targetById(target.id)?.path, moved.path);
    final records = latest.recordsForTarget(target.id);
    expect(records.keys, ['original', 'legacy', 'added']);
    expect(records['original']?.contentHash, 'a' * 64);
    expect(records['original']?.blockHash, 'b' * 64);
    expect(records['legacy']?.contentHash, isNull);
    expect(records['legacy']?.blockHash, 'e' * 64);
    final file = File(p.join(data, NotePublicationStore.fileName));
    file.setLastModifiedSync(DateTime.utc(2020));
    final recordedAt = file.lastModifiedSync();
    await latest.save(target: moved, records: records.values);
    expect(file.lastModifiedSync(), recordedAt);

    await expectLater(
      latest.save(
        target: NotePublicationTarget(
          id: 'another-target',
          scopeKey: 'series:another-series',
          path: moved.path,
        ),
        records: const [],
      ),
      throwsStateError,
    );
    await expectLater(
      latest.save(
        target: NotePublicationTarget(
          id: 'another-target',
          scopeKey: target.scopeKey,
          path: target.path,
        ),
        records: const [],
      ),
      throwsStateError,
    );
    expect(NotePublicationStore(data).targetById(target.id)?.path, moved.path);
  });

  test(
    'damaged history fails closed and retains original metadata bytes',
    () async {
      final file = File(p.join(data, NotePublicationStore.fileName));
      file.writeAsStringSync('{"version":1,"targets":[null]}');
      final original = file.readAsBytesSync();
      expect(
        () => store.targetForScope(target.scopeKey),
        throwsFormatException,
      );
      await expectLater(
        store.save(target: target, records: const []),
        throwsFormatException,
      );
      expect(file.readAsBytesSync(), original);
    },
  );

  test(
    'full backup restores dedup history without the vault or recovery copies',
    () async {
      final db = sqlite3.open(p.join(data, 'comicnotes.sqlite'));
      migrateComicNotesDatabase(db);
      db.dispose();
      final destination = Directory(p.join(root.path, '备份'))..createSync();
      final original = <int>[0xef, 0xbb, 0xbf, ...utf8.encode('# 原文\r\n')];
      File(target.path).writeAsBytesSync(original);
      final recovery = await store.saveRecovery(target.id, original);
      expect(File(recovery).readAsBytesSync(), original);
      await store.save(
        target: target,
        records: [
          NotePublicationRecord(annotationId: 'note', contentHash: 'a' * 64),
        ],
      );
      final library = LibraryBackup(data);
      final backup = await library.create(destination.path);
      final manifest = await library.inspect(backup);
      expect(
        (manifest['files'] as Map).keys,
        unorderedEquals(['comicnotes.sqlite', NotePublicationStore.fileName]),
      );
      await library.prepareRestore(backup);
      const manual = '# 用户修改后的原文';
      File(target.path).writeAsStringSync(manual);
      File(p.join(data, NotePublicationStore.fileName)).deleteSync();
      await library.applyPendingRestore();
      final restored = NotePublicationStore(data);
      expect(restored.targetForScope(target.scopeKey)?.id, target.id);
      expect(
        restored.recordsForTarget(target.id)['note']?.contentHash,
        'a' * 64,
      );
      expect(File(target.path).readAsStringSync(), manual);
      expect(File(recovery).existsSync(), isFalse);
    },
  );
}
