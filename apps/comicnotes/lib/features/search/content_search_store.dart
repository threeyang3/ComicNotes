import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as html;
import 'package:html/parser.dart' show parse;
import 'package:sqlite3/sqlite3.dart';

enum ContentSearchKind { ocr, epub }

/// A local search observation, never a portable source or a reading position.
final class ContentSearchHit {
  const ContentSearchHit({
    required this.id,
    required this.documentId,
    required this.fingerprint,
    required this.kind,
    required this.pageIndex,
    required this.unitKey,
    required this.contentDigest,
    required String title,
    required this.snippet,
    this.pageId,
  }) : _title = title;

  final String id, documentId, fingerprint, unitKey, contentDigest;
  final String _title, snippet;
  String get title => kind == ContentSearchKind.ocr
      ? trf('第 {page} 页 · 已识别文字', {'page': pageIndex + 1})
      : _title;
  final String? pageId;
  final int pageIndex;
  final ContentSearchKind kind;
}

final class ContentSearchResults {
  const ContentSearchResults(this.total, this.hits);
  final int total;
  final List<ContentSearchHit> hits;
}

final class ContentSearchCoverage {
  const ContentSearchCoverage({
    this.documents = 0,
    this.ocrPages = 0,
    this.epubChapters = 0,
    this.textBytes = 0,
  });
  final int documents, ocrPages, epubChapters, textBytes;
  int get units => ocrPages + epubChapters;
}

