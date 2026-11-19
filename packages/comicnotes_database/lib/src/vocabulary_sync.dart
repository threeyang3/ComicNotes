part of 'sqlite_vocabulary_store.dart';

const _vocabularyKind = 'vocabulary';

extension _VocabularyPersistence on SqliteVocabularyStore {
  static const _matchingKeys =
      '(lookup_key=? OR (lookup_key>=? AND lookup_key<?))';

  static List<Object?> _matchingValues(String key) => [key, '$key:', '$key;'];

  void _attachSync() {
    final data = personalData;
    if (data == null) return;
    if (!identical(data.database, database)) {
      throw ArgumentError('Vocabulary and personal data must share a database');
    }
    data.registerKind(
      _vocabularyKind,
      validate: _validateVocabularySync,
      project: _projectVocabulary,
      isConflict: _vocabularyConflict,
    );
    if (!data.needsBootstrap(_vocabularyKind)) return;
    data.transaction(() {
      for (final row in database.select('SELECT * FROM reading_vocabulary')) {
        final entry = _read(row);
        data.bootstrap(_vocabularyKind, entry.id, _vocabularyValue(entry));
      }
      data.markBootstrapped(_vocabularyKind);
    });
  }

  T _transaction<T>(T Function() action) {
    final data = personalData;
    if (data != null) return data.transaction(action);
    database.execute('SAVEPOINT vocabulary_write');
    try {
      final result = action();
      database.execute('RELEASE SAVEPOINT vocabulary_write');
      return result;
    } catch (_) {
      database.execute('ROLLBACK TO SAVEPOINT vocabulary_write');
      database.execute('RELEASE SAVEPOINT vocabulary_write');
      rethrow;
    }
  }

