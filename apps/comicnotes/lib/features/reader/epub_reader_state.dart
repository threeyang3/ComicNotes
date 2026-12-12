import 'dart:collection';
import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

import '../sync/reading_data_versions.dart';

part 'epub_reader_persistence.dart';

/// System-font preferences passed directly to the on-demand EPUB renderer.
class EpubReaderSettings {
  const EpubReaderSettings({
    this.fontSize = 20,
    this.fontFamily = 'system',
    this.lineHeight = 1.6,
    this.margin = 24,
    this.theme = 'paper',
    this.flow = 'paginated',
  });

  final double fontSize, lineHeight, margin;
  final String fontFamily, theme, flow;

  factory EpubReaderSettings.fromJson(Object? value) {
    final json = value is Map ? value : const <Object?, Object?>{};
    return EpubReaderSettings(
      fontSize: _boundedNumber(json['fontSize'], 20, 12, 40),
      fontFamily: _choice(json['fontFamily'], const {
        'publisher',
        'system',
        'serif',
        'sans',
      }, 'system'),
      lineHeight: _boundedNumber(json['lineHeight'], 1.6, 1.2, 2.4),
      margin: _boundedNumber(json['margin'], 24, 8, 64),
      theme: _choice(json['theme'], const {'paper', 'light', 'dark'}, 'paper'),
      flow: _choice(json['flow'], const {'paginated', 'scrolled'}, 'paginated'),
    );
  }

  EpubReaderSettings copyWith({
    double? fontSize,
    String? fontFamily,
    double? lineHeight,
    double? margin,
    String? theme,
    String? flow,
  }) => EpubReaderSettings.fromJson({
    'fontSize': fontSize ?? this.fontSize,
    'fontFamily': fontFamily ?? this.fontFamily,
    'lineHeight': lineHeight ?? this.lineHeight,
    'margin': margin ?? this.margin,
    'theme': theme ?? this.theme,
    'flow': flow ?? this.flow,
  });

  Map<String, Object?> toJson() => {
    'fontSize': fontSize,
    'fontFamily': fontFamily,
    'lineHeight': lineHeight,
    'margin': margin,
    'theme': theme,
    'flow': flow,
  };

  @override
  bool operator ==(Object other) =>
      other is EpubReaderSettings &&
      other.fontSize == fontSize &&
      other.fontFamily == fontFamily &&
      other.lineHeight == lineHeight &&
      other.margin == margin &&
      other.theme == theme &&
      other.flow == flow;

  @override
  int get hashCode =>
      Object.hash(fontSize, fontFamily, lineHeight, margin, theme, flow);
}

/// A semantic position in one immutable EPUB, independent of rendered pages.
///
/// [page] and [pageCount] describe the last viewport only. Restoration uses
/// [cfi] and then the archive-relative URI-encoded [href], never the old page.
class EpubReaderLocation {
  const EpubReaderLocation({
    this.cfi,
    required this.href,
    required this.spineIndex,
    this.page = 1,
    this.pageCount = 1,
    this.atStart = false,
    this.atEnd = false,
  });

  final String? cfi;
  final String href;
  final int spineIndex, page, pageCount;
  final bool atStart, atEnd;

  String get displayTarget => cfi ?? href;

  static EpubReaderLocation? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final href = value['href'];
    final spine = _integralNumber(value['spineIndex']);
    if (href is! String ||
        !_validHref(href) ||
        spine == null ||
        spine < 0 ||
        spine >= 100000) {
      return null;
    }
    final rawCfi = value['cfi'];
    final cfi = rawCfi is String && _validCfi(rawCfi) ? rawCfi : null;
    final total = _boundedInteger(value['pageCount'], 1, 1, 1000000);
    return EpubReaderLocation(
      cfi: cfi,
      href: href,
      spineIndex: spine,
      page: _boundedInteger(value['page'], 1, 1, total),
      pageCount: total,
      atStart: value['atStart'] == true,
      atEnd: value['atEnd'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    if (cfi != null) 'cfi': cfi,
    'href': href,
    'spineIndex': spineIndex,
    'page': page,
    'pageCount': pageCount,
    'atStart': atStart,
    'atEnd': atEnd,
  };

  @override
  bool operator ==(Object other) =>
      other is EpubReaderLocation &&
      other.cfi == cfi &&
      other.href == href &&
      other.spineIndex == spineIndex &&
      other.page == page &&
      other.pageCount == pageCount &&
      other.atStart == atStart &&
      other.atEnd == atEnd;

  @override
  int get hashCode =>
      Object.hash(cfi, href, spineIndex, page, pageCount, atStart, atEnd);
}

class EpubReaderBookmark {
  const EpubReaderBookmark({
    required this.id,
    required this.title,
    required this.location,
    required this.createdAt,
  });

