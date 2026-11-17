import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';

/// A saved word or phrase and the passage in which the reader encountered it.
/// AI explanations are editable text; source metadata is kept locally only.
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
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// Device-local vocabulary, kept apart from evictable OCR/translation caches.
/// The caller owns the SQLite connection. No sync payload or network work is
/// added by this store; the existing whole-database backup includes these rows.
final class SqliteVocabularyStore {
  SqliteVocabularyStore(this.database) {
    migrateComicNotesDatabase(database);
  }

  final Database database;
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
  }) {
    final normalizedTerm = term.trim();
    final normalizedContext = context.trim();
    if (normalizedTerm.length > maximumTermLength ||
        normalizedContext.length > maximumContextLength) {
      throw ArgumentError('Vocabulary search exceeds its limits');
    }
    final rows = database.select(
      'SELECT * FROM reading_vocabulary WHERE lookup_key=?',
      [_identityKey(normalizedTerm, normalizedContext, documentId, pageId)],
    );
    return rows.isEmpty ? null : _read(rows.single);
  }

  /// Search uses literal substrings: '%' and '_' in a phrase are not wildcards.
  List<VocabularyEntry> list({
    String query = '',
    int limit = 500,
    int offset = 0,
  }) {
    if (limit < 1 || limit > 1000 || offset < 0 || query.length > 16000) {
      throw ArgumentError('Invalid vocabulary search limits');
    }
    final input = query.trim();
    final pattern =
        '%${input.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';
    final rows = database.select(
      '''SELECT * FROM reading_vocabulary
      ${input.isEmpty ? '' : "WHERE term LIKE ? ESCAPE '!' OR reading LIKE ? ESCAPE '!' OR translation LIKE ? ESCAPE '!' OR context LIKE ? ESCAPE '!' OR dictionary_form LIKE ? ESCAPE '!' OR notes LIKE ? ESCAPE '!'"}
      ORDER BY updated_at DESC,id LIMIT ? OFFSET ?''',
      [if (input.isNotEmpty) ...List.filled(6, pattern), limit, offset],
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
      createdAt: now,
      updatedAt: now,
    );
    _validate(entry);
    final key = _lookupKey(entry);
    database.execute(
      '''INSERT INTO reading_vocabulary
      (id,lookup_key,term,context,translation,reading,dictionary_form,
       part_of_speech,explanation,example,notes,document_id,page_id,page_index,
       region_json,created_at,updated_at)
      VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(lookup_key) DO NOTHING''',
      [
        entry.id,
        key,
        ..._fields(entry),
        now.toIso8601String(),
        now.toIso8601String(),
      ],
    );
    return _read(
      database.select('SELECT * FROM reading_vocabulary WHERE lookup_key=?', [
        key,
      ]).single,
    );
  }

  /// Explicit editing is the only operation that replaces saved study text.
  VocabularyEntry update(VocabularyEntry entry) {
    final normalized = entry.copyWith(
      term: entry.term.trim(),
      context: entry.context.trim(),
    );
    _validate(normalized);
    if (get(entry.id) == null) {
      throw StateError('Vocabulary entry no longer exists');
    }
    final key = _lookupKey(normalized);
    final duplicate = database.select(
      'SELECT id FROM reading_vocabulary WHERE lookup_key=? AND id<>?',
      [key, entry.id],
    );
    if (duplicate.isNotEmpty) {
      throw StateError('The same phrase and passage are already saved');
    }
    database.execute(
      '''UPDATE reading_vocabulary SET
      lookup_key=?,term=?,context=?,translation=?,reading=?,dictionary_form=?,
      part_of_speech=?,explanation=?,example=?,notes=?,document_id=?,page_id=?,
      page_index=?,region_json=?,updated_at=? WHERE id=?''',
      [
        key,
        ..._fields(normalized),
        DateTime.now().toUtc().toIso8601String(),
        entry.id,
      ],
    );
    return get(entry.id)!;
  }

  void delete(String id) {
    database.execute('DELETE FROM reading_vocabulary WHERE id=?', [id]);
  }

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
  ];

  static String _lookupKey(VocabularyEntry entry) =>
      _identityKey(entry.term, entry.context, entry.documentId, entry.pageId);

  static String _identityKey(
    String term,
    String context,
    String? documentId,
    String? pageId,
  ) => sha256
      .convert(utf8.encode(jsonEncode([term, context, documentId, pageId])))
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
        (entry.pageIndex != null && entry.pageIndex! < 0)) {
      throw ArgumentError('Vocabulary entry is empty or exceeds its limits');
    }
  }

  static VocabularyEntry _read(Row row) => VocabularyEntry(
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
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );
}
