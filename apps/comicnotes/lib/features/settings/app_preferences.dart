import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:flutter/material.dart';

enum AppStartupPage { home, library, lastRead, search, notes }

enum SeriesRatingSource { community, personal }

enum SeriesReadingStatusSource { local, bangumi }

typedef LibraryColumnStyle = ({String? title, String? template});

enum CommunityTagVisibility {
  automatic,
  alwaysShow,
  alwaysHide;

  bool shows({required bool hasPersonalTags}) => switch (this) {
    automatic => !hasPersonalTags,
    alwaysShow => true,
    alwaysHide => false,
  };
}

class AppPreferences {
  const AppPreferences({
    this.theme = ThemeMode.system,
    this.startupPage = AppStartupPage.home,
    this.communityTagVisibility = CommunityTagVisibility.automatic,
    this.seriesRatingSource = SeriesRatingSource.community,
    this.seriesReadingStatusSource = SeriesReadingStatusSource.local,
    this.showPublicationStatusOnCovers = true,
    this.visibleSeriesColumns,
    this.visibleSingleBookColumns,
    this.seriesColumnStyles = const {},
    this.singleBookColumnStyles = const {},
    this.seriesColumnWidths = const {},
    this.singleBookColumnWidths = const {},
  });

  final ThemeMode theme;
  final AppStartupPage startupPage;
  final CommunityTagVisibility communityTagVisibility;
  final SeriesRatingSource seriesRatingSource;
  final SeriesReadingStatusSource seriesReadingStatusSource;
  final bool showPublicationStatusOnCovers;
  final Set<String>? visibleSeriesColumns;
  final Set<String>? visibleSingleBookColumns;
  final Map<String, LibraryColumnStyle> seriesColumnStyles;
  final Map<String, LibraryColumnStyle> singleBookColumnStyles;
  final Map<String, double> seriesColumnWidths;
  final Map<String, double> singleBookColumnWidths;

  AppPreferences copyWith({
    ThemeMode? theme,
    AppStartupPage? startupPage,
    CommunityTagVisibility? communityTagVisibility,
    SeriesRatingSource? seriesRatingSource,
    SeriesReadingStatusSource? seriesReadingStatusSource,
    bool? showPublicationStatusOnCovers,
    Map<String, double>? seriesColumnWidths,
    Map<String, double>? singleBookColumnWidths,
  }) => AppPreferences(
    theme: theme ?? this.theme,
    startupPage: startupPage ?? this.startupPage,
    communityTagVisibility:
        communityTagVisibility ?? this.communityTagVisibility,
    seriesRatingSource: seriesRatingSource ?? this.seriesRatingSource,
    seriesReadingStatusSource:
        seriesReadingStatusSource ?? this.seriesReadingStatusSource,
    showPublicationStatusOnCovers:
        showPublicationStatusOnCovers ?? this.showPublicationStatusOnCovers,
    visibleSeriesColumns: visibleSeriesColumns,
    visibleSingleBookColumns: visibleSingleBookColumns,
    seriesColumnStyles: seriesColumnStyles,
    singleBookColumnStyles: singleBookColumnStyles,
    seriesColumnWidths: seriesColumnWidths ?? this.seriesColumnWidths,
    singleBookColumnWidths:
        singleBookColumnWidths ?? this.singleBookColumnWidths,
  );

  AppPreferences _withLibraryColumns(
    bool singleBooks,
    Set<String>? columns,
    Map<String, LibraryColumnStyle>? styles,
  ) => AppPreferences(
    theme: theme,
    startupPage: startupPage,
    communityTagVisibility: communityTagVisibility,
    seriesRatingSource: seriesRatingSource,
    seriesReadingStatusSource: seriesReadingStatusSource,
    showPublicationStatusOnCovers: showPublicationStatusOnCovers,
    visibleSeriesColumns: singleBooks ? visibleSeriesColumns : columns,
    visibleSingleBookColumns: singleBooks ? columns : visibleSingleBookColumns,
    seriesColumnStyles: singleBooks
        ? seriesColumnStyles
        : styles ?? seriesColumnStyles,
    singleBookColumnStyles: singleBooks
        ? styles ?? singleBookColumnStyles
        : singleBookColumnStyles,
    seriesColumnWidths: seriesColumnWidths,
    singleBookColumnWidths: singleBookColumnWidths,
  );

