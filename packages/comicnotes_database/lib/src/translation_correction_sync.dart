part of 'sqlite_translation_store.dart';

const _translationCorrectionKind = 'translation-correction';

/// Only authored corrections enter this journal. The original box and its text
/// are retained as the context of that edit, never as a page-wide OCR cache.
extension _TranslationCorrectionPersistence on SqliteTranslationStore {
  void _attachCorrectionSync() {
    final data = personalData;
    if (data == null) return;
    if (!identical(data.database, database)) {
      throw ArgumentError(
        'Translation and personal data must share a database',
      );
    }
    data.registerKind(
      _translationCorrectionKind,
      validate: _validateCorrection,
      project: _projectCorrection,
      isConflict: _correctionConflict,
      prepareMerge: _prepareCorrectionMerge,
    );
  }

  void _correctionTransaction(void Function() action) {
    final data = personalData;
    if (data == null) {
      _transaction(action);
    } else {
      data.transaction(action);
    }
  }

  void _bootstrapCorrections(TranslationOcrKey key) {
    final data = personalData;
    final scope = key.scopeKey;
    if (data == null) return;
    data.transaction(() {
      // A digest-proven page identity applies to all its retained boxes,
      // including boxes outside the currently selected OCR rectangle.
      for (final row in database.select(
        '''SELECT * FROM translation_regions WHERE scope_key=?
        AND (source_correction IS NOT NULL OR translation_correction IS NOT NULL)''',
        [scope],
      )) {
        final identity = _CorrectionIdentity.fromKey(
          key,
          row['block_id'] as String,
        );
        if (_hasCorrectionIdentity(identity.id)) continue;
        data.bootstrap(
          _translationCorrectionKind,
          identity.id,
          _correctionValue(identity, row),
        );
      }
    });
  }

  bool _hasCorrectionIdentity(String id) => database.select(
    'SELECT 1 FROM personal_data_versions WHERE kind=? AND record_id=? LIMIT 1',
    [_translationCorrectionKind, id],
  ).isNotEmpty;

  void _prepareCorrectionMerge(String id) {
    final data = personalData!;
    if (_hasCorrectionIdentity(id)) return;
    final identity = _CorrectionIdentity.parse(id);
    final rows = database.select(
      '''SELECT * FROM translation_regions WHERE scope_key=? AND block_id=?
      AND (source_correction IS NOT NULL OR translation_correction IS NOT NULL)''',
      [identity.scopeKey, identity.blockId],
    );
    if (rows.isNotEmpty) {
      // Incoming identity has been validated before this hook. Recomputing the
      // exact old scope binds legacy work without reverse-engineering a hash.
      data.bootstrap(
        _translationCorrectionKind,
        id,
        _correctionValue(identity, rows.single),
      );
    }
  }

  void _recordCorrection(TranslationOcrKey key, String blockId) {
    final data = personalData;
    if (data == null) return;
    final row = _region(key, blockId)!;
    final identity = _CorrectionIdentity.fromKey(key, blockId);
    data.write(
      _translationCorrectionKind,
      identity.id,
      _correctionValue(identity, row),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }

  void _projectCorrection(String id, List<PersonalDataVersion> versions) {
    final identity = _CorrectionIdentity.parse(id);
    final chosen = selectPersonalDataVersion(versions);
    final value = chosen.value;
    if (value == null) {
      database.execute(
        '''UPDATE translation_regions SET source_correction=NULL,
        translation_correction=NULL,correction_source_digest=NULL,
        source_revision=source_revision+1,updated_at=?
        WHERE scope_key=? AND block_id=?''',
        [
          chosen.updatedAt.toIso8601String(),
          identity.scopeKey,
          identity.blockId,
        ],
      );
      return;
    }
    database.execute(
      '''INSERT INTO translation_regions
      (scope_key,block_id,block_json,source_correction,translation_correction,
       correction_source_digest,source_revision,updated_at)
      VALUES (?,?,?,?,?,?,1,?)
      ON CONFLICT(scope_key,block_id) DO UPDATE SET
       block_json=excluded.block_json,source_correction=excluded.source_correction,
       translation_correction=excluded.translation_correction,
       correction_source_digest=excluded.correction_source_digest,
       source_revision=source_revision+1,updated_at=excluded.updated_at''',
      [
        identity.scopeKey,
        identity.blockId,
        jsonEncode(value['block']),
        value['sourceCorrection'],
        value['translationCorrection'],
        value['correctionSourceDigest'],
        value['updatedAt'],
      ],
    );
  }
}

extension TranslationCorrectionSyncAccess on SqliteTranslationStore {
  /// Captured when an editor opens. A changed remote correction, reset or OCR
  /// source invalidates that draft's save instead of overwriting unseen work.
  String correctionToken(TranslationOcrKey key, String blockId) {
    _bootstrapCorrections(key);
    final row = _region(key, blockId);
    return translationDigest(
      personalDataCanonical([
        personalData?.token(
          _translationCorrectionKind,
          _CorrectionIdentity.fromKey(key, blockId).id,
        ),
        row?['block_json'],
        row?['source_correction'],
        row?['translation_correction'],
        row?['correction_source_digest'],
        row?['source_revision'],
      ]),
    );
  }

