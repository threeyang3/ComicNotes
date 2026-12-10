import 'dart:convert';

import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';
import 'personal_data_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'translation_correction_sync.dart';

/// Local reading aid storage. No schema or payload is added to the existing
/// annotation sync/export protocols. The caller owns the SQLite connection.
final class SqliteTranslationStore {
  SqliteTranslationStore(
    this.database, {
    this.maximumOcrCacheEntries = 128,
    this.maximumTranslationCacheEntries = 4000,
    this.personalData,
  }) {
    if (maximumOcrCacheEntries < 1 || maximumTranslationCacheEntries < 1) {
      throw ArgumentError('Translation cache limits must be positive');
    }
    migrateComicNotesDatabase(database);
    _attachCorrectionSync();
  }

  final Database database;
  final SqlitePersonalDataStore? personalData;
  (int, int, int)? _untrackedCorrections;
  final int maximumOcrCacheEntries;
  final int maximumTranslationCacheEntries;

  List<TranslationBlock>? readOcr(TranslationOcrKey key) {
    _bootstrapCorrections(key);
    final rows = database.select(
      'SELECT blocks_json FROM translation_ocr_cache WHERE cache_key=?',
      [key.cacheKey],
    );
    if (rows.isEmpty) return null;
    final blocks = _decodeBlocks(rows.single['blocks_json'] as String);
    database.execute(
      'UPDATE translation_ocr_cache SET updated_at=? WHERE cache_key=?',
      [_now(), key.cacheKey],
    );
    return blocks;
  }

  void saveOcr(TranslationOcrKey key, List<TranslationBlock> blocks) {
    final ids = <String>{};
    if (blocks.length > 256 ||
        blocks.any((block) => !ids.add(block.id)) ||
        blocks.fold<int>(0, (sum, block) => sum + block.text.length) > 64000) {
      throw ArgumentError('OCR blocks are too large or contain duplicate IDs');
    }
    _bootstrapCorrections(key);
    _transaction(() {
      final now = _now();
      database.execute(
        '''INSERT INTO translation_ocr_cache
        (cache_key,scope_key,blocks_json,updated_at) VALUES (?,?,?,?)
        ON CONFLICT(cache_key) DO UPDATE SET
          blocks_json=excluded.blocks_json,updated_at=excluded.updated_at''',
        [
          key.cacheKey,
          key.scopeKey,
          jsonEncode([for (final block in blocks) block.toJson()]),
          now,
        ],
      );
      for (final block in blocks) {
        final previous = _region(key, block.id);
        final changed =
            previous != null &&
            _decodeBlock(previous['block_json'] as String).text != block.text;
        database.execute(
          '''INSERT INTO translation_regions
          (scope_key,block_id,block_json,updated_at) VALUES (?,?,?,?)
          ON CONFLICT(scope_key,block_id) DO UPDATE SET
            block_json=excluded.block_json,
            source_revision=source_revision+?,updated_at=excluded.updated_at''',
          [
            key.scopeKey,
            block.id,
            jsonEncode(block.toJson()),
            now,
            changed ? 1 : 0,
          ],
        );
      }
      final affectedScopes = {
        key.scopeKey,
        for (final row in database.select(
          '''SELECT scope_key FROM translation_ocr_cache
          ORDER BY updated_at DESC,cache_key LIMIT -1 OFFSET ?''',
          [maximumOcrCacheEntries],
        ))
          row['scope_key'] as String,
      };
      _trim('translation_ocr_cache', maximumOcrCacheEntries);
      _pruneUneditedRegions(affectedScopes);
    });
  }