  factory AppPreferences.fromJson(Map<String, dynamic> json) => AppPreferences(
    theme:
        ThemeMode.values
            .where((value) => value.name == json['theme'])
            .firstOrNull ??
        ThemeMode.system,
    startupPage:
        AppStartupPage.values
            .where((value) => value.name == json['startupPage'])
            .firstOrNull ??
        AppStartupPage.home,
    communityTagVisibility:
        CommunityTagVisibility.values
            .where((value) => value.name == json['communityTagVisibility'])
            .firstOrNull ??
        (json['showCommunityTagsWithPersonal'] == true
            ? CommunityTagVisibility.alwaysShow
            : CommunityTagVisibility.automatic),
    seriesRatingSource: json['seriesRatingSource'] == 'personal'
        ? SeriesRatingSource.personal
        : SeriesRatingSource.community,
    seriesReadingStatusSource: json['seriesReadingStatusSource'] == 'bangumi'
        ? SeriesReadingStatusSource.bangumi
        : SeriesReadingStatusSource.local,
    showPublicationStatusOnCovers:
        json['showPublicationStatusOnCovers'] != false,
    visibleSeriesColumns: _readVisibleColumns(json['visibleSeriesColumns']),
    visibleSingleBookColumns: _readVisibleColumns(
      json['visibleSingleBookColumns'],
    ),
    seriesColumnStyles: _readColumnStyles(json['seriesColumnStyles']),
    singleBookColumnStyles: _readColumnStyles(json['singleBookColumnStyles']),
    seriesColumnWidths: _readColumnWidths(json['seriesColumnWidths']),
    singleBookColumnWidths: _readColumnWidths(json['singleBookColumnWidths']),
  );

  static Map<String, double> _readColumnWidths(Object? value) {
    if (value is! Map) return const {};
    final widths = <String, double>{};
    for (final entry in value.entries) {
      final id = entry.key;
      final width = entry.value;
      if (id is String &&
          id.isNotEmpty &&
          width is num &&
          width.isFinite &&
          width > 0) {
        widths[id] = width.toDouble();
      }
    }
    return Map.unmodifiable(widths);
  }

  static Set<String>? _readVisibleColumns(Object? value) =>
      value is List && value.every((id) => id is String && id.isNotEmpty)
      ? Set.unmodifiable(value.cast<String>())
      : null;