/// Disposable, opt-in content observations in a separate local database.
/// Captures only bytes the reader already requested. It has no source opener,
/// OCR service, credentials, sync payload or library mutation capability.
class ContentSearchStore extends ChangeNotifier {
  ContentSearchStore(
    this.database, {
    this.ownsDatabase = false,
    this.maximumUnits = 2000,
    this.maximumTextBytes = 8 * 1024 * 1024,
    bool useTrigram = true,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    if (maximumUnits < 1 || maximumTextBytes < 1) {
      throw ArgumentError('Content search limits must be positive');
    }
    final version = database
        .select('PRAGMA user_version')
        .single['user_version'];
    if (version != 0 && version != 1 && version != 2) {
      throw const FormatException('Unsupported content search cache version');
    }
    database.execute('PRAGMA auto_vacuum=INCREMENTAL');
    database.execute('''CREATE TABLE IF NOT EXISTS content_search_settings (
      id INTEGER PRIMARY KEY CHECK(id=1),
      enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
      fts_dirty INTEGER NOT NULL DEFAULT 1 CHECK(fts_dirty IN (0,1))
    )''');
    database.execute(
      'INSERT OR IGNORE INTO content_search_settings(id,enabled) VALUES(1,0)',
    );
    database.execute('''CREATE TABLE IF NOT EXISTS content_search_units (
      id INTEGER PRIMARY KEY,
      identity TEXT NOT NULL UNIQUE,
      document_id TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      kind TEXT NOT NULL CHECK(kind IN ('ocr','epub')),
      unit_key TEXT NOT NULL,
      page_id TEXT,
      page_index INTEGER NOT NULL CHECK(page_index>=0),
      content_digest TEXT NOT NULL,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      search_text TEXT NOT NULL,
      extractor INTEGER NOT NULL DEFAULT 2,
      fragments_json TEXT NOT NULL,
      text_bytes INTEGER NOT NULL CHECK(text_bytes>=0),
      updated_at TEXT NOT NULL,
      UNIQUE(document_id,fingerprint,kind,unit_key)
    )''');
    database.execute('''CREATE INDEX IF NOT EXISTS content_search_recent
      ON content_search_units(updated_at,id)''');
    database.execute('''CREATE INDEX IF NOT EXISTS content_search_document
      ON content_search_units(document_id,fingerprint)''');
    if (version == 1) {
      // Keep old snippets available offline. Markup isn't cached, so refresh
      // the ruby-free text next time the reader supplies the original bytes.
      _transaction(() {
        database.execute(
          'ALTER TABLE content_search_units ADD COLUMN extractor INTEGER NOT NULL DEFAULT 1',
        );
        var changed = false;
        // v1 already compacted whitespace and lowercased this column.
        for (final row in database.select(
          'SELECT id,search_text FROM content_search_units',
        )) {
          final previous = row['search_text'] as String;
          final key = japaneseSearchKey(previous);
          if (key == previous) continue;
          changed = true;
          database.execute(
            'UPDATE content_search_units SET search_text=? WHERE id=?',
            [key, row['id']],
          );
        }
        if (changed) _markFtsDirty();
        database.execute('PRAGMA user_version=2');
      });
    }
    if (useTrigram) {
      try {
        database.execute(
          '''CREATE VIRTUAL TABLE IF NOT EXISTS content_search_fts
          USING fts5(body,tokenize='trigram')''',
        );
        // CREATE IF NOT EXISTS can succeed for a table whose tokenizer is no
        // longer available. MATCH, rather than a plain table read, verifies it.
        database.select(
          'SELECT rowid FROM content_search_fts WHERE content_search_fts MATCH ? LIMIT 1',
          ['"content search compatibility probe"'],
        );
        _trigram = true;
        final dirty =
            database
                .select(
                  'SELECT fts_dirty FROM content_search_settings WHERE id=1',
                )
                .single['fts_dirty'] ==
            1;
        if (dirty) {
          _transaction(() {
            database.execute('DELETE FROM content_search_fts');
            database.execute('''INSERT INTO content_search_fts(rowid,body)
              SELECT id,search_text FROM content_search_units''');
            database.execute(
              'UPDATE content_search_settings SET fts_dirty=0 WHERE id=1',
            );
          });
        }
      } on SqliteException catch (error) {
        final message = error.message.toLowerCase();
        if (!message.contains('no such module') &&
            !message.contains('no such tokenizer') &&
            !message.contains('error in tokenizer constructor')) {
          rethrow;
        }
        // Old system SQLite still supports bounded literal searches. No native
        // extension is loaded and a missing tokenizer cannot prevent startup.
        _trigram = false;
      }
    }
    if (version == 0) database.execute('PRAGMA user_version=2');
    _enabled =
        database
            .select('SELECT enabled FROM content_search_settings WHERE id=1')
            .single['enabled'] ==
        1;
    _trim();
  }

  static ContentSearchStore open(String path) {
    File(path).parent.createSync(recursive: true);
    final database = sqlite3.open(path);
    try {
      return ContentSearchStore(database, ownsDatabase: true);
    } catch (_) {
      database.dispose();
      rethrow;
    }
  }

  static const maximumMarkupBytes = 512 * 1024;
  static const maximumUnitCharacters = 128 * 1024;
  static const maximumOcrBlocks = 256;
  final Database database;
  final bool ownsDatabase;
  final int maximumUnits, maximumTextBytes;
  final DateTime Function() _now;
  bool _enabled = false, _trigram = false, _disposed = false;
  int _generation = 0;
  final _pending = Queue<_EpubCapture>();
  _EpubCapture? _activeCapture;
  bool _extracting = false;
  String? _lastIssue;

  bool get enabled => _enabled;
  bool get usesTrigram => _trigram;
  String? get lastIssue => _lastIssue;

  void setEnabled(bool enabled) {
    if (_disposed || _enabled == enabled) return;
    database.execute(
      'UPDATE content_search_settings SET enabled=? WHERE id=1',
      [enabled ? 1 : 0],
    );
    _enabled = enabled;
    _invalidatePending();
    notifyListeners();
  }

  /// At most one extraction and two queued bounded chapters. Parsing runs off
  /// the UI isolate, and disabling/clearing cannot be undone by a late result.
  Future<bool> captureEpub({
    required String documentId,
    required String fingerprint,
    required int spineIndex,
    required String href,
    required String title,
    required Uint8List bytes,
  }) {
    if (_disposed || !_enabled) return Future.value(false);
    _identity(documentId, fingerprint, spineIndex, href);
    final identity = _key(
      documentId,
      fingerprint,
      ContentSearchKind.epub,
      href,
    );
    if (bytes.length > maximumMarkupBytes) {
      forget(identity);
      _issue(tr('部分章节超过 512 KiB，尚未收录；不会截断章节或继续读取其他章节。'));
      return Future.value(false);
    }
    final digest = sha256.convert(bytes).toString();
    final existing = _unit(identity);
    if (existing != null &&
        existing['extractor'] == 2 &&
        existing['content_digest'] == digest) {
      database.execute(
        'UPDATE content_search_units SET updated_at=? WHERE identity=?',
        [_now().toUtc().toIso8601String(), identity],
      );
      return Future.value(true);
    }
    for (final request in [
      if (_activeCapture case final active? when !active.cancelled) active,
      ..._pending,
    ]) {
      if (request.generation == _generation &&
          request.identity == identity &&
          request.digest == digest) {
        return request.result.future;
      }
    }
    _cancelCapture(identity);
    if (existing != null) forget(identity);
    if (_pending.length >= 2) {
      _issue(tr('部分章节暂未收录；可在稍后重新打开该章。'));
      return Future.value(false);
    }
    final request = _EpubCapture(
      identity: identity,
      documentId: documentId,
      fingerprint: fingerprint,
      spineIndex: spineIndex,
      href: href,
      title: title,
      bytes: Uint8List.fromList(bytes),
      digest: digest,
      generation: _generation,
    );
    _pending.add(request);
    unawaited(_extract());
    return request.result.future;
  }

  Future<void> _extract() async {
    if (_extracting) return;
    _extracting = true;
    try {
      while (_pending.isNotEmpty && !_disposed) {
        final next = _pending.removeFirst();
        _activeCapture = next;
        try {
          final body = await compute(extractEpubSearchText, next.bytes);
          if (_disposed ||
              !_enabled ||
              next.cancelled ||
              next.generation != _generation) {
            next.result.complete(false);
            continue;
          }
          next.result.complete(
            _save(
              documentId: next.documentId,
              fingerprint: next.fingerprint,
              kind: ContentSearchKind.epub,
              unitKey: next.href,
              pageIndex: next.spineIndex,
              digest: next.digest,
              title: next.title,
              body: body,
            ),
          );
        } catch (_) {
          if (!_disposed) _issue(tr('部分正文暂未收录；原书和阅读记录不受影响。'));
          next.result.complete(false);
        } finally {
          _activeCapture = null;
        }
      }
    } finally {
      _extracting = false;
    }
  }

  /// OCR is already explicit in the reader. Merge non-overlapping recognized
  /// regions on this exact page; a new page digest replaces the old observation.
  bool captureOcr({
    required String documentId,
    required String fingerprint,
    required String pageId,
    required int pageIndex,
    required String pageDigest,
    required NormalizedRect selection,
    required List<TranslationBlock> blocks,
  }) {
    if (_disposed || !_enabled) return false;
    _identity(documentId, fingerprint, pageIndex, pageId);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(pageDigest) ||
        blocks.length > maximumOcrBlocks) {
      throw ArgumentError('Invalid indexed OCR page');
    }
    final previous = _unit(
      _key(documentId, fingerprint, ContentSearchKind.ocr, pageId),
    );
    final merged = <String, TranslationBlock>{};
    if (previous != null && previous['content_digest'] == pageDigest) {
      for (final raw
          in jsonDecode(previous['fragments_json'] as String) as List) {
        final block = TranslationBlock.fromJson(
          Map<String, Object?>.from(raw as Map),
        );
        if (!_overlap(block.region, selection)) merged[block.id] = block;
      }
    }
    for (final block in blocks) {
      merged[block.id] = block;
    }
    if (merged.length > maximumOcrBlocks) {
      _issue(tr('本页识别区域超过索引上限，部分内容尚未收录。'));
      return false;
    }
    final ordered = merged.values.toList()
      ..sort((a, b) {
        final row = a.region.top.compareTo(b.region.top);
        return row == 0 ? b.region.right.compareTo(a.region.right) : row;
      });
    return _save(
      documentId: documentId,
      fingerprint: fingerprint,
      kind: ContentSearchKind.ocr,
      unitKey: pageId,
      pageId: pageId,
      pageIndex: pageIndex,
      digest: pageDigest,
      title: '', // Generated in the active language when results are read.
      body: ordered.map((block) => block.text).join('\n'),
      fragments: jsonEncode(ordered.map((block) => block.toJson()).toList()),
    );
  }