  final String id, title;
  final EpubReaderLocation location;
  final DateTime createdAt;

  static EpubReaderBookmark? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final location = EpubReaderLocation.tryFromJson(value['location']);
    final createdAt = value['createdAt'] is String
        ? DateTime.tryParse(value['createdAt'] as String)
        : null;
    if (!_validIdentifier(id, maximum: 128) ||
        location == null ||
        createdAt == null) {
      return null;
    }
    return EpubReaderBookmark(
      id: id as String,
      title: _bookmarkTitle(value['title'], location),
      location: location,
      createdAt: createdAt.toUtc(),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'location': location.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
  };
}

/// Bounded EPUB state embedded in the existing reader-preferences.json backup.
///
/// Production SQLite commits edits independently of other preferences. A
/// file-backed owner can queue the snapshot for a later atomic write.
class EpubReaderStateStore {
  EpubReaderStateStore({
    Object? json,
    void Function(Map<String, Object?> snapshot)? onPersist,
    Database? database,
    DateTime Function()? clock,
  }) : _onPersist = onPersist,
       _persistence = database == null
           ? null
           : _EpubReaderPersistence(database),
       _clock = clock ?? DateTime.now {
    restore(json);
    try {
      _persistence?.restore(this);
      _hasDatabaseSnapshot = _persistence != null;
    } on FormatException {
      _storageError = tr('EPUB 阅读资料无法读取，已保留原资料。');
    } on SqliteException {
      _storageError = tr('EPUB 阅读资料无法读取，请检查本机存储。');
    }
  }

  static const maximumDocuments = 512;
  static const maximumBookmarksPerDocument = 256;
  static const maximumBookmarks = 2048;

  final void Function(Map<String, Object?> snapshot)? _onPersist;
  final _EpubReaderPersistence? _persistence;
  bool _hasDatabaseSnapshot = false;
  bool get hasDatabaseSnapshot => _hasDatabaseSnapshot;
  String? _storageError;
  final DateTime Function() _clock;
  final _listeners = <void Function()>{};
  ReadingDataVersions _sync = ReadingDataVersions.bootstrap(const []);
  String? _syncError;
  Object? _unreadSync;

  /// A presentation bridge supplied by the owning catalog. It may return a
  /// different ID only for an existing verified alias with the same fingerprint.
  /// Stored/synced identities remain untouched.
  String Function(String documentId, String fingerprint)? resolveLocalDocument;

  String? get syncError => _storageError ?? _syncError;
  Object get syncVersionToken => _sync;
  Iterable<ReadingDataVersion> get syncVersions => _sync.versions;
  List<List<ReadingDataVersion>> get syncConflicts => _sync.conflicts;
  void addListener(void Function() listener) => _listeners.add(listener);
  void removeListener(void Function() listener) => _listeners.remove(listener);
  EpubReaderSettings _settings = const EpubReaderSettings();
  LinkedHashMap<String, _EpubDocumentState> _documents = LinkedHashMap();

  EpubReaderSettings get settings => _settings;

