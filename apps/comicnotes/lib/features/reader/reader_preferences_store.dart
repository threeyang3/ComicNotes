import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';

/// Small local preference file, separate from library data and credentials.
class ReaderPreferencesStore {
  ReaderPreferencesStore({this.file}) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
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
    Map<String, ReaderPreferences> series,
  ) {
    if (file == null) return;
    file!.parent.createSync(recursive: true);
    final temporary = File('${file!.path}.tmp');
    try {
      temporary.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'hasCustomDefaults': defaults != null,
          'defaults': (defaults ?? _stockDefaults).toJson(),
          'series': series.map((key, value) => MapEntry(key, value.toJson())),
        }),
        flush: true,
      );
      temporary.renameSync(file!.path);
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }
}