  bool _save({
    required String documentId,
    required String fingerprint,
    required ContentSearchKind kind,
    required String unitKey,
    required int pageIndex,
    required String digest,
    required String title,
    required String body,
    String? pageId,
    String fragments = '[]',
  }) {
    final text = body.trim();
    final bytes = utf8.encode(text).length;
    final identity = _key(documentId, fingerprint, kind, unitKey);
    if (text.length > maximumUnitCharacters || bytes > maximumTextBytes) {
      forget(identity);
      _issue(tr('部分正文超过单次收录上限，未收录；原书不受影响。'));
      return false;
    }
    _transaction(() {
      // Reopening the original identity under a new version must not retain a
      // searchable row from the old version, including an empty new page.
      for (final row in database.select(
        'SELECT id FROM content_search_units WHERE document_id=? AND fingerprint<>?',
        [documentId, fingerprint],
      )) {
        _delete(row['id'] as int);
      }
      final previous = _unit(identity);
      if (previous != null) _delete(previous['id'] as int);
      if (text.isNotEmpty) {
        final normalized = _normalize(text);
        database.execute(
          '''INSERT INTO content_search_units
          (identity,document_id,fingerprint,kind,unit_key,page_id,page_index,
           content_digest,title,body,search_text,fragments_json,text_bytes,updated_at,extractor)
          VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,2)''',
          [
            identity,
            documentId,
            fingerprint,
            kind.name,
            unitKey,
            pageId,
            pageIndex,
            digest,
            title.length > 1000 ? title.substring(0, 1000) : title,
            text,
            normalized,
            fragments,
            bytes,
            _now().toUtc().toIso8601String(),
          ],
        );
        if (_trigram) {
          database.execute(
            'INSERT INTO content_search_fts(rowid,body) VALUES(?,?)',
            [database.lastInsertRowId, normalized],
          );
        } else {
          _markFtsDirty();
        }
      }
      _trim();
    });
    _lastIssue = null;
    notifyListeners();
    return true;
  }