  static Map<String, LibraryColumnStyle> _readColumnStyles(Object? value) {
    if (value is! Map) return const {};
    return _normalizeColumnStyles({
      for (final entry in value.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: (
            title: _readColumnText(entry.value['title']),
            template: _readColumnText(entry.value['template']),
          ),
    });
  }

  static String? _readColumnText(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, LibraryColumnStyle> _normalizeColumnStyles(
    Map<String, LibraryColumnStyle> styles,
  ) {
    final normalized = <String, LibraryColumnStyle>{};
    for (final MapEntry(key: id, value: style) in styles.entries) {
      if (id.trim().isEmpty) continue;
      final title = _readColumnText(style.title);
      final template = _readColumnText(style.template);
      if (title != null || template != null) {
        normalized[id] = (title: title, template: template);
      }
    }
    return Map.unmodifiable(normalized);
  }

  static Map<String, Object> _encodeColumnStyles(
    Map<String, LibraryColumnStyle> styles,
  ) => {
    for (final MapEntry(key: id, value: style) in styles.entries)
      id: {'title': ?style.title, 'template': ?style.template},
  };

  Map<String, Object> toJson() => {
    'theme': theme.name,
    'startupPage': startupPage.name,
    'communityTagVisibility': communityTagVisibility.name,
    'seriesRatingSource': seriesRatingSource.name,
    'seriesReadingStatusSource': seriesReadingStatusSource.name,
    'showPublicationStatusOnCovers': showPublicationStatusOnCovers,
    if (visibleSeriesColumns case final columns?)
      'visibleSeriesColumns': columns.toList()..sort(),
    if (visibleSingleBookColumns case final columns?)
      'visibleSingleBookColumns': columns.toList()..sort(),
    if (seriesColumnStyles.isNotEmpty)
      'seriesColumnStyles': _encodeColumnStyles(seriesColumnStyles),
    if (singleBookColumnStyles.isNotEmpty)
      'singleBookColumnStyles': _encodeColumnStyles(singleBookColumnStyles),
    if (seriesColumnWidths.isNotEmpty) 'seriesColumnWidths': seriesColumnWidths,
    if (singleBookColumnWidths.isNotEmpty)
      'singleBookColumnWidths': singleBookColumnWidths,
  };
}

/// App presentation preferences, independent of credentials and reading data.
/// Persistence completes before the new value becomes visible to listeners.
class AppPreferencesStore extends ChangeNotifier {
  AppPreferencesStore({this.file}) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        _value = AppPreferences.fromJson(json);
      } on FormatException {
        // Invalid preferences do not prevent the library from opening.
      } on FileSystemException {
        // Keep defaults if the local preferences cannot be read.
      } on TypeError {
        // Incompatible fields do not affect the library database.
      }
    }
  }

  final File? file;
  AppPreferences _value = const AppPreferences();
  AppPreferences get value => _value;

  void setTheme(ThemeMode value) => _save(_value.copyWith(theme: value));
  void setStartupPage(AppStartupPage value) =>
      _save(_value.copyWith(startupPage: value));
  void setCommunityTagVisibility(CommunityTagVisibility value) =>
      _save(_value.copyWith(communityTagVisibility: value));
  void setSeriesRatingSource(SeriesRatingSource value) =>
      _save(_value.copyWith(seriesRatingSource: value));
  void setSeriesReadingStatusSource(SeriesReadingStatusSource value) =>
      _save(_value.copyWith(seriesReadingStatusSource: value));
  void setShowPublicationStatusOnCovers(bool value) =>
      _save(_value.copyWith(showPublicationStatusOnCovers: value));
  void setVisibleLibraryColumns({
    required bool singleBooks,
    required Set<String>? columns,
    Map<String, LibraryColumnStyle>? styles,
  }) => _save(
    _value._withLibraryColumns(
      singleBooks,
      columns == null ? null : Set.unmodifiable(columns),
      styles == null ? null : AppPreferences._normalizeColumnStyles(styles),
    ),
  );

  void setLibraryColumnWidths({
    required bool singleBooks,
    required Map<String, double> widths,
  }) {
    final normalized = AppPreferences._readColumnWidths(widths);
    _save(
      singleBooks
          ? _value.copyWith(singleBookColumnWidths: normalized)
          : _value.copyWith(seriesColumnWidths: normalized),
    );
  }

  void _save(AppPreferences next) {
    if (next.theme == _value.theme &&
        next.startupPage == _value.startupPage &&
        next.communityTagVisibility == _value.communityTagVisibility &&
        next.seriesRatingSource == _value.seriesRatingSource &&
        next.seriesReadingStatusSource == _value.seriesReadingStatusSource &&
        next.showPublicationStatusOnCovers ==
            _value.showPublicationStatusOnCovers &&
        setEquals(next.visibleSeriesColumns, _value.visibleSeriesColumns) &&
        setEquals(
          next.visibleSingleBookColumns,
          _value.visibleSingleBookColumns,
        ) &&
        mapEquals(next.seriesColumnStyles, _value.seriesColumnStyles) &&
        mapEquals(next.singleBookColumnStyles, _value.singleBookColumnStyles) &&
        mapEquals(next.seriesColumnWidths, _value.seriesColumnWidths) &&
        mapEquals(next.singleBookColumnWidths, _value.singleBookColumnWidths)) {
      return;
    }
    if (file case final target?) {
      target.parent.createSync(recursive: true);
      final temporary = File('${target.path}.tmp');
      try {
        temporary.writeAsStringSync(
          jsonEncode({'version': 1, ...next.toJson()}),
          flush: true,
        );
        temporary.renameSync(target.path);
      } finally {
        if (temporary.existsSync()) temporary.deleteSync();
      }
    }
    _value = next;
    notifyListeners();
  }
}