  List<PersonalDataVersion> correctionCandidates(
    TranslationOcrKey key,
    String blockId,
  ) {
    _bootstrapCorrections(key);
    return personalData?.versions(
          _translationCorrectionKind,
          _CorrectionIdentity.fromKey(key, blockId).id,
        ) ??
        const [];
  }

  bool correctionHasConflict(TranslationOcrKey key, String blockId) =>
      _correctionConflict(correctionCandidates(key, blockId));

  /// Old installations stored only an irreversible scope hash. Their authored
  /// text remains local until that exact page is opened, or a validated peer
  /// provides its matching original identity. No document is read to guess it.
  int get untrackedCorrectionCount {
    final data = personalData;
    final revision = data?.revision ?? 0;
    final totalChanges =
        database.select('SELECT total_changes() AS total').single['total']
            as int;
    final cached = _untrackedCorrections;
    if (database.autocommit &&
        cached != null &&
        cached.$1 == revision &&
        cached.$2 == totalChanges)
      return cached.$3;
    final tracked = <String>{
      if (data != null)
        for (final row in database.select(
          'SELECT DISTINCT record_id FROM personal_data_versions WHERE kind=?',
          [_translationCorrectionKind],
        ))
          _CorrectionIdentity.parse(row['record_id'] as String).rowKey,
    };
    final count = database
        .select('''SELECT scope_key,block_id FROM translation_regions
          WHERE source_correction IS NOT NULL OR translation_correction IS NOT NULL''')
        .where(
          (row) => !tracked.contains(
            jsonEncode([row['scope_key'], row['block_id']]),
          ),
        )
        .length;
    // total_changes includes rolled-back statements. Never cache a count
    // observed inside a transaction that its caller could still roll back.
    if (database.autocommit)
      _untrackedCorrections = (revision, totalChanges, count);
    return count;
  }
}

final class _CorrectionIdentity {
  const _CorrectionIdentity(
    this.documentId,
    this.pageId,
    this.pageDigest,
    this.coordinateVersion,
    this.blockId,
  );

  factory _CorrectionIdentity.fromKey(TranslationOcrKey key, String blockId) =>
      _CorrectionIdentity(
        key.documentId.value,
        key.pageId.value,
        key.pageDigest,
        key.coordinateVersion,
        blockId,
      );

  factory _CorrectionIdentity.parse(String id) {
    try {
      final raw = jsonDecode(id);
      if (raw is! List || raw.length != 5 || jsonEncode(raw) != id) {
        throw const FormatException();
      }
      bool identifier(Object? value, int maximum) =>
          value is String &&
          value.trim().isNotEmpty &&
          value.length <= maximum &&
          !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
      if (!identifier(raw[0], 256) ||
          !identifier(raw[1], 1024) ||
          raw[2] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(raw[2] as String) ||
          raw[3] is! int ||
          raw[3] != 1 ||
          !identifier(raw[4], 128)) {
        throw const FormatException();
      }
      return _CorrectionIdentity(
        raw[0] as String,
        raw[1] as String,
        raw[2] as String,
        raw[3] as int,
        raw[4] as String,
      );
    } on Object {
      throw const FormatException('Invalid translation correction identity');
    }
  }