  /// Filters against the caller's current complete library snapshot. Neither
  /// aliases nor matching titles can make an old version searchable.
  ContentSearchResults search(
    String query, {
    required Map<String, String> validDocuments,
    int limit = 30,
    int offset = 0,
  }) {
    if (query.length > 1000 || limit < 1 || limit > 100 || offset < 0) {
      throw ArgumentError('Invalid content search bounds');
    }
    final normalized = _normalize(query);
    if (normalized.isEmpty || validDocuments.isEmpty || _disposed) {
      return const ContentSearchResults(0, []);
    }
    final indexed = _trigram && normalized.runes.length >= 3;
    const order = 'updated_at DESC,document_id,page_index,id';
    return _transaction(() {
      // The store bounds its own index. Filter each candidate against the
      // caller's map once, independent of the number of unindexed documents.
      final candidates = database.select(
        '''SELECT u.id,u.document_id,u.fingerprint
        FROM content_search_units u
        ${indexed ? 'JOIN content_search_fts ON content_search_fts.rowid=u.id' : ''}
        WHERE ${indexed ? 'content_search_fts MATCH ? AND ' : ''}
        instr(u.search_text,?)>0
        ORDER BY $order''',
        [if (indexed) '"${normalized.replaceAll('"', '""')}"', normalized],
      );
      var total = 0;
      final page = <int>[];
      for (final row in candidates) {
        if (validDocuments[row['document_id']] != row['fingerprint']) {
          continue;
        }
        if (total >= offset && page.length < limit) {
          page.add(row['id'] as int);
        }
        total++;
      }
      if (page.isEmpty) return ContentSearchResults(total, const []);
      // Keep both statements in the same read snapshot. Only the selected
      // rows need original body text to construct snippets.
      final rows = database.select(
        '''SELECT identity,document_id,fingerprint,kind,page_id,page_index,
          unit_key,content_digest,title,body,instr(search_text,?) AS hit_offset
          FROM content_search_units
        WHERE id IN (${List.filled(page.length, '?').join(',')})
        ORDER BY $order''',
        [normalized, ...page],
      );
      return ContentSearchResults(total, [
        for (final row in rows)
          ContentSearchHit(
            id: row['identity'] as String,
            documentId: row['document_id'] as String,
            fingerprint: row['fingerprint'] as String,
            kind: ContentSearchKind.values.byName(row['kind'] as String),
            pageId: row['page_id'] as String?,
            pageIndex: row['page_index'] as int,
            unitKey: row['unit_key'] as String,
            contentDigest: row['content_digest'] as String,
            title: row['title'] as String,
            snippet: _snippet(
              row['body'] as String,
              (row['hit_offset'] as int) - 1,
            ),
          ),
      ]);
    }, name: 'content_search_read');
  }

  ContentSearchCoverage coverage(Map<String, String> validDocuments) {
    if (_disposed || validDocuments.isEmpty) {
      return const ContentSearchCoverage();
    }
    final documents = <String>{};
    var pages = 0, chapters = 0, bytes = 0;
    for (final row in database.select(
      'SELECT document_id,fingerprint,kind,text_bytes FROM content_search_units',
    )) {
      final document = row['document_id'] as String;
      if (validDocuments[document] != row['fingerprint']) continue;
      documents.add(document);
      if (row['kind'] == ContentSearchKind.ocr.name) {
        pages++;
      } else {
        chapters++;
      }
      bytes += row['text_bytes'] as int;
    }
    return ContentSearchCoverage(
      documents: documents.length,
      ocrPages: pages,
      epubChapters: chapters,
      textBytes: bytes,
    );
  }

  void forget(String identity) {
    if (_disposed) return;
    _cancelCapture(identity);
    final row = _unit(identity);
    if (row == null) return;
    _transaction(() => _delete(row['id'] as int));
    notifyListeners();
  }

  void _cancelCapture(String identity) {
    final active = _activeCapture;
    if (active?.identity == identity) active!.cancelled = true;
    final cancelled = _pending
        .where((request) => request.identity == identity)
        .toList();
    for (final request in cancelled) {
      _pending.remove(request);
      request.result.complete(false);
    }
  }

  void clear() {
    if (_disposed) return;
    _invalidatePending();
    _transaction(() {
      if (_trigram) database.execute('DELETE FROM content_search_fts');
      if (!_trigram) _markFtsDirty();
      database.execute('DELETE FROM content_search_units');
    });
    database.execute('PRAGMA incremental_vacuum');
    _lastIssue = null;
    notifyListeners();
  }

  void _trim() {
    final rows = database.select(
      '''SELECT id,text_bytes FROM content_search_units
      ORDER BY updated_at DESC,id DESC''',
    );
    var count = 0, bytes = 0;
    for (final row in rows) {
      count++;
      bytes += row['text_bytes'] as int;
      if (count > maximumUnits || bytes > maximumTextBytes) {
        _delete(row['id'] as int);
      }
    }
  }

  void _delete(int id) {
    if (_trigram) {
      database.execute('DELETE FROM content_search_fts WHERE rowid=?', [id]);
    } else {
      _markFtsDirty();
    }
    database.execute('DELETE FROM content_search_units WHERE id=?', [id]);
  }

  void _markFtsDirty() => database.execute(
    'UPDATE content_search_settings SET fts_dirty=1 WHERE id=1',
  );

  Row? _unit(String identity) => database.select(
    'SELECT * FROM content_search_units WHERE identity=?',
    [identity],
  ).firstOrNull;

  T _transaction<T>(
    T Function() action, {
    String name = 'content_search_write',
  }) {
    database.execute('SAVEPOINT $name');
    try {
      final result = action();
      database.execute('RELEASE $name');
      return result;
    } catch (_) {
      database.execute('ROLLBACK TO $name');
      database.execute('RELEASE $name');
      rethrow;
    }
  }

  void _issue(String message) {
    if (_disposed || message == _lastIssue) return;
    _lastIssue = message;
    notifyListeners();
  }

  void _invalidatePending() {
    _generation++;
    while (_pending.isNotEmpty) {
      _pending.removeFirst().result.complete(false);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _invalidatePending();
    if (ownsDatabase) database.dispose();
    super.dispose();
  }

  static void _identity(
    String document,
    String fingerprint,
    int index,
    String unit,
  ) {
    if (index < 0 ||
        [document, fingerprint, unit].any(
          (value) =>
              value.isEmpty || value.length > 4096 || value.contains('\u0000'),
        )) {
      throw ArgumentError('Invalid content search identity');
    }
  }

  static String _key(
    String document,
    String fingerprint,
    ContentSearchKind kind,
    String unit,
  ) => sha256
      .convert(
        utf8.encode(jsonEncode([document, fingerprint, kind.name, unit])),
      )
      .toString();
  static String _normalize(String text) =>
      japaneseSearchKey(text.replaceAll(RegExp(r'\s+'), ' ').trim());
  static bool _overlap(NormalizedRect a, NormalizedRect b) =>
      a.left < b.right &&
      a.right > b.left &&
      a.top < b.bottom &&
      a.bottom > b.top;
  static bool _lowSurrogate(int unit) => unit >= 0xdc00 && unit <= 0xdfff;

  static String _snippet(String text, int offset) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final match = japaneseSearchOffset(compact, offset);
    var start = match < 40 ? 0 : match - 40;
    if (start > 0 && _lowSurrogate(compact.codeUnitAt(start))) start--;
    var end = (start + 180).clamp(0, compact.length);
    if (end < compact.length && _lowSurrogate(compact.codeUnitAt(end))) end--;
    return '${start == 0 ? '' : '…'}${compact.substring(start, end)}${end == compact.length ? '' : '…'}';
  }
}

/// Parses only a received bounded chapter. Hidden/script/style content does
/// not become a search result; no resource URL is followed by this parser.
String extractEpubSearchText(Uint8List bytes) {
  if (bytes.length > ContentSearchStore.maximumMarkupBytes) {
    throw const FormatException('Content search chapter is too large');
  }
  final document = parse(utf8.decode(bytes));
  final buffer = StringBuffer();
  final pending = <(html.Node, bool)>[
    if (document.body case final body?) (body, false),
  ];
  while (pending.isNotEmpty) {
    final (node, closing) = pending.removeLast();
    if (closing) {
      buffer.write('\n');
      continue;
    }
    if (node is html.Text) {
      buffer.write(node.text);
      continue;
    }
    if (node is html.Element) {
      if (const {
            'script',
            'style',
            'template',
            'noscript',
            'rt',
            'rp',
            'rtc',
            'head',
          }.contains(node.localName) ||
          node.attributes.containsKey('hidden') ||
          node.attributes['aria-hidden']?.toLowerCase() == 'true') {
        continue;
      }
      final block = const {
        'p',
        'div',
        'section',
        'article',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'li',
        'br',
        'tr',
      }.contains(node.localName);
      if (block) {
        buffer.write('\n');
        pending.add((node, true));
      }
      for (final child in node.nodes.reversed) {
        pending.add((child, false));
      }
    }
  }

  return buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n')
      .trim();
}

final class _EpubCapture {
  _EpubCapture({
    required this.identity,
    required this.documentId,
    required this.fingerprint,
    required this.spineIndex,
    required this.href,
    required this.title,
    required this.bytes,
    required this.digest,
    required this.generation,
  });
  final String identity, documentId, fingerprint, href, title, digest;
  final int spineIndex, generation;
  final Uint8List bytes;
  final result = Completer<bool>();
  bool cancelled = false;
}
