import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_reader/comicnotes_reader.dart';

/// Small local preference file, separate from library data and credentials.
class ReaderPreferencesStore {
  ReaderPreferencesStore({this.file}) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        _defaults = ReaderPreferences.fromJson(
          json['defaults'] as Map<String, dynamic>,
        );
        final series = json['series'] as Map<String, dynamic>;
        for (final entry in series.entries) {
          _series[entry.key] = ReaderPreferences.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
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
  ReaderPreferences _defaults = const ReaderPreferences();
  final _series = <String, ReaderPreferences>{};
  ReaderPreferences forSeries(String id) => _series[id] ?? _defaults;
  ReaderPreferences get defaults => _defaults;
  void save(String id, ReaderPreferences value) {
    _series[id] = value;
    _persist();
  }

  void setDefaults(ReaderPreferences value) {
    _defaults = value;
    _persist();
  }

  void reset(String id) {
    _series.remove(id);
    _persist();
  }

  void _persist() {
    if (file == null) return;
    file!.parent.createSync(recursive: true);
    final temporary = File('${file!.path}.tmp');
    temporary.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'defaults': _defaults.toJson(),
        'series': _series.map((key, value) => MapEntry(key, value.toJson())),
      }),
      flush: true,
    );
    temporary.renameSync(file!.path);
  }
}
