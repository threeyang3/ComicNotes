import 'dart:ui' show Size;
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import '../folders/folder_settings.dart';
import 'epub_reader_state.dart';

typedef _SplitResumeHalf = ({
  String fingerprint,
  PageId pageId,
  int progressMicros,
  int halfFromLeft,
});

/// Small local preference file, separate from library data and credentials.
class ReaderPreferencesStore extends ChangeNotifier {
  ReaderPreferencesStore({
    this.file,
    Database? database,
    bool defaultSplitWide = false,
  }) : _deviceDefaults = defaultSplitWide
           ? const ReaderPreferences(splitWide: true)
           : _stockDefaults {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        _embeddedEpub = json['epub'];
        final lastRead = json['lastReadDocumentId'];
        if (lastRead is String && lastRead.isNotEmpty) {
          _lastReadDocumentId = lastRead;
        }
        if (json['splitResumeHalves']
            case final Map<String, dynamic> documents) {
          for (final entry in documents.entries) {
            if (entry.value
                case {
                  'fingerprint': final String fingerprint,
                  'pageId': final String pageId,
                  'progressMicros': final int progressMicros,
                  'halfFromLeft': final int halfFromLeft,
                }
                when entry.key.isNotEmpty &&
                    fingerprint.isNotEmpty &&
                    pageId.isNotEmpty &&
                    (halfFromLeft == 0 || halfFromLeft == 1)) {
              _splitResumeHalves[entry.key] = (
                fingerprint: fingerprint,
                pageId: PageId(pageId),
                progressMicros: progressMicros,
                halfFromLeft: halfFromLeft,
              );
            }
          }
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
        if (json['gutterMarks'] case final Map<String, dynamic> documents) {
          for (final document in documents.entries) {
            if (document.value is! Map<String, dynamic>) continue;
            final spreads = <String, ReaderGutterBounds>{};
            for (final spread
                in (document.value as Map<String, dynamic>).entries) {
              final bounds = ReaderGutterBounds.tryFromJson(spread.value);
              if (spread.key.isNotEmpty && bounds != null) {
                spreads[spread.key] = bounds;
              }
            }
            if (spreads.isNotEmpty) _gutterMarks[document.key] = spreads;
          }
        }
        final defaults = ReaderPreferences.fromJson(
          json['defaults'] as Map<String, dynamic>,
        );
        _defaultAnnotationDisplay = defaults.annotationDisplay;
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
        if (json['seriesAnnotationDisplays']
            case final Map<String, dynamic> modes) {
          for (final entry in modes.entries) {
            if (ReaderAnnotationDisplay.fromName(entry.value)
                case final mode?) {
              _seriesAnnotationDisplays[entry.key] = mode;
            }
          }
        }
        if (json['folders'] case final List<Object?> folders) {
          for (final item in folders) {
            if (item is! Map<String, dynamic>) continue;
            final location = FolderLocation.tryFromJson(item['location']);
            final settings = FolderSettings.tryFromJson(item['settings']);
            if (location != null && settings != null && !settings.isEmpty) {
              _folders[location.key] = (location: location, settings: settings);
            }
          }
        }
        if (json['documentFolders'] case final Map<String, dynamic> documents) {
          final locations = <String, FolderLocation>{};
          if (json['folderLocations'] case final List<Object?> rows) {
            for (final row in rows) {
              final location = FolderLocation.tryFromJson(row);
              if (location != null) locations[location.key] = location;
            }
          }
          for (final item in documents.entries) {
            final location = item.value is String
                ? locations[item.value]
                : FolderLocation.tryFromJson(item.value);
            if (item.key.isNotEmpty && location != null) {
              _documentFolders[item.key] = location;
            }
          }
        }
      } on FormatException {
        /* Invalid preferences do not block reading. */
      } on FileSystemException {
        /* Reading remains available. */
      } on TypeError {
        /* Ignore incompatible preference data. */
      }
    }
    epub = EpubReaderStateStore(
      json: _embeddedEpub,
      database: database,
      onPersist: database == null
          ? (snapshot) => _persist(_defaults, _series, epubSnapshot: snapshot)
          : null,
    );
  }
  final File? file;
  Object? _embeddedEpub;
  late final EpubReaderStateStore epub;
  // The serialized stock defaults identify older files with no user override.
  static const _stockDefaults = ReaderPreferences();
  final ReaderPreferences _deviceDefaults;
  bool get defaultSplitWide => _deviceDefaults.splitWide;

  static ReaderPreferences automaticComicLayout(
    Size viewport, {
    required bool phone,
    required bool manga,
  }) {
    final base = ReaderPreferences(
      doublePage:
          !phone &&
          viewport.width >= 900 &&
          viewport.width >= viewport.height * 1.45,
      splitWide: phone,
    );
    return manga ? ReaderPreset.manga.apply(base) : base;
  }

  ReaderPreferences? _defaults;
  final _series = <String, ReaderPreferences>{};
  ReaderAnnotationDisplay _defaultAnnotationDisplay =
      ReaderAnnotationDisplay.filled;
  final _seriesAnnotationDisplays = <String, ReaderAnnotationDisplay>{};
  final _folders =
      <String, ({FolderLocation location, FolderSettings settings})>{};
  final _documentFolders = <String, FolderLocation>{};
  final _pageRotations = <String, Map<PageId, ReaderPageRotation>>{};
  final _gutterMarks = <String, Map<String, ReaderGutterBounds>>{};
  var _splitResumeHalves = <String, _SplitResumeHalf>{};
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

  /// A local refinement of the exact page-level progress event that saved it.
  int? splitResumeHalf(
    String documentId, {
    required String fingerprint,
    required PageId pageId,
    required DateTime progressUpdatedAt,
  }) {
    final saved = _splitResumeHalves[documentId];
    if (saved == null ||
        saved.fingerprint != fingerprint ||
        saved.pageId != pageId ||
        saved.progressMicros != progressUpdatedAt.microsecondsSinceEpoch) {
      return null;
    }
    return saved.halfFromLeft;
  }

  /// Stores the physical half, with zero denoting the left side.
  void saveSplitResumeHalf(
    String documentId, {
    required String fingerprint,
    required PageId pageId,
    required DateTime progressUpdatedAt,
    required int? halfFromLeft,
  }) {
    _SplitResumeHalf? saved;
    if (halfFromLeft != null) {
      if (halfFromLeft != 0 && halfFromLeft != 1) {
        throw RangeError.range(halfFromLeft, 0, 1, 'halfFromLeft');
      }
      if (documentId.isEmpty || fingerprint.isEmpty || pageId.value.isEmpty) {
        throw ArgumentError(
          'A split resume position requires document and page identity.',
        );
      }
      saved = (
        fingerprint: fingerprint,
        pageId: pageId,
        progressMicros: progressUpdatedAt.microsecondsSinceEpoch,
        halfFromLeft: halfFromLeft,
      );
    }
    if (_splitResumeHalves[documentId] == saved) return;
    final next = {..._splitResumeHalves};
    if (saved == null) {
      next.remove(documentId);
    } else {
      next[documentId] = saved;
    }
    _persist(_defaults, _series, splitResumeHalves: next);
    _splitResumeHalves = next;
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

  Map<String, ReaderGutterBounds> gutterMarksForDocument(String id) =>
      Map.unmodifiable(_gutterMarks[id] ?? const {});

  void saveGutterMark(
    String documentId,
    String spread,
    ReaderGutterBounds? bounds,
  ) {
    final spreads = {...?_gutterMarks[documentId]};
    if (bounds == null) {
      spreads.remove(spread);
    } else {
      spreads[spread] = bounds;
    }
    final marks = {..._gutterMarks};
    if (spreads.isEmpty) {
      marks.remove(documentId);
    } else {
      marks[documentId] = spreads;
    }
    _persist(_defaults, _series, gutterMarks: marks);
    _gutterMarks
      ..clear()
      ..addAll(marks);
  }

  ReaderPreferences forSeries(
    String id, {
    ReaderPreferences? automatic,
    String? documentId,
    FolderLocation? folder,
    String? localFilePath,
  }) {
    final reading =
        _series[id] ??
        inheritedFolderSettings(
          folder ??
              _documentFolders[documentId] ??
              FolderLocation.forLocalFile(localFilePath),
        ).reading ??
        _defaults ??
        automatic ??
        _deviceDefaults;
    final display = _seriesAnnotationDisplays[id] ?? _defaultAnnotationDisplay;
    // A saved brightness or layout can still leave the direction automatic.
    if (reading.direction == null && automatic?.direction != null) {
      return ReaderPreferences.fromJson({
        ...reading.toJson(),
        'direction': automatic!.direction,
        'annotationDisplay': display.name,
      });
    }
    return reading.withAnnotationDisplay(display);
  }

  /// Known import identity wins over a managed/offline copy's cache path.
  FolderLocation? folderForEntry(LibraryEntry entry) {
    final remembered = _documentFolders[entry.document.id.value];
    if (remembered != null) return remembered;
    for (final origin in entry.originLocations) {
      final location = FolderLocation.forLocalFile(origin);
      if (location != null) return location;
    }
    final replica = entry.replica;
    return replica?.kind == DocumentReplicaKind.local
        ? FolderLocation.forLocalFile(replica!.location)
        : null;
  }

  FolderLocation? folderForDocument(String id) => _documentFolders[id];
  bool get hasFolderSettings => _folders.isNotEmpty;

  List<FolderLocation> get configuredFolders =>
      [for (final item in _folders.values) item.location]
        ..sort((a, b) => a.displayPath.compareTo(b.displayPath));

  FolderSettings settingsForFolder(FolderLocation location) =>
      _folders[location.key]?.settings ?? const FolderSettings();

  FolderSettings inheritedFolderSettings(FolderLocation? location) {
    ReaderPreferences? reading;
    FolderCoverPolicy? cover;
    for (final key in location?.nearestKeys ?? const <String>[]) {
      final settings = _folders[key]?.settings;
      reading ??= settings?.reading;
      cover ??= settings?.cover;
      if (reading != null && cover != null) break;
    }
    return FolderSettings(reading: reading, cover: cover);
  }

  void saveFolder(FolderLocation location, FolderSettings settings) {
    final next = {..._folders};
    if (settings.isEmpty) {
      next.remove(location.key);
    } else {
      next[location.key] = (location: location, settings: settings);
    }
    _persist(_defaults, _series, folders: next);
    _folders
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  void rememberDocumentFolder(String id, FolderLocation location) =>
      rememberDocumentFolders({id: location});

  /// Bulk imports write one small preference snapshot rather than one per page
  /// or per preview. The original directory is retained for managed copies.
  void rememberDocumentFolders(Map<String, FolderLocation> locations) {
    final changed = locations.entries.where(
      (item) =>
          item.key.isNotEmpty &&
          (_documentFolders[item.key]?.key != item.value.key ||
              !listEquals(
                _documentFolders[item.key]?.ancestors,
                item.value.ancestors,
              )),
    );
    if (changed.isEmpty) return;
    final next = {
      ..._documentFolders,
      for (final item in changed) item.key: item.value,
    };
    _persist(_defaults, _series, documentFolders: next);
    _documentFolders
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  ReaderPreferences get defaults => (_defaults ?? _deviceDefaults)
      .withAnnotationDisplay(_defaultAnnotationDisplay);
  void save(String id, ReaderPreferences value) {
    _persist(_defaults, {..._series, id: value});
    _series[id] = value;
  }

  void setDefaults(ReaderPreferences value) {
    _persist(value, _series, defaultAnnotationDisplay: value.annotationDisplay);
    _defaults = value;
    _defaultAnnotationDisplay = value.annotationDisplay;
    notifyListeners();
  }

  /// Changing annotation visibility alone keeps automatic reading defaults.
  void setDefaultAnnotationDisplay(ReaderAnnotationDisplay mode) {
    if (mode == _defaultAnnotationDisplay) return;
    _persist(_defaults, _series, defaultAnnotationDisplay: mode);
    _defaultAnnotationDisplay = mode;
    notifyListeners();
  }

  /// Only an explicit choice in the reader creates a series override.
  void setSeriesAnnotationDisplay(String id, ReaderAnnotationDisplay mode) {
    if (_seriesAnnotationDisplays[id] == mode) return;
    final next = {..._seriesAnnotationDisplays, id: mode};
    _persist(_defaults, _series, seriesAnnotationDisplays: next);
    _seriesAnnotationDisplays[id] = mode;
  }

  void reset(String id) {
    final next = Map<String, ReaderPreferences>.of(_series)..remove(id);
    final modes = {..._seriesAnnotationDisplays}..remove(id);
    _persist(_defaults, next, seriesAnnotationDisplays: modes);
    _series.remove(id);
    _seriesAnnotationDisplays.remove(id);
  }

  void _persist(
    ReaderPreferences? defaults,
    Map<String, ReaderPreferences> series, {
    ReaderAnnotationDisplay? defaultAnnotationDisplay,
    Map<String, ReaderAnnotationDisplay>? seriesAnnotationDisplays,
    Map<String, Map<PageId, ReaderPageRotation>>? rotations,
    Map<String, Map<String, ReaderGutterBounds>>? gutterMarks,
    Map<String, ({FolderLocation location, FolderSettings settings})>? folders,
    Map<String, FolderLocation>? documentFolders,
    Map<String, _SplitResumeHalf>? splitResumeHalves,
    Map<String, Object?>? epubSnapshot,
  }) {
    if (file == null) return;
    final halves = splitResumeHalves ?? _splitResumeHalves;
    file!.parent.createSync(recursive: true);
    final temporary = File('${file!.path}.tmp');
    try {
      temporary.writeAsStringSync(
        jsonEncode({
          'version': 3,
          if (!epub.hasDatabaseSnapshot)
            'epub': epubSnapshot ?? _embeddedEpub ?? epub.toJson(),
          'hasCustomDefaults': defaults != null,
          'defaults': {
            ...(defaults ?? _stockDefaults).toJson(),
            'annotationDisplay':
                (defaultAnnotationDisplay ?? _defaultAnnotationDisplay).name,
          },
          'series': series.map(
            (key, value) =>
                MapEntry(key, value.toJson()..remove('annotationDisplay')),
          ),
          'seriesAnnotationDisplays':
              (seriesAnnotationDisplays ?? _seriesAnnotationDisplays).map(
                (key, value) => MapEntry(key, value.name),
              ),
          'folders': [
            for (final item in (folders ?? _folders).values)
              {
                'location': item.location.toJson(),
                'settings': item.settings.toJson(),
              },
          ],
          // A folder's ancestor chain is shared by all its books. Do not copy
          // long source paths into every binding in a large imported library.
          'folderLocations': {
            for (final location in (documentFolders ?? _documentFolders).values)
              location.key: location.toJson(),
          }.values.toList(),
          'documentFolders': (documentFolders ?? _documentFolders).map(
            (key, value) => MapEntry(key, value.key),
          ),
          if (_lastReadDocumentId != null)
            'lastReadDocumentId': _lastReadDocumentId,
          if (halves.isNotEmpty)
            'splitResumeHalves': halves.map(
              (id, resume) => MapEntry(id, {
                'fingerprint': resume.fingerprint,
                'pageId': resume.pageId.value,
                'progressMicros': resume.progressMicros,
                'halfFromLeft': resume.halfFromLeft,
              }),
            ),
          'gutterMarks': (gutterMarks ?? _gutterMarks).map(
            (document, spreads) => MapEntry(
              document,
              spreads.map(
                (spread, bounds) => MapEntry(spread, bounds.toJson()),
              ),
            ),
          ),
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
      if (epubSnapshot != null) _embeddedEpub = epubSnapshot;
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }
}