  void _insertEntry(VocabularyEntry entry, String lookupKey) {
    database.execute(
      '''INSERT INTO reading_vocabulary
      (id,lookup_key,term,context,translation,reading,dictionary_form,
       part_of_speech,explanation,example,notes,document_id,page_id,page_index,
       region_json,text_source_json,page_digest,created_at,updated_at)
      VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET
       lookup_key=excluded.lookup_key,term=excluded.term,context=excluded.context,
       translation=excluded.translation,reading=excluded.reading,
       dictionary_form=excluded.dictionary_form,part_of_speech=excluded.part_of_speech,
       explanation=excluded.explanation,example=excluded.example,notes=excluded.notes,
       document_id=excluded.document_id,page_id=excluded.page_id,page_index=excluded.page_index,
       region_json=excluded.region_json,text_source_json=excluded.text_source_json,
       page_digest=excluded.page_digest,created_at=excluded.created_at,updated_at=excluded.updated_at''',
      [
        entry.id,
        lookupKey,
        ...SqliteVocabularyStore._fields(entry),
        entry.createdAt.toUtc().toIso8601String(),
        entry.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  void _projectVocabulary(String id, List<PersonalDataVersion> versions) {
    final previous = database.select(
      'SELECT * FROM reading_vocabulary WHERE id=?',
      [id],
    );
    final sources = {
      if (previous.isNotEmpty) _vocabularyProvenance(_read(previous.single)),
      for (final version in versions)
        if (version.value case final value?)
          _vocabularyProvenance(_vocabularyFromValue(id, value)),
    };
    if (sources.length > 1) {
      // A stable entry ID cannot move to another book, page revision or box,
      // including when the chosen visible version happens to be a deletion.
      throw const FormatException('同一生词条目的原文来源不一致，未导入这批资料。');
    }
    final chosen = selectPersonalDataVersion(versions);
    final value = chosen.value;
    if (value == null) {
      database.execute('DELETE FROM reading_vocabulary WHERE id=?', [id]);
      return;
    }
    final entry = _vocabularyFromValue(id, value);
    final base = SqliteVocabularyStore._lookupKey(entry);
    final String lookupKey;
    if (previous.isNotEmpty &&
        SqliteVocabularyStore._lookupKey(_read(previous.single)) == base) {
      lookupKey = previous.single['lookup_key'] as String;
    } else {
      final occupied = database.select(
        'SELECT id FROM reading_vocabulary WHERE lookup_key=? AND id<>?',
        [base, id],
      );
      // Independently saved words have different stable IDs. Keep both sets of
      // human text instead of discarding one due to the local dedup index.
      lookupKey = occupied.isEmpty ? base : '$base:$id';
    }
    _insertEntry(entry, lookupKey);
  }
}

String _vocabularyProvenance(VocabularyEntry entry) => personalDataCanonical({
  'documentId': entry.documentId,
  'pageId': entry.pageId,
  'pageIndex': entry.pageIndex,
  'region': entry.region?.toJson(),
  'pageDigest': entry.pageDigest,
  'textSource': entry.textSource?.toJson(),
  'createdAt': entry.createdAt.toUtc().toIso8601String(),
});

extension VocabularySyncAccess on SqliteVocabularyStore {
  bool hasSyncConflict(String id) => _vocabularyConflict(
    personalData?.versions(_vocabularyKind, id) ?? const [],
  );

  List<PersonalDataVersion> syncCandidates(String id) =>
      personalData?.versions(_vocabularyKind, id) ?? const [];

  void resolveSyncConflict(
    String id,
    String selectedKey, {
    required String expectedToken,
  }) {
    final data = personalData;
    if (data == null) throw StateError('Vocabulary sync is not attached');
    data.resolve(
      _vocabularyKind,
      id,
      selectedKey,
      expectedToken: expectedToken,
    );
  }

  /// Duplicate independently saved entries remain visible and editable. This
  /// count is an indexed lookup for the current passage, never a title match.
  int samePassageCount(VocabularyEntry entry) =>
      database
              .select(
                'SELECT COUNT(*) AS count FROM reading_vocabulary '
                'WHERE ${_VocabularyPersistence._matchingKeys}',
                _VocabularyPersistence._matchingValues(
                  SqliteVocabularyStore._lookupKey(entry),
                ),
              )
              .single['count']
          as int;
}

Map<String, Object?> _vocabularyValue(VocabularyEntry entry) => {
  'version': 1,
  'term': entry.term,
  'context': entry.context,
  'translation': entry.translation,
  'reading': entry.reading,
  'dictionaryForm': entry.dictionaryForm,
  'partOfSpeech': entry.partOfSpeech,
  'explanation': entry.explanation,
  'example': entry.example,
  'notes': entry.notes,
  'documentId': entry.documentId,
  'pageId': entry.pageId,
  'pageIndex': entry.pageIndex,
  'region': entry.region?.toJson(),
  'pageDigest': entry.pageDigest,
  'textSource': entry.textSource?.toJson(),
  'createdAt': entry.createdAt.toUtc().toIso8601String(),
  'updatedAt': entry.updatedAt.toUtc().toIso8601String(),
};

void _validateVocabularySync(String id, Map<String, Object?>? value) {
  if (id.isEmpty ||
      id.length > 256 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) {
    throw const FormatException('Invalid vocabulary identity');
  }
  if (value != null) _vocabularyFromValue(id, value);
}

VocabularyEntry _vocabularyFromValue(String id, Map<String, Object?> value) {
  const keys = {
    'version',
    'term',
    'context',
    'translation',
    'reading',
    'dictionaryForm',
    'partOfSpeech',
    'explanation',
    'example',
    'notes',
    'documentId',
    'pageId',
    'pageIndex',
    'region',
    'pageDigest',
    'textSource',
    'createdAt',
    'updatedAt',
  };
  try {
    if (value.length != keys.length ||
        !value.keys.every(keys.contains) ||
        value['version'] != 1) {
      throw const FormatException('Invalid vocabulary sync value');
    }
    String text(String name) {
      final raw = value[name];
      if (raw is! String ||
          RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(raw)) {
        throw const FormatException('Invalid vocabulary text');
      }
      return raw;
    }

    String? identifier(String name, int limit) {
      final raw = value[name];
      if (raw == null) return null;
      if (raw is! String ||
          raw.trim().isEmpty ||
          raw.length > limit ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
        throw const FormatException('Invalid vocabulary source identity');
      }
      return raw;
    }

    DateTime timestamp(String name) {
      final raw = text(name), parsed = DateTime.tryParse(text(name));
      if (parsed == null || !parsed.isUtc || parsed.toIso8601String() != raw) {
        throw const FormatException('Invalid vocabulary timestamp');
      }
      return parsed;
    }

    final rect = value['region'];
    if (rect != null &&
        (rect is! Map ||
            rect.length != 4 ||
            !rect.keys.every(
              const {'left', 'top', 'right', 'bottom'}.contains,
            ))) {
      throw const FormatException('Invalid vocabulary region');
    }
    final source = value['textSource'];
    if (source != null &&
        (source is! Map ||
            !source.keys.every(
              const {
                'fingerprint',
                'href',
                'quote',
                'cfi',
                'prefix',
                'suffix',
                'chapterTitle',
                'bookTitle',
              }.contains,
            ))) {
      throw const FormatException('Invalid vocabulary text source');
    }
    final entry = VocabularyEntry(
      id: id,
      term: text('term'),
      context: text('context'),
      translation: text('translation'),
      reading: text('reading'),
      dictionaryForm: text('dictionaryForm'),
      partOfSpeech: text('partOfSpeech'),
      explanation: text('explanation'),
      example: text('example'),
      notes: text('notes'),
      documentId: identifier('documentId', 256),
      pageId: identifier('pageId', 1024),
      pageIndex: value['pageIndex'] as int?,
      region: rect == null
          ? null
          : NormalizedRect.fromJson(Map<String, Object?>.from(rect as Map)),
      pageDigest: identifier('pageDigest', 64),
      textSource: source == null ? null : VocabularyTextSource.fromJson(source),
      createdAt: timestamp('createdAt'),
      updatedAt: timestamp('updatedAt'),
    );
    SqliteVocabularyStore._validate(entry);
    if (entry.term.trim() != entry.term ||
        entry.context.trim() != entry.context) {
      throw const FormatException('Vocabulary text must be normalized');
    }
    return entry;
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException('Invalid vocabulary sync value');
  }
}

bool _vocabularyConflict(List<PersonalDataVersion> rows) =>
    rows
        .map((row) {
          final value = row.value;
          return personalDataCanonical(
            value == null ? null : ({...value}..remove('updatedAt')),
          );
        })
        .toSet()
        .length >
    1;