  /// Reads an optional embedded snapshot without writing or notifying the owner.
  /// Malformed records are ignored independently of other books and settings.
  void restore(Object? value) {
    if (_hasDatabaseSnapshot) {
      throw StateError('SQLite EPUB state is restored with its library.');
    }
    _settings = const EpubReaderSettings();
    _documents = LinkedHashMap();
    _sync = ReadingDataVersions.bootstrap(const []);
    _syncError = null;
    _unreadSync = null;
    if (value is! Map || value['version'] != 1) return;
    _settings = EpubReaderSettings.fromJson(value['settings']);
    final rows = value['documents'];
    if (rows is! List) return;
    var bookmarkCount = 0;
    for (final row in rows.take(maximumDocuments)) {
      if (row is! Map ||
          !_validIdentifier(row['documentId']) ||
          !_validIdentifier(row['fingerprint'])) {
        continue;
      }
      final id = row['documentId'] as String;
      final fingerprint = row['fingerprint'] as String;
      final key = _key(id, fingerprint);
      if (_documents.containsKey(key)) continue;
      final bookmarks = <EpubReaderBookmark>[];
      final bookmarkIds = <String>{};
      if (row['bookmarks'] case final List entries) {
        for (final entry in entries.take(maximumBookmarksPerDocument)) {
          if (bookmarkCount >= maximumBookmarks) break;
          final bookmark = EpubReaderBookmark.tryFromJson(entry);
          if (bookmark != null && bookmarkIds.add(bookmark.id)) {
            bookmarks.add(bookmark);
            bookmarkCount++;
          }
        }
      }
      _documents[key] = _EpubDocumentState(
        documentId: id,
        fingerprint: fingerprint,
        location: EpubReaderLocation.tryFromJson(row['location']),
        bookmarks: bookmarks,
      );
    }
    _sync = ReadingDataVersions.bootstrap(_syncValues(_documents));
    if (value['readingSync'] case final Object raw) {
      try {
        final restored = ReadingDataVersions.fromLocalJson(
          raw,
          _syncValues(_documents),
        );
        for (final row in restored.versions) {
          validateSyncVersion(row);
        }
        _sync = restored;
      } on FormatException {
        _syncError = tr('EPUB 同步修订无法读取，已保留原资料，请先恢复有效备份。');
        _unreadSync = raw;
      }
    }
  }

  /// Catalog sync can move to a different chapter without transferring a CFI.
  /// Keep same-chapter detail and never seed a later save with a stale chapter.
  EpubReaderLocation? locationFor(
    String documentId,
    String fingerprint, {
    ({int spineIndex, DateTime updatedAt})? catalogPosition,
  }) {
    final record = _readingRecord(documentId, fingerprint);
    if (record == null) return null;
    if (catalogPosition != null &&
        catalogPosition.spineIndex != record.location?.spineIndex &&
        catalogPosition.updatedAt.isAfter(_locationUpdatedAt(record))) {
      return null;
    }
    return record.location;
  }

  List<EpubReaderBookmark> bookmarksFor(
    String documentId,
    String fingerprint,
  ) => List.unmodifiable([
    for (final row in _readingDocuments(documentId, fingerprint))
      ...row.bookmarks,
  ]);

  Iterable<_EpubDocumentState> _readingDocuments(
    String id,
    String fingerprint,
  ) sync* {
    for (final row in _documents.values) {
      if (row.fingerprint == fingerprint &&
          (row.documentId == id ||
              resolveLocalDocument?.call(row.documentId, fingerprint) == id)) {
        yield row;
      }
    }
  }

  DateTime _locationUpdatedAt(_EpubDocumentState row) =>
      _sync.selectedFor(row.locationIdentity.key)?.updatedAt ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  _EpubDocumentState? _readingRecord(String id, String fingerprint) {
    final matches = _readingDocuments(
      id,
      fingerprint,
    ).where((row) => row.location != null).toList();
    matches.sort((a, b) {
      final comparison = _locationUpdatedAt(b).compareTo(_locationUpdatedAt(a));
      return comparison == 0
          ? a.documentId.compareTo(b.documentId)
          : comparison;
    });
    return matches.firstOrNull;
  }

  _EpubDocumentState? _bookmarkRecord(
    String id,
    String fingerprint,
    String bookmarkId,
  ) => _readingDocuments(id, fingerprint)
      .where(
        (row) => row.bookmarks.any((bookmark) => bookmark.id == bookmarkId),
      )
      .firstOrNull;

  void saveSettings(EpubReaderSettings value) {
    final sanitized = EpubReaderSettings.fromJson(value.toJson());
    if (sanitized == _settings) return;
    _commit(sanitized, _documents);
  }

  void saveLocation(
    String documentId,
    String fingerprint,
    EpubReaderLocation location,
  ) {
    final safe = _requireLocation(location);
    final current =
        _readingRecord(documentId, fingerprint) ??
        _record(documentId, fingerprint);
    if (current.location == safe) return;
    final record = current.copyWith(location: safe);
    final persistence = _persistence;
    if (persistence == null) {
      _saveRecord(record);
      return;
    }
    _requireWritable();
    final (documents, evicted) = _withRecord(record);
    final identity = record.locationIdentity;
    final versions = _sync.recordLocation(
      identity,
      safe.toJson(),
      _clock(),
      evicted: evicted?.location == null ? null : evicted!.locationIdentity,
    );
    persistence.saveLocation(versions.selectedFor(identity.key)!, evicted);
    _install(_settings, documents, versions);
  }

