import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'personal_review.dart';

/// Local opinions and explicit source observations live in different records.
/// The application owns the database and runs its normal schema migration.
class PersonalReviewStore extends ChangeNotifier {
  PersonalReviewStore(this.database, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Database? database;
  final DateTime Function() _now;
  final _reviews = <ReviewTarget, PersonalReview>{};
  final _links = <ReviewTarget, List<ReviewSourceIdentity>>{};
  final _sources = <ReviewSourceIdentity, ReviewSourceSnapshot>{};

  PersonalReview? get(ReviewTarget target) {
    final db = database;
    if (db == null) return _reviews[target];
    final rows = db.select(
      'SELECT data FROM personal_reviews WHERE target_type=? AND target_id=?',
      [target.kind.name, target.id],
    );
    return rows.isEmpty ? null : _review(rows.single['data'] as String);
  }

  PersonalReview save(
    ReviewTarget target, {
    required double? rating,
    required String comment,
    required int expectedRevision,
  }) => _save(
    target,
    rating: rating,
    comment: comment,
    expectedRevision: expectedRevision,
  );

  PersonalReview clear(ReviewTarget target, {required int expectedRevision}) =>
      _save(
        target,
        rating: null,
        comment: '',
        expectedRevision: expectedRevision,
        deleted: true,
      );

  PersonalReview _save(
    ReviewTarget target, {
    required double? rating,
    required String comment,
    required int expectedRevision,
    bool deleted = false,
    ReviewSourceIdentity? adoptedFrom,
  }) {
    validatePersonalRating(rating);
    validatePersonalComment(comment);
    final previous = get(target);
    if ((previous?.revision ?? 0) != expectedRevision) {
      throw const ReviewConflictException('评价已在别处修改，请重新打开后再保存。');
    }
    final now = _now().toUtc();
    final next = PersonalReview(
      target: target,
      revision: expectedRevision + 1,
      rating: deleted ? null : rating,
      comment: deleted ? '' : comment.trim(),
      createdAt: previous?.createdAt ?? now,
      updatedAt: now,
      deletedAt: deleted ? now : null,
      adoptedFrom: adoptedFrom,
    );
    final db = database;
    if (db == null) {
      _reviews[target] = next;
    } else {
      final data = jsonEncode(next.toJson());
      if (previous == null) {
        db.execute(
          'INSERT OR IGNORE INTO personal_reviews '
          '(target_type,target_id,revision,data,updated_at,deleted_at) '
          'VALUES (?,?,?,?,?,?)',
          [
            target.kind.name,
            target.id,
            next.revision,
            data,
            now.toIso8601String(),
            next.deletedAt?.toIso8601String(),
          ],
        );
      } else {
        db.execute(
          'UPDATE personal_reviews SET revision=?,data=?,updated_at=?,deleted_at=? '
          'WHERE target_type=? AND target_id=? AND revision=?',
          [
            next.revision,
            data,
            now.toIso8601String(),
            next.deletedAt?.toIso8601String(),
            target.kind.name,
            target.id,
            expectedRevision,
          ],
        );
      }
      if (db.updatedRows != 1) {
        throw const ReviewConflictException('评价已在别处修改，请重新打开后再保存。');
      }
    }
    notifyListeners();
    return next;
  }

  List<ReviewSourceIdentity> linkedSources(ReviewTarget target) {
    final db = database;
    if (db == null) return List.unmodifiable(_links[target] ?? const []);
    return [
      for (final row in db.select(
        'SELECT provider,account_scope,external_type,external_id '
        'FROM personal_review_links WHERE target_type=? AND target_id=? '
        'ORDER BY provider,account_scope',
        [target.kind.name, target.id],
      ))
        ReviewSourceIdentity(
          provider: ReviewSourceProvider.values.byName(
            row['provider'] as String,
          ),
          accountScope: row['account_scope'] as String,
          entityType: row['external_type'] as String,
          entityId: row['external_id'] as String,
        ),
    ];
  }

  /// Links are explicit and one remote opinion cannot silently become two
  /// different local volume/series opinions. Rebinding requires an unlink.
  void linkSource(ReviewTarget target, ReviewSourceIdentity source) {
    final existing = linkedSources(target);
    if (existing.contains(source)) return;
    if (existing.any(
      (value) =>
          value.provider == source.provider &&
          value.accountScope == source.accountScope,
    )) {
      throw const ReviewConflictException('此账号已关联其他条目，请先解除旧关联。');
    }
    final db = database;
    if (db == null) {
      if (_links.values.any((values) => values.contains(source))) {
        throw const ReviewConflictException('这条来源评价已关联另一个单本或系列。');
      }
      _links[target] = [...existing, source];
    } else {
      final assigned = db.select(
        'SELECT target_id FROM personal_review_links '
        'WHERE provider=? AND account_scope=? AND external_type=? AND external_id=?',
        _identityValues(source),
      );
      if (assigned.isNotEmpty) {
        throw const ReviewConflictException('这条来源评价已关联另一个单本或系列。');
      }
      db.execute(
        'INSERT INTO personal_review_links '
        '(target_type,target_id,provider,account_scope,external_type,external_id,created_at) '
        'VALUES (?,?,?,?,?,?,?)',
        [
          target.kind.name,
          target.id,
          ..._identityValues(source),
          _now().toUtc().toIso8601String(),
        ],
      );
    }
    notifyListeners();
  }

  void unlinkSource(ReviewTarget target, ReviewSourceIdentity source) {
    if (!linkedSources(target).contains(source)) return;
    final db = database;
    if (db == null) {
      _links[target] = [..._links[target]!]..remove(source);
      _sources.remove(source);
    } else {
      db.execute(
        'DELETE FROM personal_review_links WHERE target_type=? AND target_id=? '
        'AND provider=? AND account_scope=? AND external_type=? AND external_id=?',
        [target.kind.name, target.id, ..._identityValues(source)],
      );
      db.execute(
        'DELETE FROM personal_review_sources WHERE provider=? AND account_scope=? '
        'AND external_type=? AND external_id=?',
        _identityValues(source),
      );
    }
    // The locally written/adopted opinion is retained after disconnection.
    notifyListeners();
  }

  ReviewSourceSnapshot? sourceSnapshot(
    ReviewTarget target,
    ReviewSourceIdentity source,
  ) {
    if (!linkedSources(target).contains(source)) return null;
    final db = database;
    if (db == null) return _sources[source];
    final rows = db.select(
      'SELECT data FROM personal_review_sources WHERE provider=? AND account_scope=? '
      'AND external_type=? AND external_id=?',
      _identityValues(source),
    );
    return rows.isEmpty
        ? null
        : ReviewSourceSnapshot.fromJson(_json(rows.single['data'] as String));
  }

  ReviewSourceSnapshot recordSourceSnapshot(
    ReviewTarget target,
    ReviewSourceSnapshot snapshot,
  ) {
    if (!linkedSources(target).contains(snapshot.source)) {
      throw const ReviewConflictException('请先确认评价对应的来源条目。');
    }
    final previous = sourceSnapshot(target, snapshot.source);
    if (previous != null && previous.acquiredAt.isAfter(snapshot.acquiredAt)) {
      return previous;
    }
    if (previous != null &&
        previous.sourceRevision == snapshot.sourceRevision &&
        jsonEncode(_snapshotValue(previous)) !=
            jsonEncode(_snapshotValue(snapshot))) {
      throw const ReviewConflictException('相同来源版本返回不同评价，请重新读取后核对。');
    }
    final db = database;
    if (db == null) {
      _sources[snapshot.source] = snapshot;
    } else {
      db.execute(
        'INSERT INTO personal_review_sources '
        '(provider,account_scope,external_type,external_id,data,observed_at) '
        'VALUES (?,?,?,?,?,?) ON CONFLICT(provider,account_scope,external_type,external_id) '
        'DO UPDATE SET data=excluded.data,observed_at=excluded.observed_at',
        [
          ..._identityValues(snapshot.source),
          jsonEncode(snapshot.toJson()),
          snapshot.acquiredAt.toUtc().toIso8601String(),
        ],
      );
    }
    // Observing a platform value never edits, clears or resurrects local data.
    notifyListeners();
    return snapshot;
  }

  PersonalReview adoptSource(
    ReviewTarget target,
    ReviewSourceIdentity source, {
    required int expectedRevision,
    required String expectedSourceRevision,
  }) {
    final snapshot = sourceSnapshot(target, source);
    if (snapshot == null || snapshot.sourceRevision != expectedSourceRevision) {
      throw const ReviewConflictException('来源评价已更新，请重新核对后再采纳。');
    }
    if (!snapshot.deleted && !snapshot.hasRating && !snapshot.hasComment) {
      throw const FormatException('来源未提供评分或短评。');
    }
    final current = get(target);
    return _save(
      target,
      rating: snapshot.hasRating ? snapshot.rating : current?.rating,
      comment: snapshot.hasComment
          ? snapshot.comment ?? ''
          : current?.comment ?? '',
      expectedRevision: expectedRevision,
      deleted: snapshot.deleted,
      adoptedFrom: source,
    );
  }

  /// Versioned exchange data for a future explicit MediaCore adapter. It is
  /// not sent to Obsidian or any platform by this store. Null, empty and deleted
  /// remain distinct; consumers must use the revision as their merge base.
  Map<String, Object?> exportReview(
    ReviewTarget target, {
    required String libraryId,
  }) {
    if (libraryId.trim().isEmpty) throw ArgumentError('libraryId is required');
    final review = get(target);
    final links = linkedSources(target);
    return {
      'protocol': 'manjian-personal-review/v1',
      'libraryId': libraryId,
      'target': target.toJson(),
      'review': review?.toJson(),
      'sources': [
        for (final identity in links)
          {
            'identity': identity.toJson(),
            'snapshot': sourceSnapshot(target, identity)?.toJson(),
          },
      ],
      if (review != null && !review.deleted)
        'mediaCoreCollection': _collectionProjection(libraryId, review),
    };
  }

  Map<String, Object?> _collectionProjection(
    String libraryId,
    PersonalReview review,
  ) {
    final time = review.updatedAt.toUtc().toIso8601String();
    final id = '$libraryId:${review.target.kind.name}:${review.target.id}';
    const basis = 'manual-entry';
    return {
      'protocol': 'media-collection/v1',
      'account_scope': 'manjian:$libraryId',
      'entry_key': id,
      'source_ref': {'provider': 'manjian', 'id': id},
      'observation': {'acquired_at': time, 'method': 'manual'},
      'field_evidence': {
        for (final field in ['comment', if (review.rating != null) 'rating'])
          '/personal/$field': {
            'state': 'observed',
            'basis': basis,
            'observed_at': time,
          },
      },
      'personal': {
        if (review.rating != null)
          'rating': {'value': review.rating, 'scale': 10},
        'comment': review.comment,
      },
      // Existing collection readers cannot express a cleared rating as null.
      // The authoritative v1 envelope above retains that explicit intent for
      // an adapter; this projection must never be treated as a deletion API.
      'extensions': {
        'manjian': {
          'libraryId': libraryId,
          'target': review.target.toJson(),
          'revision': review.revision,
          'ratingExplicitlyEmpty': review.rating == null,
        },
      },
    };
  }
}

List<String> _identityValues(ReviewSourceIdentity source) => [
  source.provider.name,
  source.accountScope,
  source.entityType,
  source.entityId,
];
Map<String, Object?> _snapshotValue(ReviewSourceSnapshot snapshot) => {
  'fields': snapshot.toJson()['fields'],
  'deleted': snapshot.deleted,
};
Map<String, Object?> _json(String text) =>
    Map<String, Object?>.from(jsonDecode(text) as Map);
PersonalReview _review(String text) => PersonalReview.fromJson(_json(text));
