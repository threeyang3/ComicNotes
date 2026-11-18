import 'dart:collection';
import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';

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
    final spine = value['spineIndex'];
    if (href is! String ||
        !_validHref(href) ||
        spine is! int ||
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
/// The owner persists each complete preferences snapshot atomically. Mutations
/// here are synchronous: a later ordinary preferences write cannot race a queued
/// EPUB write, and a failed disk write leaves the previous state intact. The
/// reader should debounce location events before calling [saveLocation].
class EpubReaderStateStore {
  EpubReaderStateStore({
    Object? json,
    void Function(Map<String, Object?> snapshot)? onPersist,
  }) : _onPersist = onPersist {
    restore(json);
  }

  static const maximumDocuments = 512;
  static const maximumBookmarksPerDocument = 256;
  static const maximumBookmarks = 2048;

  final void Function(Map<String, Object?> snapshot)? _onPersist;
  EpubReaderSettings _settings = const EpubReaderSettings();
  LinkedHashMap<String, _EpubDocumentState> _documents = LinkedHashMap();

  EpubReaderSettings get settings => _settings;

  /// Reads an optional embedded snapshot without writing or notifying the owner.
  /// Malformed records are ignored independently of other books and settings.
  void restore(Object? value) {
    _settings = const EpubReaderSettings();
    _documents = LinkedHashMap();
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
  }

  EpubReaderLocation? locationFor(String documentId, String fingerprint) =>
      _documents[_key(documentId, fingerprint)]?.location;

  List<EpubReaderBookmark> bookmarksFor(
    String documentId,
    String fingerprint,
  ) => _documents[_key(documentId, fingerprint)]?.bookmarks ?? const [];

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
    final current = _record(documentId, fingerprint);
    if (current.location == safe) return;
    _saveRecord(current.copyWith(location: safe));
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
    for (final bookmark in current.bookmarks) {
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
      throw StateError('书签数量已达到上限，请先删除不再需要的书签。');
    }
    final bookmark = EpubReaderBookmark(
      id: generateUuidV4(),
      title: _bookmarkTitle(title, safe),
      location: safe,
      createdAt: DateTime.now().toUtc(),
    );
    _saveRecord(current.copyWith(bookmarks: [...current.bookmarks, bookmark]));
    return bookmark;
  }

  void removeBookmark(
    String documentId,
    String fingerprint,
    String bookmarkId,
  ) {
    final current = _documents[_key(documentId, fingerprint)];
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
    final current = _documents[_key(documentId, fingerprint)];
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

  Map<String, Object?> toJson() => _snapshot(_settings, _documents);

  _EpubDocumentState _record(String id, String fingerprint) {
    if (!_validIdentifier(id) || !_validIdentifier(fingerprint)) {
      throw ArgumentError('需要有效的 EPUB 文档和版本标识。');
    }
    return _documents[_key(id, fingerprint)] ??
        _EpubDocumentState(documentId: id, fingerprint: fingerprint);
  }

  void _saveRecord(_EpubDocumentState record) {
    final key = _key(record.documentId, record.fingerprint);
    final next = LinkedHashMap<String, _EpubDocumentState>.of(_documents)
      ..remove(key);
    if (next.length >= maximumDocuments) {
      // Only disposable reading positions can be evicted. User bookmarks are
      // never silently removed to make room for another book or file revision.
      final disposable = next.entries
          .where((entry) => entry.value.bookmarks.isEmpty)
          .firstOrNull;
      if (disposable == null) {
        throw StateError('已保存的 EPUB 书签文档过多，请先清理不再需要的书签。');
      }
      next.remove(disposable.key);
    }
    next[key] = record;
    _commit(_settings, next);
  }

  void _commit(
    EpubReaderSettings settings,
    LinkedHashMap<String, _EpubDocumentState> documents,
  ) {
    _onPersist?.call(_snapshot(settings, documents));
    _settings = settings;
    _documents = documents;
  }

  static Map<String, Object?> _snapshot(
    EpubReaderSettings settings,
    Map<String, _EpubDocumentState> documents,
  ) => {
    'version': 1,
    'settings': settings.toJson(),
    'documents': [for (final row in documents.values) row.toJson()],
  };

  static String _key(String id, String fingerprint) =>
      jsonEncode([id, fingerprint]);

  static EpubReaderLocation _requireLocation(EpubReaderLocation value) {
    final safe = EpubReaderLocation.tryFromJson(value.toJson());
    if (safe == null) throw ArgumentError('EPUB 阅读位置无效。');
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
  if (title.isEmpty) return '阅读位置 ${location.spineIndex + 1}';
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

int _boundedInteger(Object? value, int fallback, int min, int max) =>
    value is int ? value.clamp(min, max) : fallback;

String _choice(Object? value, Set<String> allowed, String fallback) =>
    value is String && allowed.contains(value) ? value : fallback;