  EpubReaderBookmark addBookmark(
    String documentId,
    String fingerprint, {
    required EpubReaderLocation location,
    String? title,
  }) {
    final safe = _requireLocation(location);
    final current = _record(documentId, fingerprint);
    // Repeated taps at one semantic location do not create duplicate bookmarks.
    for (final bookmark in bookmarksFor(documentId, fingerprint)) {
      if (bookmark.location.displayTarget == safe.displayTarget) {
        return bookmark;
      }
    }
    final total = _documents.values.fold<int>(
      0,
      (sum, record) => sum + record.bookmarks.length,
    );
    if (current.bookmarks.length >= maximumBookmarksPerDocument ||
        total >= maximumBookmarks) {
      throw StateError(tr('书签数量已达到上限，请先删除不再需要的书签。'));
    }
    final bookmark = EpubReaderBookmark(
      id: generateUuidV4(),
      title: _bookmarkTitle(title, safe),
      location: safe,
      createdAt: _clock().toUtc(),
    );
    _saveRecord(current.copyWith(bookmarks: [...current.bookmarks, bookmark]));
    return bookmark;
  }

  void removeBookmark(
    String documentId,
    String fingerprint,
    String bookmarkId,
  ) {
    final current = _bookmarkRecord(documentId, fingerprint, bookmarkId);
    if (current == null) return;
    final next = current.bookmarks.where((b) => b.id != bookmarkId).toList();
    if (next.length == current.bookmarks.length) return;
    _saveRecord(current.copyWith(bookmarks: next));
  }

  void renameBookmark(
    String documentId,
    String fingerprint,
    String bookmarkId,
    String title,
  ) {
    final current = _bookmarkRecord(documentId, fingerprint, bookmarkId);
    if (current == null) return;
    var changed = false;
    final bookmarks = current.bookmarks.map((bookmark) {
      final nextTitle = _bookmarkTitle(title, bookmark.location);
      if (bookmark.id != bookmarkId || nextTitle == bookmark.title) {
        return bookmark;
      }
      changed = true;
      return EpubReaderBookmark(
        id: bookmark.id,
        title: nextTitle,
        location: bookmark.location,
        createdAt: bookmark.createdAt,
      );
    }).toList();
    if (changed) _saveRecord(current.copyWith(bookmarks: bookmarks));
  }

  Map<String, Object?> toJson() => _snapshot(_settings, _documents, _sync);

  static void validateSyncVersion(ReadingDataVersion row) {
    final kind = row.identity.kind;
    if (kind != 'epub-location' && kind != 'epub-bookmark') {
      throw const FormatException('Unexpected EPUB sync data');
    }
    if (row.deleted) return;
    if (kind == 'epub-location') {
      final location = EpubReaderLocation.tryFromJson(row.value);
      if (location == null ||
          readingDataCanonical(location.toJson()) != row.contentKey) {
        throw const FormatException('Invalid EPUB sync location');
      }
    } else {
      final bookmark = EpubReaderBookmark.tryFromJson(row.value);
      if (bookmark == null ||
          bookmark.id != row.identity.id ||
          readingDataCanonical(bookmark.toJson()) != row.contentKey) {
        throw const FormatException('Invalid EPUB sync bookmark');
      }
    }
  }

  bool mergeSyncVersions(Iterable<ReadingDataVersion> incoming) =>
      prepareSyncVersions(incoming)();

  bool Function() prepareSyncVersions(Iterable<ReadingDataVersion> incoming) {
    final rows = incoming.toList();
    for (final row in rows) {
      validateSyncVersion(row);
    }
    return _prepareSync(
      _sync.capture(_syncValues(_documents), _clock()).merge(rows),
    );
  }

  void resolveSyncConflict(String identityKey, String selectedKey) =>
      _applySync(_sync.resolve(identityKey, selectedKey, _clock()));

  bool _applySync(ReadingDataVersions merged) => _prepareSync(merged)();

