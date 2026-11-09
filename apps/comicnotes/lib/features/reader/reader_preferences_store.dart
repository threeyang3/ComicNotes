import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';

/// Small local preference file, separate from library data and credentials.
class ReaderPreferencesStore {
  ReaderPreferencesStore({this.file}) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        final lastRead = json['lastReadDocumentId'];
        if (lastRead is String && lastRead.isNotEmpty) {
          _lastReadDocumentId = lastRead;
        }
        final rotations = json['pageRotations'];
        if (rotations is Map<String, dynamic>) {
          for (final document in rotations.entries) {
            if (document.value is! Map<String, dynamic>) continue;
            final pages = <PageId, ReaderPageRotation>{};
            for (final page
                in (document.value as Map<String, dynamic>).entries) {
              final rotation = ReaderPageRotation.tryFromJson(page.value);
              if (page.key.isNotEmpty &&
                  rotation != null &&
                  rotation.quarterTurns != 0) {
                pages[PageId(page.key)] = rotation;
              }
            }
            if (pages.isNotEmpty) _pageRotations[document.key] = pages;
          }
        }
        final defaults = ReaderPreferences.fromJson(
          json['defaults'] as Map<String, dynamic>,
        );
        final series = json['series'] as Map<String, dynamic>;
        final overrides = <String, ReaderPreferences>{};
        for (final entry in series.entries) {
          overrides[entry.key] = ReaderPreferences.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
        // Older files wrote the stock defaults when saving a series override.
        final hasCustomDefaults =
            json['hasCustomDefaults'] as bool? ??
            !mapEquals(defaults.toJson(), _stockDefaults.toJson());
        if (hasCustomDefaults) _defaults = defaults;
        _series.addAll(overrides);
      } on FormatException {
        /* Invalid preferences do not block reading. */
      } on FileSystemException {
        /* Reading remains available. */
      } on TypeError {
        /* Ignore incompatible preference data. */
      }
    }
  }
  final File? file;
  static const _stockDefaults = ReaderPreferences();
  ReaderPreferences? _defaults;
  final _series = <String, ReaderPreferences>{};
  final _pageRotations = <String, Map<PageId, ReaderPageRotation>>{};
  String? _lastReadDocumentId;

  String? get lastReadDocumentId => _lastReadDocumentId;

  /// Successful presentation is remembered even if this device cannot write
  /// preferences, and must never turn a readable page into an opening failure.
  void rememberLastRead(String id) {
    if (id.isEmpty || id == _lastReadDocumentId) return;
    _lastReadDocumentId = id;
    try {
      _persist(_defaults, _series);
    } on FileSystemException {
      // The current process can still resume this document.
    }
  }

  Map<PageId, ReaderPageRotation> rotationsForDocument(String id) =>
      Map.unmodifiable(_pageRotations[id] ?? const {});

  void savePageRotation(
    String documentId,
    PageId page,
    ReaderPageRotation? rotation,
  ) {
    final pages = Map<PageId, ReaderPageRotation>.of(
      _pageRotations[documentId] ?? const {},
    );
    if (rotation == null || rotation.quarterTurns == 0) {
      pages.remove(page);
    } else {
      pages[page] = rotation;
    }
    final next = {..._pageRotations};
    if (pages.isEmpty) {
      next.remove(documentId);
    } else {
      next[documentId] = pages;
    }
    _persist(_defaults, _series, rotations: next);
    _pageRotations
      ..clear()
      ..addAll(next);
  }

  ReaderPreferences forSeries(String id, {ReaderPreferences? automatic}) =>
      _series[id] ?? _defaults ?? automatic ?? _stockDefaults;
  ReaderPreferences get defaults => _defaults ?? _stockDefaults;
  void save(String id, ReaderPreferences value) {
    _persist(_defaults, {..._series, id: value});
    _series[id] = value;
  }

  void setDefaults(ReaderPreferences value) {
    _persist(value, _series);
    _defaults = value;
  }

  void reset(String id) {
    final next = Map<String, ReaderPreferences>.of(_series)..remove(id);
    _persist(_defaults, next);
    _series.remove(id);
  }

  void _persist(
    ReaderPreferences? defaults,
    Map<String, ReaderPreferences> series, {
    Map<String, Map<PageId, ReaderPageRotation>>? rotations,
  }) {
    if (file == null) return;
    file!.parent.createSync(recursive: true);
    final temporary = File('${file!.path}.tmp');
    try {
      temporary.writeAsStringSync(
        jsonEncode({
          'version': 2,
          'hasCustomDefaults': defaults != null,
          'defaults': (defaults ?? _stockDefaults).toJson(),
          'series': series.map((key, value) => MapEntry(key, value.toJson())),
          if (_lastReadDocumentId != null)
            'lastReadDocumentId': _lastReadDocumentId,
          'pageRotations': (rotations ?? _pageRotations).map(
            (document, pages) => MapEntry(
              document,
              pages.map(
                (page, rotation) => MapEntry(page.value, rotation.toJson()),
              ),
            ),
          ),
        }),
        flush: true,
      );
      temporary.renameSync(file!.path);
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }
}