  final String documentId, pageId, pageDigest, blockId;
  final int coordinateVersion;
  String get id =>
      jsonEncode([documentId, pageId, pageDigest, coordinateVersion, blockId]);
  String get scopeKey => translationDigest(
    jsonEncode([documentId, pageId, pageDigest, coordinateVersion]),
  );
  String get rowKey => jsonEncode([scopeKey, blockId]);
}

Map<String, Object?>? _correctionValue(_CorrectionIdentity identity, Row row) {
  if (row['source_correction'] == null &&
      row['translation_correction'] == null) {
    return null;
  }
  return {
    'version': 1,
    'documentId': identity.documentId,
    'pageId': identity.pageId,
    'pageDigest': identity.pageDigest,
    'coordinateVersion': identity.coordinateVersion,
    'block': SqliteTranslationStore._decodeBlock(
      row['block_json'] as String,
    ).toJson(),
    'sourceCorrection': row['source_correction'],
    'translationCorrection': row['translation_correction'],
    'correctionSourceDigest': row['correction_source_digest'],
    'updatedAt': row['updated_at'],
  };
}

void _validateCorrection(String id, Map<String, Object?>? value) {
  final identity = _CorrectionIdentity.parse(id);
  if (value == null) return;
  try {
    const keys = {
      'version',
      'documentId',
      'pageId',
      'pageDigest',
      'coordinateVersion',
      'block',
      'sourceCorrection',
      'translationCorrection',
      'correctionSourceDigest',
      'updatedAt',
    };
    if (value.length != keys.length ||
        !value.keys.every(keys.contains) ||
        value['version'] is! int ||
        value['version'] != 1 ||
        value['documentId'] != identity.documentId ||
        value['pageId'] != identity.pageId ||
        value['pageDigest'] != identity.pageDigest ||
        value['coordinateVersion'] is! int ||
        value['coordinateVersion'] != identity.coordinateVersion) {
      throw const FormatException();
    }
    final block = value['block'];
    if (block is! Map ||
        block.length < 3 ||
        block.length > 4 ||
        !block.keys.every(
          const {'id', 'text', 'region', 'confidence'}.contains,
        ) ||
        block['id'] != identity.blockId ||
        block['text'] is! String ||
        _correctionControls.hasMatch(block['text'] as String)) {
      throw const FormatException();
    }
    final region = block['region'];
    if (region is! Map ||
        region.length != 4 ||
        !region.keys.every(const {'left', 'top', 'right', 'bottom'}.contains)) {
      throw const FormatException();
    }
    TranslationBlock.fromJson(Map<String, Object?>.from(block));
    bool text(Object? text, int maximum) =>
        text == null ||
        text is String &&
            text.trim().isNotEmpty &&
            text.length <= maximum &&
            !_correctionControls.hasMatch(text);
    if (!text(value['sourceCorrection'], 8000) ||
        !text(value['translationCorrection'], 16000) ||
        value['sourceCorrection'] == null &&
            value['translationCorrection'] == null) {
      throw const FormatException();
    }
    final digest = value['correctionSourceDigest'];
    if (value['translationCorrection'] == null
        ? digest != null
        : digest is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException();
    }
    final rawTime = value['updatedAt'];
    final time = rawTime is String ? DateTime.tryParse(rawTime) : null;
    if (time == null || !time.isUtc || time.toIso8601String() != rawTime) {
      throw const FormatException();
    }
  } on Object {
    throw const FormatException('Invalid translation correction value');
  }
}

final _correctionControls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

bool _correctionConflict(List<PersonalDataVersion> versions) =>
    versions
        .map(
          (version) => personalDataCanonical(
            version.value == null
                ? null
                : (Map<String, Object?>.from(version.value!)
                    ..remove('updatedAt')),
          ),
        )
        .toSet()
        .length >
    1;