  bool Function() _prepareSync(ReadingDataVersions merged) {
    _requireWritable();
    final previous = _sync;
    if (jsonEncode(merged.toJson()) == jsonEncode(previous.toJson())) {
      return () => false;
    }
    final documents = <String, _EpubDocumentState>{};
    final locations = <ReadingDataVersion>[];
    var totalBookmarks = 0;
    for (final row in merged.selected) {
      if (row.deleted) continue;
      if (row.identity.kind == 'epub-location') {
        locations.add(row);
        continue;
      }
      final identity = row.identity;
      final key = _key(identity.documentId, identity.fingerprint);
      final current =
          documents[key] ??
          _EpubDocumentState(
            documentId: identity.documentId,
            fingerprint: identity.fingerprint,
          );
      final mark = EpubReaderBookmark.tryFromJson(row.value)!;
      if (++totalBookmarks > maximumBookmarks ||
          current.bookmarks.length >= maximumBookmarksPerDocument) {
        throw FormatException(tr('同步书签超过本机上限，未删除已有书签。'));
      }
      documents[key] = current.copyWith(
        bookmarks: [...current.bookmarks, mark],
      );
    }
    if (documents.length > maximumDocuments) {
      throw FormatException(tr('同步书签文档超过本机上限，未删除已有书签。'));
    }
    locations.sort((a, b) {
      final time = b.updatedAt.compareTo(a.updatedAt);
      return time == 0 ? a.identity.key.compareTo(b.identity.key) : time;
    });
    final retained = <String>{};
    for (final row in locations) {
      final identity = row.identity;
      final key = _key(identity.documentId, identity.fingerprint);
      if (!documents.containsKey(key) && documents.length >= maximumDocuments) {
        continue;
      }
      final current =
          documents[key] ??
          _EpubDocumentState(
            documentId: identity.documentId,
            fingerprint: identity.fingerprint,
          );
      documents[key] = current.copyWith(
        location: EpubReaderLocation.tryFromJson(row.value),
      );
      retained.add(identity.key);
    }
    merged = merged.retainLocations(retained);
    return () {
      if (!identical(_sync, previous)) {
        throw StateError(tr('EPUB 阅读资料已更新，请重试同步。'));
      }
      _commit(_settings, LinkedHashMap.of(documents), sync: merged);
      return true;
    };
  }

  static Iterable<ReadingDataValue> _syncValues(
    Map<String, _EpubDocumentState> documents,
  ) sync* {
    for (final row in documents.values) {
      if (row.location case final location?) {
        yield (
          identity: ReadingDataIdentity(
            'epub-location',
            row.documentId,
            row.fingerprint,
            'location',
          ),
          value: location.toJson(),
        );
      }
      for (final bookmark in row.bookmarks) {
        yield (
          identity: ReadingDataIdentity(
            'epub-bookmark',
            row.documentId,
            row.fingerprint,
            bookmark.id,
          ),
          value: bookmark.toJson(),
        );
      }
    }
  }

  _EpubDocumentState _record(String id, String fingerprint) {
    if (!_validIdentifier(id) || !_validIdentifier(fingerprint)) {
      throw ArgumentError(tr('需要有效的 EPUB 文档和版本标识。'));
    }
    return _documents[_key(id, fingerprint)] ??
        _EpubDocumentState(documentId: id, fingerprint: fingerprint);
  }

  void _saveRecord(_EpubDocumentState record) {
    final (documents, _) = _withRecord(record);
    _commit(_settings, documents);
  }

  (LinkedHashMap<String, _EpubDocumentState>, _EpubDocumentState?) _withRecord(
    _EpubDocumentState record,
  ) {
    final key = _key(record.documentId, record.fingerprint);
    final next = LinkedHashMap<String, _EpubDocumentState>.of(_documents)
      ..remove(key);
    _EpubDocumentState? evicted;
    if (next.length >= maximumDocuments) {
      // Only disposable reading positions can be evicted. User bookmarks are
      // never silently removed to make room for another book or file revision.
      final disposable = next.entries
          .where((entry) => entry.value.bookmarks.isEmpty)
          .firstOrNull;
      if (disposable == null) {
        throw StateError(tr('已保存的 EPUB 书签文档过多，请先清理不再需要的书签。'));
      }
      evicted = next.remove(disposable.key);
    }
    next[key] = record;
    return (next, evicted);
  }

