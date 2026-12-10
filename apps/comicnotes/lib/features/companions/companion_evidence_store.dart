import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

import 'companion_codec.dart';
import 'companion_identity.dart';

/// Device-local evidence only. A legacy full-file proof is retained separately
/// when a registered source is sampled; it is not relabelled as a new proof.
final class CompanionEvidenceStore {
  const CompanionEvidenceStore(this.database);
  final Database database;

  CompanionIdentity? sample(DocumentId id, String fingerprint) {
    final row = _row(id, fingerprint);
    if (row == null) return null;
    final identity = CompanionIdentity.fromJson(
      jsonDecode((row['sample_json'] ?? row['identity_json']) as String),
    );
    return identity.isSampled ? identity : null;
  }

  Map<String, Object?>? _row(DocumentId id, String fingerprint) {
    final rows = database.select(
      '''SELECT identity_json,sample_json
      FROM document_companion_identities WHERE document_id=? AND fingerprint=?''',
      [id.value, fingerprint],
    );
    return rows.isEmpty ? null : Map<String, Object?>.from(rows.single);
  }

  void remember(DocumentId id, CompanionIdentity identity) {
    if (!identity.isSampled) throw StateError(tr('新核验档案必须明确使用抽样证据。'));
    final row = _row(id, identity.fingerprint);
    final previous = sample(id, identity.fingerprint);
    if (previous != null) {
      if (!previous.sameContent(identity)) {
        throw StateError(tr('当前样本与已保存样本不同，未改变原文档身份。'));
      }
      return;
    }
    final encoded = companionCanonical(identity.toJson());
    final now = DateTime.now().toUtc().toIso8601String();
    if (row == null) {
      database.execute(
        '''INSERT INTO document_companion_identities
        (document_id,fingerprint,identity_json,verified_at) VALUES (?,?,?,?)''',
        [id.value, identity.fingerprint, encoded, now],
      );
      return;
    }
    final legacy = CompanionIdentity.fromJson(
      jsonDecode(row['identity_json'] as String),
    );
    if (!legacy.sameManifest(identity)) {
      throw StateError(tr('原核验档案的页面索引与当前文件不同，未建立抽样档案。'));
    }
    // Keep legacy identity_json unchanged for historical review and recovery.
    database.execute(
      '''UPDATE document_companion_identities
      SET sample_json=?,verified_at=?
      WHERE document_id=? AND fingerprint=? AND identity_json=? AND sample_json IS NULL''',
      [encoded, now, id.value, identity.fingerprint, row['identity_json']],
    );
    if (database.updatedRows != 1) throw StateError(tr('核验档案已变化，请重试。'));
  }
}
