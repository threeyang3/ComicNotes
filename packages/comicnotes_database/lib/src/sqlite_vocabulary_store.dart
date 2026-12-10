import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';
import 'personal_data_store.dart';
import 'vocabulary_text_source.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'vocabulary_sync.dart';

/// A saved word or phrase and the passage in which the reader encountered it.
/// AI explanations become saved study text only through an explicit collection.
/// Source metadata is excluded from translation requests.
final class VocabularyEntry {
  const VocabularyEntry({
    required this.id,
    required this.term,
    required this.createdAt,
    required this.updatedAt,
    this.context = '',
    this.translation = '',
    this.reading = '',
    this.dictionaryForm = '',
    this.partOfSpeech = '',
    this.explanation = '',
    this.example = '',
    this.notes = '',
    this.documentId,
    this.pageId,
    this.pageIndex,
    this.region,
    this.pageDigest,
    this.textSource,
    this.syncToken,
  });

  final String id;
  final String term;
  final String context;
  final String translation;
  final String reading;
  final String dictionaryForm;
  final String partOfSpeech;
  final String explanation;
  final String example;
  final String notes;
  final String? documentId;
  final String? pageId;
  final int? pageIndex;
  final NormalizedRect? region;

  /// Exact bytes of an already-read comic page, when available. Older entries
  /// retain their original IDs without inventing a content proof.
  final String? pageDigest;
  final VocabularyTextSource? textSource;