  void _commit(
    EpubReaderSettings settings,
    LinkedHashMap<String, _EpubDocumentState> documents, {
    ReadingDataVersions? sync,
  }) {
    _requireWritable();
    final versions = sync ?? _sync.capture(_syncValues(documents), _clock());
    if (_persistence != null || _onPersist != null) {
      final snapshot = _snapshot(settings, documents, versions);
      if (_persistence case final persistence?) {
        persistence.replace(snapshot, documents);
      } else {
        _onPersist?.call(snapshot);
      }
    }
    _install(settings, documents, versions);
  }

  void _requireWritable() {
    if (syncError case final error?) throw StateError(error);
  }

  void _install(
    EpubReaderSettings settings,
    LinkedHashMap<String, _EpubDocumentState> documents,
    ReadingDataVersions versions,
  ) {
    _settings = settings;
    _documents = documents;
    _sync = versions;
    for (final listener in _listeners.toList()) {
      listener();
    }
  }

  Map<String, Object?> _snapshot(
    EpubReaderSettings settings,
    Map<String, _EpubDocumentState> documents,
    ReadingDataVersions sync,
  ) => {
    'version': 1,
    'settings': settings.toJson(),
    'documents': [for (final row in documents.values) row.toJson()],
    'readingSync': _unreadSync ?? sync.toLocalJson(_syncValues(documents)),
  };

  static String _key(String id, String fingerprint) =>
      jsonEncode([id, fingerprint]);

  static EpubReaderLocation _requireLocation(EpubReaderLocation value) {
    final safe = EpubReaderLocation.tryFromJson(value.toJson());
    if (safe == null) throw ArgumentError(tr('EPUB 阅读位置无效。'));
    return safe;
  }
}

class _EpubDocumentState {
  _EpubDocumentState({
    required this.documentId,
    required this.fingerprint,
    this.location,
    List<EpubReaderBookmark> bookmarks = const [],
  }) : bookmarks = List.unmodifiable(bookmarks);

  final String documentId, fingerprint;
  final EpubReaderLocation? location;
  final List<EpubReaderBookmark> bookmarks;
  ReadingDataIdentity get locationIdentity =>
      ReadingDataIdentity('epub-location', documentId, fingerprint, 'location');

  _EpubDocumentState copyWith({
    EpubReaderLocation? location,
    List<EpubReaderBookmark>? bookmarks,
  }) => _EpubDocumentState(
    documentId: documentId,
    fingerprint: fingerprint,
    location: location ?? this.location,
    bookmarks: bookmarks ?? this.bookmarks,
  );

  Map<String, Object?> toJson() => {
    'documentId': documentId,
    'fingerprint': fingerprint,
    if (location != null) 'location': location!.toJson(),
    'bookmarks': [for (final bookmark in bookmarks) bookmark.toJson()],
  };
}

String _bookmarkTitle(Object? value, EpubReaderLocation location) {
  final title = value is String
      ? value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim()
      : '';
  if (title.isEmpty) {
    return trf('阅读位置 {index}', {'index': location.spineIndex + 1});
  }
  return String.fromCharCodes(title.runes.take(160));
}

bool _validIdentifier(Object? value, {int maximum = 512}) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= maximum &&
    !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);

bool _validCfi(String value) =>
    value.length <= 4096 &&
    value.startsWith('epubcfi(') &&
    value.endsWith(')') &&
    value.length > 9 &&
    !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);

bool _validHref(String value) {
  if (value.isEmpty ||
      value.length > 2048 ||
      value.startsWith('/') ||
      value.contains('\\') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.hasScheme || uri.hasAuthority || uri.hasQuery) {
    return false;
  }
  // Preserve the URI-encoded href: the native resource bridge decodes its path
  // exactly once. A literal percent sign may also be a resource filename.
  final segments = value.split('#').first.split('/');
  return segments.isNotEmpty &&
      segments.every((segment) => segment.isNotEmpty && segment != '..');
}

double _boundedNumber(Object? value, double fallback, double min, double max) =>
    value is num && value.isFinite
    ? value.toDouble().clamp(min, max)
    : fallback;

// WKWebView may encode a JavaScript integer as a Dart double.
int? _integralNumber(Object? value) => switch (value) {
  int integer => integer,
  double decimal
      when decimal.isFinite && decimal == decimal.truncateToDouble() =>
    decimal.toInt(),
  _ => null,
};

int _boundedInteger(Object? value, int fallback, int min, int max) =>
    (_integralNumber(value) ?? fallback).clamp(min, max);

String _choice(Object? value, Set<String> allowed, String fallback) =>
    value is String && allowed.contains(value) ? value : fallback;
