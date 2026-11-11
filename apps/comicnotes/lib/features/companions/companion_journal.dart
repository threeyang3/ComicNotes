import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'companion_model.dart';
import 'companion_storage.dart';

final class CompanionPublication {
  CompanionPublication(this.data);
  final Map<String, Object?> data;
  String get operation => data['operation_id'] as String;
  String get state => data['state'] as String;
  String get filename => data['filename'] as String;
  String get revision => data['revision'] as String;
  String get libraryRevision => data['library_revision'] as String;
  String get verificationKind =>
      data['verification_kind'] as String? ?? 'full-v1';
  String? get error => data['error'] as String?;
  DateTime get updatedAt => DateTime.parse(data['updated_at'] as String);
  ManjianCompanion get snapshot =>
      ManjianCompanion.decode(data['payload'] as String);
  Set<String> get parents =>
      (jsonDecode(data['parents'] as String) as List).cast<String>().toSet();
}

/// Publication intent is independent of the library save transaction. Startup
/// never resumes cloud writes; retries use the same persisted payload and name.
class CompanionJournal {
  CompanionJournal(this.database);
  final Database database;

  CompanionPublication? latest(DocumentId id, CompanionTarget target) {
    final rows = database.select(
      '''SELECT * FROM document_companion_publications
      WHERE document_id=? AND source_id=? AND locator=?
      ORDER BY updated_at DESC,operation_id DESC LIMIT 1''',
      [id.value, target.source.id.value, target.locator.value],
    );
    return rows.isEmpty
        ? null
        : CompanionPublication(Map<String, Object?>.from(rows.single));
  }

  CompanionPublication? find(String operation) {
    final rows = database.select(
      '''SELECT * FROM document_companion_publications
      WHERE operation_id=?''',
      [operation],
    );
    return rows.isEmpty
        ? null
        : CompanionPublication(Map<String, Object?>.from(rows.single));
  }

  CompanionPublication prepare({
    required DocumentId id,
    required CompanionLocation location,
    required ManjianCompanion snapshot,
    required String libraryRevision,
    required String libraryFields,
    required String filename,
  }) {
    final operation = generateUuidV4();
    database.execute(
      '''INSERT INTO document_companion_publications
      (operation_id,document_id,source_id,locator,comic_path,source_stamp,
       file_sha256,library_revision,library_fields,filename,revision,parents,
       payload,state,updated_at,verification_kind,evidence_digest)
      VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,'prepared',?,?,?)''',
      [
        operation, id.value, location.target.source.id.value,
        location.target.locator.value, location.path, location.stamp,
        // Empty means unknown; never put a sample digest in a file-SHA column.
        snapshot.identity.fileSha256 ?? '', libraryRevision, libraryFields,
        filename, snapshot.revision, jsonEncode(snapshot.parents),
        snapshot.encode(), DateTime.now().toUtc().toIso8601String(),
        snapshot.identity.verificationKind, snapshot.identity.evidenceDigest,
      ],
    );
    return find(operation)!;
  }

  void mark(String operation, String state, [String? error]) {
    database.execute(
      '''UPDATE document_companion_publications
      SET state=?,error=?,updated_at=? WHERE operation_id=?''',
      [state, error, DateTime.now().toUtc().toIso8601String(), operation],
    );
  }
}