  List<TranslationEntry> entries(
    TranslationOcrKey key, {
    required TranslationEngine engine,
  }) {
    final blocks = readOcr(key) ?? const <TranslationBlock>[];
    final ids = {for (final block in blocks) block.id};
    final result = <TranslationEntry>[
      for (final block in blocks) _entry(key, block, engine, retained: false),
    ];
    // Detection may change after an OS/OCR update. Keep unmatched human work
    // attached to its original source box instead of guessing a new match.
    for (final row in _editedRegions(key)) {
      if (ids.contains(row['block_id'])) continue;
      result.add(
        _entry(
          key,
          _decodeBlock(row['block_json'] as String),
          engine,
          retained: true,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  /// Allows showing saved human work even when no reconstructible OCR cache or
  /// compatible Vision language is currently available on this device.
  List<TranslationEntry> savedCorrections(
    TranslationOcrKey key, {
    required TranslationEngine engine,
  }) {
    _bootstrapCorrections(key);
    return [
      for (final row in _editedRegions(key))
        _entry(
          key,
          _decodeBlock(row['block_json'] as String),
          engine,
          retained: true,
        ),
    ];
  }

  /// Read-only display fallback when the current device cannot recognize
  /// Japanese. Select one latest applicable OCR job from the same page content,
  /// then retain human edits. It never promotes old OCR to a current cache hit.
  /// Exact provider/model results take precedence; otherwise the last saved
  /// machine result is explicitly historical, even if its source text matches.
  List<TranslationEntry> savedResults(
    TranslationOcrKey key, {
    required TranslationEngine engine,
  }) {
    _bootstrapCorrections(key);
    var blocks = const <TranslationBlock>[];
    final jobs = database.select(
      '''SELECT blocks_json FROM translation_ocr_cache
      WHERE scope_key=? ORDER BY updated_at DESC,cache_key DESC LIMIT ?''',
      [key.scopeKey, maximumOcrCacheEntries],
    );
    for (final job in jobs) {
      final applicable = _decodeBlocks(
        job['blocks_json'] as String,
      ).where((block) => _overlapsSelection(key, block)).toList();
      if (applicable.isEmpty) continue;
      blocks = applicable;
      break;
    }
    final ids = {for (final block in blocks) block.id};
    final result = <TranslationEntry>[
      for (final block in blocks)
        _entry(key, block, engine, retained: false, historical: true),
      for (final row in _editedRegions(key))
        if (!ids.contains(row['block_id']))
          _entry(
            key,
            _decodeBlock(row['block_json'] as String),
            engine,
            retained: true,
            historical: true,
          ),
    ];
    return List.unmodifiable(result);
  }

  TranslationEntry _entry(
    TranslationOcrKey key,
    TranslationBlock block,
    TranslationEngine engine, {
    required bool retained,
    bool historical = false,
  }) {
    final row = _region(key, block.id);
    final source = row?['source_correction'] as String?;
    final sourceDigest = translationDigest(source ?? block.text);
    var machine = database.select(
      '''SELECT * FROM translation_machine_cache
      WHERE scope_key=? AND block_id=? AND engine_key=?
      ORDER BY (source_digest=?) DESC,updated_at DESC LIMIT 1''',
      [key.scopeKey, block.id, engine.cacheKey, sourceDigest],
    );
    if (machine.isEmpty && historical) {
      machine = database.select(
        '''SELECT * FROM translation_machine_cache
        WHERE scope_key=? AND block_id=? ORDER BY updated_at DESC,cache_key DESC LIMIT 1''',
        [key.scopeKey, block.id],
      );
    }
    return TranslationEntry(
      block: block,
      sourceCorrection: source,
      sourceRevision: _sourceRevision(row, block),
      machineTranslation: machine.isEmpty
          ? null
          : MachineTranslation(
              text: machine.single['translated_text'] as String,
              sourceDigest: machine.single['source_digest'] as String,
              engineKey: machine.single['engine_key'] as String,
            ),
      translationCorrection: row?['translation_correction'] as String?,
      correctionSourceDigest: row?['correction_source_digest'] as String?,
      retainedCorrection: retained,
      historicalResult: historical,
    );
  }

  void editSource(
    TranslationOcrKey key,
    String blockId,
    String? text, {
    String? expectedToken,
  }) {
    if (text != null && (text.trim().isEmpty || text.length > 8000)) {
      throw ArgumentError('Corrected source must contain 1–8000 characters');
    }
    _requireBlock(key, blockId);
    _correctionTransaction(() {
      if (expectedToken != null &&
          correctionToken(key, blockId) != expectedToken) {
        throw PersonalDataConflictException();
      }
      database.execute(
        '''UPDATE translation_regions SET
        source_correction=?,source_revision=source_revision+1,updated_at=?
        WHERE scope_key=? AND block_id=?''',
        [text, _now(), key.scopeKey, blockId],
      );
      _recordCorrection(key, blockId);
    });
  }

  /// Null explicitly removes the manual override; new machine translations
  /// otherwise remain separate and can never overwrite this column.
  void editTranslation(
    TranslationOcrKey key,
    String blockId,
    String? text, {
    String? expectedToken,
  }) {
    if (text != null && (text.trim().isEmpty || text.length > 16000)) {
      throw ArgumentError(
        'Corrected translation must contain 1–16000 characters',
      );
    }
    final block = _requireBlock(key, blockId);
    final row = _region(key, blockId)!;
    final source = row['source_correction'] as String? ?? block.text;
    _correctionTransaction(() {
      if (expectedToken != null &&
          correctionToken(key, blockId) != expectedToken) {
        throw PersonalDataConflictException();
      }
      database.execute(
        '''UPDATE translation_regions SET
        translation_correction=?,correction_source_digest=?,updated_at=?
        WHERE scope_key=? AND block_id=?''',
        [
          text,
          text == null ? null : translationDigest(source),
          _now(),
          key.scopeKey,
          blockId,
        ],
      );
      _recordCorrection(key, blockId);
    });
  }

  /// The revision is an opaque snapshot token, including effective source and
  /// the persisted edit counter. A late response cannot replace a newer edit or
  /// a re-detected OCR source. Provider/model/prompt and source form the cache.
  bool saveTranslation(
    TranslationOcrKey key,
    String blockId, {
    required int expectedSourceRevision,
    required TranslationEngine engine,
    required String text,
  }) => saveTranslationBatch(
    key,
    engine: engine,
    translations: {
      blockId: (expectedSourceRevision: expectedSourceRevision, text: text),
    },
  ).contains(blockId);

  /// Persist one received response without re-decoding its OCR page and
  /// re-sorting the machine cache for every line. Each source retains its own
  /// compare-and-set check, so one changed line does not discard valid peers.
  /// The transaction rolls back all accepted writes if storage fails.
  Set<String> saveTranslationBatch(
    TranslationOcrKey key, {
    required TranslationEngine engine,
    required Map<String, ({int expectedSourceRevision, String text})>
    translations,
  }) {
    if (translations.isEmpty) return const {};
    if (translations.length > 256 ||
        translations.values.any(
          (value) => value.text.trim().isEmpty || value.text.length > 16000,
        )) {
      throw ArgumentError('Machine translation batch is empty or too large');
    }
    final accepted = <String>{};
    _bootstrapCorrections(key);
    _transaction(() {
      final blocks = {
        for (final block in readOcr(key) ?? const <TranslationBlock>[])
          block.id: block,
      };
      final scope = key.scopeKey;
      final engineKey = engine.cacheKey;
      final placeholders = List.filled(translations.length, '?').join(',');
      final rows = {
        for (final row in database.select(
          'SELECT * FROM translation_regions WHERE scope_key=? '
          'AND block_id IN ($placeholders)',
          [scope, ...translations.keys],
        ))
          row['block_id'] as String: row,
      };
      final now = _now();
      for (final item in translations.entries) {
        final row = rows[item.key];
        if (row == null) continue;
        final block =
            blocks[item.key] ??
            (row['source_correction'] != null ||
                    row['translation_correction'] != null
                ? _decodeBlock(row['block_json'] as String)
                : null);
        if (block == null ||
            _sourceRevision(row, block) != item.value.expectedSourceRevision) {
          continue;
        }
        final sourceDigest = translationDigest(
          row['source_correction'] as String? ?? block.text,
        );
        final cacheKey = translationDigest(
          jsonEncode([scope, item.key, sourceDigest, engineKey]),
        );
        database.execute(
          '''INSERT INTO translation_machine_cache
          (cache_key,scope_key,block_id,engine_key,source_digest,translated_text,updated_at)
          VALUES (?,?,?,?,?,?,?) ON CONFLICT(cache_key) DO UPDATE SET
            translated_text=excluded.translated_text,updated_at=excluded.updated_at''',
          [
            cacheKey,
            scope,
            item.key,
            engineKey,
            sourceDigest,
            item.value.text,
            now,
          ],
        );
        accepted.add(item.key);
      }
      if (accepted.isNotEmpty) {
        _trim('translation_machine_cache', maximumTranslationCacheEntries);
      }
    });
    return Set.unmodifiable(accepted);
  }

  /// Reconstructible cache cleanup deliberately leaves independent human work.
  /// No existing app cache cleanup directory owns these SQLite records.
  void clearMachineCaches() {
    _transaction(() {
      database.execute('DELETE FROM translation_ocr_cache');
      database.execute('DELETE FROM translation_machine_cache');
      database.execute('''DELETE FROM translation_regions
        WHERE source_correction IS NULL AND translation_correction IS NULL''');
    });
  }

  TranslationBlock? _findBlock(TranslationOcrKey key, String id) {
    final cached = readOcr(key);
    if (cached != null) {
      for (final block in cached) {
        if (block.id == id) return block;
      }
    }
    final row = _region(key, id);
    if (row != null &&
        (row['source_correction'] != null ||
            row['translation_correction'] != null)) {
      return _decodeBlock(row['block_json'] as String);
    }
    return null;
  }

  TranslationBlock _requireBlock(TranslationOcrKey key, String id) =>
      _findBlock(key, id) ?? (throw StateError('Unknown translation region'));

  Row? _region(TranslationOcrKey key, String id) {
    final rows = database.select(
      'SELECT * FROM translation_regions WHERE scope_key=? AND block_id=?',
      [key.scopeKey, id],
    );
    return rows.isEmpty ? null : rows.single;
  }

  Iterable<Row> _editedRegions(TranslationOcrKey key) => database
      .select(
        '''
    SELECT * FROM translation_regions WHERE scope_key=?
      AND (source_correction IS NOT NULL OR translation_correction IS NOT NULL)
    ORDER BY updated_at,block_id''',
        [key.scopeKey],
      )
      .where(
        (row) =>
            _overlapsSelection(key, _decodeBlock(row['block_json'] as String)),
      );

  bool _overlapsSelection(TranslationOcrKey key, TranslationBlock block) {
    final box = block.region;
    return box.left < key.region.right &&
        box.right > key.region.left &&
        box.top < key.region.bottom &&
        box.bottom > key.region.top;
  }

  int _sourceRevision(Row? row, TranslationBlock block) => int.parse(
    translationDigest(
      jsonEncode([
        row?['source_revision'] ?? 0,
        row?['source_correction'] ?? block.text,
      ]),
    ).substring(0, 13),
    radix: 16,
  );

  void _trim(String table, int limit) => database.execute(
    '''
    DELETE FROM $table WHERE cache_key IN (
      SELECT cache_key FROM $table ORDER BY updated_at DESC,cache_key LIMIT -1 OFFSET ?
    )''',
    [limit],
  );

  void _pruneUneditedRegions(Iterable<String> scopes) {
    // Replacing one OCR job can orphan boxes on its page; evicting a job can
    // orphan boxes on that evicted page. No other page's JSON needs decoding.
    // Include every retained ROI job for each affected page before pruning.
    for (final scope in scopes) {
      database.execute(
        '''DELETE FROM translation_regions
        WHERE scope_key=?
          AND source_correction IS NULL AND translation_correction IS NULL
          AND block_id NOT IN (
            SELECT json_extract(block.value,'\$.id')
            FROM translation_ocr_cache c,json_each(c.blocks_json) AS block
            WHERE c.scope_key=?
          )''',
        [scope, scope],
      );
    }
  }

  void _transaction(void Function() work) {
    database.execute('SAVEPOINT translation_write');
    try {
      work();
      database.execute('RELEASE SAVEPOINT translation_write');
    } catch (_) {
      database.execute('ROLLBACK TO SAVEPOINT translation_write');
      database.execute('RELEASE SAVEPOINT translation_write');
      rethrow;
    }
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();
  static TranslationBlock _decodeBlock(String value) {
    try {
      return TranslationBlock.fromJson(
        Map<String, Object?>.from(jsonDecode(value) as Map),
      );
    } on Object {
      // A JSON parser error can otherwise include private source text.
      throw FormatException(tr('保存的翻译区域数据无效，未采用。'));
    }
  }

  static List<TranslationBlock> _decodeBlocks(String value) {
    try {
      return [
        for (final block in jsonDecode(value) as List)
          TranslationBlock.fromJson(Map<String, Object?>.from(block as Map)),
      ];
    } on Object {
      throw FormatException(tr('保存的 OCR 缓存数据无效，未采用。'));
    }
  }
}