  /// Snapshot of the causal heads, used to protect an open editor's draft.
  final String? syncToken;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Editing study text retains its source and creation time.
  VocabularyEntry copyWith({
    String? term,
    String? context,
    String? translation,
    String? reading,
    String? dictionaryForm,
    String? partOfSpeech,
    String? explanation,
    String? example,
    String? notes,
  }) => VocabularyEntry(
    id: id,
    term: term ?? this.term,
    context: context ?? this.context,
    translation: translation ?? this.translation,
    reading: reading ?? this.reading,
    dictionaryForm: dictionaryForm ?? this.dictionaryForm,
    partOfSpeech: partOfSpeech ?? this.partOfSpeech,
    explanation: explanation ?? this.explanation,
    example: example ?? this.example,
    notes: notes ?? this.notes,
    documentId: documentId,
    pageId: pageId,
    pageIndex: pageIndex,
    region: region,
    pageDigest: pageDigest,
    textSource: textSource,
    syncToken: syncToken,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// Saved vocabulary stays separate from evictable OCR/translation caches.
/// Optional personal-data tracking uses the same SQLite transaction as edits;
/// this store never opens a network connection. The caller owns the database.
final class SqliteVocabularyStore {
  SqliteVocabularyStore(this.database, {this.personalData}) {
    migrateComicNotesDatabase(database);
    _attachSync();
  }

  final Database database;
  final SqlitePersonalDataStore? personalData;
  static const maximumTermLength = 2000;
  static const maximumContextLength = 16000;

  VocabularyEntry? get(String id) {
    final rows = database.select(
      'SELECT * FROM reading_vocabulary WHERE id=?',
      [id],
    );
    return rows.isEmpty ? null : _read(rows.single);
  }

  /// Check whether this passage was already saved, using the same normalized
  /// identity as [add]. This lets the UI report that a repeat kept prior edits.
  VocabularyEntry? findMatching({
    required String term,
    String context = '',
    String? documentId,
    String? pageId,
    String? pageDigest,
    NormalizedRect? region,
    VocabularyTextSource? textSource,
  }) {
    final normalizedTerm = term.trim();
    final normalizedContext = context.trim();
    if (normalizedTerm.length > maximumTermLength ||
        normalizedContext.length > maximumContextLength) {
      throw ArgumentError('Vocabulary search exceeds its limits');
    }
    _validateTextSource(textSource, documentId: documentId, pageId: pageId);
    final key = _identityKey(
      normalizedTerm,
      normalizedContext,
      documentId,
      pageId,
      textSource,
      pageDigest,
      region,
    );
    final rows = database.select(
      'SELECT * FROM reading_vocabulary WHERE ${_VocabularyPersistence._matchingKeys} '
      'ORDER BY id LIMIT 1',
      _VocabularyPersistence._matchingValues(key),
    );
    return rows.isEmpty ? null : _read(rows.single);
  }

  /// Search uses literal substrings: '%' and '_' in a phrase are not wildcards.
  List<VocabularyEntry> list({
    String query = '',
    int limit = 500,
    int offset = 0,
    Set<SeriesId> excludedSeries = const {},
  }) {
    if (limit < 1 || limit > 1000 || offset < 0 || query.length > 16000) {
      throw ArgumentError('Invalid vocabulary search limits');
    }
    final input = query.trim();
    final pattern =
        '%${input.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';
    final predicates = [
      if (input.isNotEmpty)
        "(term LIKE ? ESCAPE '!' OR reading LIKE ? ESCAPE '!' OR translation LIKE ? ESCAPE '!' OR context LIKE ? ESCAPE '!' OR dictionary_form LIKE ? ESCAPE '!' OR notes LIKE ? ESCAPE '!')",
      if (excludedSeries.isNotEmpty)
        '''NOT EXISTS (
          SELECT 1 FROM publication_documents pd
          JOIN publications p ON p.id = pd.publication_id
          WHERE p.series_id IN (SELECT value FROM json_each(?))
          AND pd.document_id = COALESCE(
            (SELECT id FROM documents WHERE id = reading_vocabulary.document_id),
            (SELECT document_id FROM library_synced_aliases
              WHERE peer_document_id = reading_vocabulary.document_id)
          )
        )''',
    ];
    final rows = database.select(
      '''SELECT * FROM reading_vocabulary
      ${predicates.isEmpty ? '' : 'WHERE ${predicates.join(' AND ')}'}
      ORDER BY updated_at DESC,id LIMIT ? OFFSET ?''',
      [
        if (input.isNotEmpty) ...List.filled(6, pattern),
        if (excludedSeries.isNotEmpty)
          jsonEncode([for (final id in excludedSeries) id.value]),
        limit,
        offset,
      ],
    );
    return [for (final row in rows) _read(row)];
  }

  /// Adding the same phrase from the same passage returns the saved entry.
  /// In particular a fresh AI reply can never silently replace a reader's edit.
  VocabularyEntry add({
    required String term,
    String context = '',
    String translation = '',
    String reading = '',
    String dictionaryForm = '',
    String partOfSpeech = '',
    String explanation = '',
    String example = '',
    String notes = '',
    String? documentId,
    String? pageId,
    int? pageIndex,
    NormalizedRect? region,
    String? pageDigest,
    VocabularyTextSource? textSource,
  }) {
    final now = DateTime.now().toUtc();
    final entry = VocabularyEntry(
      id: generateUuidV4(),
      term: term.trim(),
      context: context.trim(),
      translation: translation,
      reading: reading,
      dictionaryForm: dictionaryForm,
      partOfSpeech: partOfSpeech,
      explanation: explanation,
      example: example,
      notes: notes,
      documentId: documentId,
      pageId: pageId,
      pageIndex: pageIndex,
      region: region,
      pageDigest: pageDigest,
      textSource: textSource,
      createdAt: now,
      updatedAt: now,
    );
    _validate(entry);
    final key = _lookupKey(entry);
    return _transaction(() {
      final duplicate = database.select(
        'SELECT * FROM reading_vocabulary WHERE ${_VocabularyPersistence._matchingKeys} '
        'ORDER BY id LIMIT 1',
        _VocabularyPersistence._matchingValues(key),
      );
      if (duplicate.isNotEmpty) return _read(duplicate.single);
      _insertEntry(entry, key);
      personalData?.write(
        _vocabularyKind,
        entry.id,
        _vocabularyValue(entry),
        updatedAt: now,
      );
      return get(entry.id)!;
    });
  }

  /// Explicit editing is the only operation that replaces saved study text.
  VocabularyEntry update(VocabularyEntry entry) {
    final existing = get(entry.id);
    if (existing == null) {
      if (personalData != null) {
        throw PersonalDataConflictException(tr('词条已在别处删除，请先核对同步版本；当前草稿仍保留。'));
      }
      throw StateError('Vocabulary entry no longer exists');
    }
    // Source positions and creation times are immutable even if a caller builds
    // an entry manually instead of using copyWith. Editing a word cannot move
    // its return target to a different book or revision.
    final normalized = existing.copyWith(
      term: entry.term.trim(),
      context: entry.context.trim(),
      translation: entry.translation,
      reading: entry.reading,
      dictionaryForm: entry.dictionaryForm,
      partOfSpeech: entry.partOfSpeech,
      explanation: entry.explanation,
      example: entry.example,
      notes: entry.notes,
    );
    _validate(normalized);
    final key = _lookupKey(normalized), previousKey = _lookupKey(existing);
    final duplicate = database.select(
      'SELECT id FROM reading_vocabulary WHERE (${_VocabularyPersistence._matchingKeys}) AND id<>?',
      [..._VocabularyPersistence._matchingValues(key), entry.id],
    );
    if (key != previousKey && duplicate.isNotEmpty) {
      throw StateError('The same phrase and passage are already saved');
    }
    return _transaction(() {
      final now = DateTime.now().toUtc();
      if (personalData != null && entry.syncToken == null) {
        throw PersonalDataConflictException(tr('词条已更新，请重新打开后保存；当前草稿仍保留。'));
      }
      final storedKey = key == previousKey
          ? database.select(
                  'SELECT lookup_key FROM reading_vocabulary WHERE id=?',
                  [entry.id],
                ).single['lookup_key']
                as String
          : key;
      database.execute(
        '''UPDATE reading_vocabulary SET
        lookup_key=?,term=?,context=?,translation=?,reading=?,dictionary_form=?,
        part_of_speech=?,explanation=?,example=?,notes=?,document_id=?,page_id=?,
        page_index=?,region_json=?,text_source_json=?,page_digest=?,updated_at=? WHERE id=?''',
        [storedKey, ..._fields(normalized), now.toIso8601String(), entry.id],
      );
      final result = get(entry.id)!;
      personalData?.write(
        _vocabularyKind,
        entry.id,
        _vocabularyValue(result),
        expectedToken: entry.syncToken,
        updatedAt: now,
      );
      return get(entry.id)!;
    });
  }

  void delete(String id, {String? expectedToken}) => _transaction(() {
    final data = personalData;
    if (data != null &&
        (expectedToken != null &&
                data.token(_vocabularyKind, id) != expectedToken ||
            hasSyncConflict(id))) {
      throw PersonalDataConflictException();
    }
    if (get(id) == null) return;
    personalData?.write(
      _vocabularyKind,
      id,
      null,
      expectedToken: expectedToken,
    );
    database.execute('DELETE FROM reading_vocabulary WHERE id=?', [id]);
  });

  static List<Object?> _fields(VocabularyEntry entry) => [
    entry.term,
    entry.context,
    entry.translation,
    entry.reading,
    entry.dictionaryForm,
    entry.partOfSpeech,
    entry.explanation,
    entry.example,
    entry.notes,
    entry.documentId,
    entry.pageId,
    entry.pageIndex,
    entry.region == null ? null : jsonEncode(entry.region!.toJson()),
    entry.textSource == null ? null : jsonEncode(entry.textSource!.toJson()),
    entry.pageDigest,
  ];

  static String _lookupKey(VocabularyEntry entry) => _identityKey(
    entry.term,
    entry.context,
    entry.documentId,
    entry.pageId,
    entry.textSource,
    entry.pageDigest,
    entry.region,
  );

  static String _identityKey(
    String term,
    String context,
    String? documentId,
    String? pageId,
    VocabularyTextSource? textSource,
    String? pageDigest,
    NormalizedRect? region,
  ) => sha256
      .convert(
        utf8.encode(
          jsonEncode(
            textSource == null
                // Old entries have no proof of page bytes and keep their
                // original key. New proven entries include the exact box.
                ? pageDigest == null
                      ? [term, context, documentId, pageId]
                      : [
                          'comic-v2',
                          term,
                          context,
                          documentId,
                          pageId,
                          pageDigest,
                          region?.toJson(),
                        ]
                : [
                    'epub-v1',
                    term,
                    documentId,
                    textSource.fingerprint,
                    textSource.href,
                    textSource.cfi,
                    if (textSource.cfi == null) ...[
                      textSource.quote,
                      textSource.prefix,
                      textSource.suffix,
                    ],
                  ],
          ),
        ),
      )
      .toString();

  static void _validate(VocabularyEntry entry) {
    if (entry.id.isEmpty ||
        entry.id.length > 256 ||
        entry.term.trim().isEmpty ||
        entry.term.length > maximumTermLength ||
        entry.context.length > maximumContextLength ||
        entry.translation.length > 16000 ||
        entry.reading.length > 4000 ||
        entry.dictionaryForm.length > 4000 ||
        entry.partOfSpeech.length > 1000 ||
        entry.explanation.length > 32000 ||
        entry.example.length > 16000 ||
        entry.notes.length > 16000 ||
        (entry.documentId?.length ?? 0) > 256 ||
        (entry.pageId?.length ?? 0) > 1024 ||
        (entry.pageIndex != null && entry.pageIndex! < 0) ||
        (entry.pageDigest != null &&
            (!RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.pageDigest!) ||
                entry.documentId == null ||
                entry.pageId == null ||
                entry.textSource != null))) {
      throw ArgumentError('Vocabulary entry is empty or exceeds its limits');
    }
    _validateTextSource(
      entry.textSource,
      documentId: entry.documentId,
      pageId: entry.pageId,
      pageIndex: entry.pageIndex,
      region: entry.region,
    );
  }

  static void _validateTextSource(
    VocabularyTextSource? source, {
    required String? documentId,
    String? pageId,
    int? pageIndex,
    NormalizedRect? region,
  }) {
    if (source == null) return;
    source.validate();
    if (documentId == null ||
        documentId.trim().isEmpty ||
        documentId.length > 256 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(documentId) ||
        pageId != null ||
        pageIndex != null ||
        region != null) {
      throw ArgumentError('An EPUB source requires only a valid document ID');
    }
  }

  static VocabularyTextSource? _readTextSource(Row row) {
    final raw = row['text_source_json'];
    if (raw == null) return null;
    if (raw is! String || raw.length > 196608) return null;
    try {
      final source = VocabularyTextSource.fromJson(jsonDecode(raw));
      // Imported rows must satisfy the same source boundary as newly added
      // entries. Mixed image/EPUB metadata does not describe a reliable target.
      if (row['region_json'] != null) return null;
      _validateTextSource(
        source,
        documentId: row['document_id'] as String?,
        pageId: row['page_id'] as String?,
        pageIndex: row['page_index'] as int?,
      );
      return source;
    } on FormatException {
      // Personal vocabulary stays readable if an imported source is damaged.
      // A missing anchor disables return-to-source instead of guessing a book.
      return null;
    } on ArgumentError {
      return null;
    }
  }

  VocabularyEntry _read(Row row) => VocabularyEntry(
    id: row['id'] as String,
    term: row['term'] as String,
    context: row['context'] as String,
    translation: row['translation'] as String,
    reading: row['reading'] as String,
    dictionaryForm: row['dictionary_form'] as String,
    partOfSpeech: row['part_of_speech'] as String,
    explanation: row['explanation'] as String,
    example: row['example'] as String,
    notes: row['notes'] as String,
    documentId: row['document_id'] as String?,
    pageId: row['page_id'] as String?,
    pageIndex: row['page_index'] as int?,
    region: row['region_json'] == null
        ? null
        : NormalizedRect.fromJson(
            Map<String, Object?>.from(
              jsonDecode(row['region_json'] as String) as Map,
            ),
          ),
    textSource: _readTextSource(row),
    pageDigest: row['page_digest'] as String?,
    syncToken: personalData?.token(_vocabularyKind, row['id'] as String),
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );
}
