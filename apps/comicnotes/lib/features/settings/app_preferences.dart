import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart' show CNSkin;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter/material.dart';

import '../library/series_edition_filter.dart';
import 'app_shortcuts.dart';

enum AppStartupPage { home, library, lastRead, search, notes }

enum HomeLayout {
  coverShelves('封面书架'),
  readingFocus('续读优先'),
  compactList('紧凑列表');

  const HomeLayout(this._label);
  final String _label;
  String get label => tr(_label);
}

enum HomeProgressStyle { bar, percentage }

enum VolumeReadingStyle { buttons, tinted }

enum ShelfGlyph {
  list('清单'),
  book('图书'),
  bookmark('书签'),
  star('星星'),
  heart('爱心'),
  leaf('叶子'),
  moon('月亮'),
  bolt('闪电'),
  flag('旗帜'),
  folder('文件夹'),
  sparkles('闪光'),
  archive('档案');

  const ShelfGlyph(this._label);
  final String _label;
  String get label => tr(_label);
}

enum SeriesRatingSource { community, personal }

enum SeriesReadingStatusSource { local, bangumi }

enum SeriesVolumeCountMode { allEditions, largestEdition }

enum MediaLibraryCardField {
  title('作品名'),
  year('年份'),
  volumeCount('馆藏卷数'),
  rating('评分'),
  readingProgress('阅读进度'),
  wantToReadBookmark('欲读图标');

  const MediaLibraryCardField(this._label);
  final String _label;
  String get label => tr(_label);
}

enum SeriesDetailStyle {
  classic('经典详情'),
  cinematic('沉浸详情');

  const SeriesDetailStyle(this._label);
  final String _label;
  String get label => tr(_label);
}

enum SeriesReadingRailSize {
  followPageSize,
  ten,
  twenty,
  all;

  int? volumeLimit(int pageSize) => switch (this) {
    followPageSize => pageSize,
    ten => 10,
    twenty => 20,
    all => null,
  };
}

enum SeriesVolumeLayout {
  adaptive('自适应卡片'),
  comfortable('单列卡片'),
  compact('紧凑列表'),
  gallerySmall('画廊 · 小封面', 104),
  galleryMedium('画廊 · 中封面', 144),
  galleryLarge('画廊 · 大封面', 192);

  const SeriesVolumeLayout(this._label, [this.galleryCoverWidth]);
  final String _label;
  String get label => tr(_label);
  final double? galleryCoverWidth;
}

enum SeriesVolumeCaptionLayout {
  aligned('卷册标题 · 对齐'),
  adaptive('卷册标题 · 自适应');

  const SeriesVolumeCaptionLayout(this._label);
  final String _label;
  String get label => tr(_label);
}

enum SeriesInfoPosition {
  aboveVolumes('卷册列表上方'),
  belowVolumes('卷册列表下方'),
  hidden('隐藏');

  const SeriesInfoPosition(this._label);
  final String _label;
  String get label => tr(_label);
}

enum NoteGalleryLayout {
  grid('网格'),
  masonry('瀑布流 · 等宽'),
  masonryHeight('瀑布流 · 等高'),
  list('列表');

  const NoteGalleryLayout(this._label);
  final String _label;
  String get label => tr(_label);
}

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

enum CommunityTagLimit {
  five(5),
  eight(8),
  ten(10),
  fifteen(15),
  twenty(20),
  all(null);

  const CommunityTagLimit(this.maximum);
  final int? maximum;
}

class AppPreferences {
  const AppPreferences({
    this.language = AppLanguagePreference.system,
    this.theme = ThemeMode.system,
    this.skin = CNSkin.classic,
    this.liquidGlass = false,
    this.liquidGlassBackground = false,
    this.volumeReadingStyle = VolumeReadingStyle.buttons,
    this.shelfIcons = const {},
    this.startupPage = AppStartupPage.home,
    this.communityTagVisibility = CommunityTagVisibility.automatic,
    this.communityTagLimit = CommunityTagLimit.five,
    this.seriesRatingSource = SeriesRatingSource.community,
    this.seriesReadingStatusSource = SeriesReadingStatusSource.local,
    this.showPublicationStatusOnCovers = true,
    this.libraryListView = false,
    this.libraryCoverWidth = 160,
    this.mediaLibraryCoverWidth = 160,
    this.hiddenMediaLibraryCardFields = const {},
    this.homeLayout = HomeLayout.coverShelves,
    this.homeCoverWidth = 160,
    this.showHomeComicTitles = true,
    this.homeProgressStyle = HomeProgressStyle.bar,
    this.seriesVolumeCountMode = SeriesVolumeCountMode.allEditions,
    this.seriesDetailStyle = SeriesDetailStyle.classic,
    this.seriesReadingEditions = const {},
    this.seriesResourceEditions = const {},
    this.readingEditionsWhileFiltering = const {},
    this.seriesVolumesPerPage = 10,
    this.seriesReadingRailSize = SeriesReadingRailSize.followPageSize,
    this.seriesVolumeLayout = SeriesVolumeLayout.adaptive,
    SeriesVolumeLayout seriesCinematicVolumeLayout =
        SeriesVolumeLayout.galleryLarge,
    this.seriesVolumeCaptionLayout = SeriesVolumeCaptionLayout.aligned,
    this.alternateSeriesVolumeLayout = SeriesVolumeLayout.galleryMedium,
    this.seriesDescriptionPosition = SeriesInfoPosition.aboveVolumes,
    this.seriesResourceOverviewPosition = SeriesInfoPosition.aboveVolumes,
    this.sidebarCollapsed = false,
    this.sidebarIconsOnly = false,
    this.sidebarShelvesExpanded = true,
    this.showArtbookSection = true,
    this.showLightNovelSection = true,
    this.readerControlsAutoHideSeconds = defaultReaderControlsAutoHideSeconds,
    this.continueOnLocalVolumeEndTurn = true,
    this.noteGalleryLayout = NoteGalleryLayout.grid,
    this.noteGalleryGroupByWork = false,
    this.noteGalleryCardWidth = 280,
    this.visibleSeriesColumns,
    this.visibleSingleBookColumns,
    this.seriesColumnStyles = const {},
    this.singleBookColumnStyles = const {},
    this.seriesColumnWidths = const {},
    this.singleBookColumnWidths = const {},
    this.seriesColumnOrder = const [],
    this.singleBookColumnOrder = const [],
    this.libraryPreviewWidth = 0,
    this.automaticCacheLimitMiB = 0,
    this.shortcuts = const {},
  }) : seriesCinematicVolumeLayout =
           seriesCinematicVolumeLayout == SeriesVolumeLayout.gallerySmall ||
               seriesCinematicVolumeLayout == SeriesVolumeLayout.galleryMedium
           ? seriesCinematicVolumeLayout
           : SeriesVolumeLayout.galleryLarge;

  final AppLanguagePreference language;
  final ThemeMode theme;
  final CNSkin skin;
  final bool liquidGlass;
  final bool liquidGlassBackground;
  final VolumeReadingStyle volumeReadingStyle;
  final Map<String, ShelfGlyph> shelfIcons;
  final AppStartupPage startupPage;
  final CommunityTagVisibility communityTagVisibility;
  final CommunityTagLimit communityTagLimit;
  final SeriesRatingSource seriesRatingSource;
  final SeriesReadingStatusSource seriesReadingStatusSource;
  final bool showPublicationStatusOnCovers;
  final bool libraryListView;
  static const libraryCoverWidths = [128.0, 160.0, 200.0, 240.0];
  static const seriesPageSizes = [10, 20, 50, 100];
  static const noteGalleryCardWidths = [160.0, 220.0, 280.0, 360.0];
  static const readerControlsAutoHideChoices = [2, 3, 5, 10];
  static const defaultReaderControlsAutoHideSeconds = 3;

  final double libraryCoverWidth;
  final double mediaLibraryCoverWidth;
  final Set<MediaLibraryCardField> hiddenMediaLibraryCardFields;
  final HomeLayout homeLayout;
  final double homeCoverWidth;
  final bool showHomeComicTitles;
  final HomeProgressStyle homeProgressStyle;
  final SeriesVolumeCountMode seriesVolumeCountMode;
  final SeriesDetailStyle seriesDetailStyle;
  final Map<String, String> seriesReadingEditions;
  final Map<SeriesEditionScope, SeriesEditionFilter> seriesResourceEditions;
  final Map<SeriesEditionScope, SeriesEditionFilter>
  readingEditionsWhileFiltering;

  SeriesEditionFilter? readingEditionFor(SeriesEditionScope scope) {
    final filter = seriesResourceEditions[scope];
    return filter?.selectsEdition == true
        ? filter
        : readingEditionsWhileFiltering[scope];
  }

  final int seriesVolumesPerPage;
  final SeriesReadingRailSize seriesReadingRailSize;
  final SeriesVolumeLayout seriesVolumeLayout;
  final SeriesVolumeLayout seriesCinematicVolumeLayout;
  final SeriesVolumeCaptionLayout seriesVolumeCaptionLayout;
  final SeriesVolumeLayout alternateSeriesVolumeLayout;
  final SeriesInfoPosition seriesDescriptionPosition;
  final SeriesInfoPosition seriesResourceOverviewPosition;
  final bool sidebarCollapsed;
  final bool sidebarIconsOnly;
  final bool sidebarShelvesExpanded;
  final bool showArtbookSection;
  final bool showLightNovelSection;
  final int readerControlsAutoHideSeconds;
  final bool continueOnLocalVolumeEndTurn;
  final NoteGalleryLayout noteGalleryLayout;
  final bool noteGalleryGroupByWork;
  final double noteGalleryCardWidth;
  final Set<String>? visibleSeriesColumns;
  final Set<String>? visibleSingleBookColumns;
  final Map<String, LibraryColumnStyle> seriesColumnStyles;
  final Map<String, LibraryColumnStyle> singleBookColumnStyles;
  final Map<String, double> seriesColumnWidths;
  final Map<String, double> singleBookColumnWidths;
  final List<String> seriesColumnOrder, singleBookColumnOrder;
  final double libraryPreviewWidth;
  final int automaticCacheLimitMiB;
  final Map<AppShortcut, String> shortcuts;

  AppPreferences copyWith({
    AppLanguagePreference? language,
    ThemeMode? theme,
    CNSkin? skin,
    bool? liquidGlass,
    bool? liquidGlassBackground,
    VolumeReadingStyle? volumeReadingStyle,
    Map<String, ShelfGlyph>? shelfIcons,
    AppStartupPage? startupPage,
    CommunityTagVisibility? communityTagVisibility,
    CommunityTagLimit? communityTagLimit,
    SeriesRatingSource? seriesRatingSource,
    SeriesReadingStatusSource? seriesReadingStatusSource,
    bool? showPublicationStatusOnCovers,
    bool? libraryListView,
    double? libraryCoverWidth,
    double? mediaLibraryCoverWidth,
    Set<MediaLibraryCardField>? hiddenMediaLibraryCardFields,
    HomeLayout? homeLayout,
    double? homeCoverWidth,
    bool? showHomeComicTitles,
    HomeProgressStyle? homeProgressStyle,
    SeriesVolumeCountMode? seriesVolumeCountMode,
    SeriesDetailStyle? seriesDetailStyle,
    Map<String, String>? seriesReadingEditions,
    Map<SeriesEditionScope, SeriesEditionFilter>? seriesResourceEditions,
    Map<SeriesEditionScope, SeriesEditionFilter>? readingEditionsWhileFiltering,
    int? seriesVolumesPerPage,
    SeriesReadingRailSize? seriesReadingRailSize,
    SeriesVolumeLayout? seriesVolumeLayout,
    SeriesVolumeLayout? seriesCinematicVolumeLayout,
    SeriesVolumeCaptionLayout? seriesVolumeCaptionLayout,
    SeriesVolumeLayout? alternateSeriesVolumeLayout,
    SeriesInfoPosition? seriesDescriptionPosition,
    SeriesInfoPosition? seriesResourceOverviewPosition,
    bool? sidebarCollapsed,
    bool? sidebarIconsOnly,
    bool? sidebarShelvesExpanded,
    bool? showArtbookSection,
    bool? showLightNovelSection,
    int? readerControlsAutoHideSeconds,
    bool? continueOnLocalVolumeEndTurn,
    NoteGalleryLayout? noteGalleryLayout,
    bool? noteGalleryGroupByWork,
    double? noteGalleryCardWidth,
    Map<String, double>? seriesColumnWidths,
    Map<String, double>? singleBookColumnWidths,
    double? libraryPreviewWidth,
    int? automaticCacheLimitMiB,
    Map<AppShortcut, String>? shortcuts,
  }) => AppPreferences(
    language: language ?? this.language,
    theme: theme ?? this.theme,
    skin: skin ?? this.skin,
    liquidGlass: liquidGlass ?? this.liquidGlass,
    liquidGlassBackground: liquidGlassBackground ?? this.liquidGlassBackground,
    volumeReadingStyle: volumeReadingStyle ?? this.volumeReadingStyle,
    shelfIcons: shelfIcons ?? this.shelfIcons,
    startupPage: startupPage ?? this.startupPage,
    communityTagVisibility:
        communityTagVisibility ?? this.communityTagVisibility,
    communityTagLimit: communityTagLimit ?? this.communityTagLimit,
    seriesRatingSource: seriesRatingSource ?? this.seriesRatingSource,
    seriesReadingStatusSource:
        seriesReadingStatusSource ?? this.seriesReadingStatusSource,
    showPublicationStatusOnCovers:
        showPublicationStatusOnCovers ?? this.showPublicationStatusOnCovers,
    libraryListView: libraryListView ?? this.libraryListView,
    libraryCoverWidth: libraryCoverWidth ?? this.libraryCoverWidth,
    mediaLibraryCoverWidth:
        mediaLibraryCoverWidth ?? this.mediaLibraryCoverWidth,
    hiddenMediaLibraryCardFields:
        hiddenMediaLibraryCardFields ?? this.hiddenMediaLibraryCardFields,
    homeLayout: homeLayout ?? this.homeLayout,
    homeCoverWidth: homeCoverWidth ?? this.homeCoverWidth,
    showHomeComicTitles: showHomeComicTitles ?? this.showHomeComicTitles,
    homeProgressStyle: homeProgressStyle ?? this.homeProgressStyle,
    seriesVolumeCountMode: seriesVolumeCountMode ?? this.seriesVolumeCountMode,
    seriesDetailStyle: seriesDetailStyle ?? this.seriesDetailStyle,
    seriesReadingEditions: seriesReadingEditions ?? this.seriesReadingEditions,
    seriesResourceEditions:
        seriesResourceEditions ?? this.seriesResourceEditions,
    readingEditionsWhileFiltering:
        readingEditionsWhileFiltering ?? this.readingEditionsWhileFiltering,
    seriesVolumesPerPage: seriesVolumesPerPage ?? this.seriesVolumesPerPage,
    seriesReadingRailSize: seriesReadingRailSize ?? this.seriesReadingRailSize,
    seriesVolumeLayout: seriesVolumeLayout ?? this.seriesVolumeLayout,
    seriesCinematicVolumeLayout:
        seriesCinematicVolumeLayout ?? this.seriesCinematicVolumeLayout,
    seriesVolumeCaptionLayout:
        seriesVolumeCaptionLayout ?? this.seriesVolumeCaptionLayout,
    alternateSeriesVolumeLayout:
        alternateSeriesVolumeLayout ?? this.alternateSeriesVolumeLayout,
    seriesDescriptionPosition:
        seriesDescriptionPosition ?? this.seriesDescriptionPosition,
    seriesResourceOverviewPosition:
        seriesResourceOverviewPosition ?? this.seriesResourceOverviewPosition,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    sidebarIconsOnly: sidebarIconsOnly ?? this.sidebarIconsOnly,
    sidebarShelvesExpanded:
        sidebarShelvesExpanded ?? this.sidebarShelvesExpanded,
    showArtbookSection: showArtbookSection ?? this.showArtbookSection,
    showLightNovelSection: showLightNovelSection ?? this.showLightNovelSection,
    readerControlsAutoHideSeconds:
        readerControlsAutoHideSeconds ?? this.readerControlsAutoHideSeconds,
    continueOnLocalVolumeEndTurn:
        continueOnLocalVolumeEndTurn ?? this.continueOnLocalVolumeEndTurn,
    noteGalleryLayout: noteGalleryLayout ?? this.noteGalleryLayout,
    noteGalleryGroupByWork:
        noteGalleryGroupByWork ?? this.noteGalleryGroupByWork,
    noteGalleryCardWidth: noteGalleryCardWidth ?? this.noteGalleryCardWidth,
    visibleSeriesColumns: visibleSeriesColumns,
    visibleSingleBookColumns: visibleSingleBookColumns,
    seriesColumnStyles: seriesColumnStyles,
    singleBookColumnStyles: singleBookColumnStyles,
    seriesColumnWidths: seriesColumnWidths ?? this.seriesColumnWidths,
    singleBookColumnWidths:
        singleBookColumnWidths ?? this.singleBookColumnWidths,
    seriesColumnOrder: seriesColumnOrder,
    singleBookColumnOrder: singleBookColumnOrder,
    libraryPreviewWidth: libraryPreviewWidth ?? this.libraryPreviewWidth,
    automaticCacheLimitMiB:
        automaticCacheLimitMiB ?? this.automaticCacheLimitMiB,
    shortcuts: shortcuts ?? this.shortcuts,
  );

  AppPreferences _withLibraryColumns(
    bool singleBooks,
    Set<String>? columns,
    Map<String, LibraryColumnStyle>? styles,
    List<String>? order,
  ) => AppPreferences(
    language: language,
    theme: theme,
    skin: skin,
    liquidGlass: liquidGlass,
    liquidGlassBackground: liquidGlassBackground,
    volumeReadingStyle: volumeReadingStyle,
    shelfIcons: shelfIcons,
    startupPage: startupPage,
    communityTagVisibility: communityTagVisibility,
    communityTagLimit: communityTagLimit,
    seriesRatingSource: seriesRatingSource,
    seriesReadingStatusSource: seriesReadingStatusSource,
    showPublicationStatusOnCovers: showPublicationStatusOnCovers,
    libraryListView: libraryListView,
    libraryCoverWidth: libraryCoverWidth,
    mediaLibraryCoverWidth: mediaLibraryCoverWidth,
    hiddenMediaLibraryCardFields: hiddenMediaLibraryCardFields,
    homeLayout: homeLayout,
    homeCoverWidth: homeCoverWidth,
    showHomeComicTitles: showHomeComicTitles,
    homeProgressStyle: homeProgressStyle,
    seriesVolumeCountMode: seriesVolumeCountMode,
    seriesDetailStyle: seriesDetailStyle,
    seriesReadingEditions: seriesReadingEditions,
    seriesResourceEditions: seriesResourceEditions,
    readingEditionsWhileFiltering: readingEditionsWhileFiltering,
    seriesVolumesPerPage: seriesVolumesPerPage,
    seriesReadingRailSize: seriesReadingRailSize,
    seriesVolumeLayout: seriesVolumeLayout,
    seriesCinematicVolumeLayout: seriesCinematicVolumeLayout,
    seriesVolumeCaptionLayout: seriesVolumeCaptionLayout,
    alternateSeriesVolumeLayout: alternateSeriesVolumeLayout,
    seriesDescriptionPosition: seriesDescriptionPosition,
    seriesResourceOverviewPosition: seriesResourceOverviewPosition,
    sidebarCollapsed: sidebarCollapsed,
    sidebarIconsOnly: sidebarIconsOnly,
    sidebarShelvesExpanded: sidebarShelvesExpanded,
    showArtbookSection: showArtbookSection,
    showLightNovelSection: showLightNovelSection,
    readerControlsAutoHideSeconds: readerControlsAutoHideSeconds,
    continueOnLocalVolumeEndTurn: continueOnLocalVolumeEndTurn,
    noteGalleryLayout: noteGalleryLayout,
    noteGalleryGroupByWork: noteGalleryGroupByWork,
    noteGalleryCardWidth: noteGalleryCardWidth,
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
    seriesColumnOrder: singleBooks
        ? seriesColumnOrder
        : order ?? seriesColumnOrder,
    singleBookColumnOrder: singleBooks
        ? order ?? singleBookColumnOrder
        : singleBookColumnOrder,
    libraryPreviewWidth: libraryPreviewWidth,
    automaticCacheLimitMiB: automaticCacheLimitMiB,
    shortcuts: shortcuts,
  );

  factory AppPreferences.fromJson(
    Map<String, dynamic> json, {
    bool defaultLiquidGlass = false,
  }) => AppPreferences(
    seriesReadingEditions: _readSeriesReadingEditions(
      json['seriesReadingEditions'],
    ),
    seriesResourceEditions: _readResourceEditions(
      json['seriesResourceEditions'],
    ),
    readingEditionsWhileFiltering: _readResourceEditions(
      json['seriesResourceEditions'],
      reading: true,
    ),
    shortcuts: AppShortcut.fromJson(json['shortcuts']),
    language: AppLanguagePreference.parse(json['language']),
    theme:
        ThemeMode.values
            .where((value) => value.name == json['theme'])
            .firstOrNull ??
        ThemeMode.system,
    skin:
        CNSkin.values
            .where((value) => value.name == json['skin'])
            .firstOrNull ??
        CNSkin.classic,
    liquidGlass: switch (json['liquidGlass']) {
      final bool value => value,
      _ => defaultLiquidGlass,
    },
    liquidGlassBackground: json['liquidGlassBackground'] == true,
    volumeReadingStyle: json['volumeReadingStyle'] == 'tinted'
        ? VolumeReadingStyle.tinted
        : VolumeReadingStyle.buttons,
    shelfIcons: _readShelfIcons(json['shelfIcons']),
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
    communityTagLimit:
        CommunityTagLimit.values
            .where((value) => value.name == json['communityTagLimit'])
            .firstOrNull ??
        CommunityTagLimit.five,
    seriesRatingSource: json['seriesRatingSource'] == 'personal'
        ? SeriesRatingSource.personal
        : SeriesRatingSource.community,
    seriesReadingStatusSource: json['seriesReadingStatusSource'] == 'bangumi'
        ? SeriesReadingStatusSource.bangumi
        : SeriesReadingStatusSource.local,
    showPublicationStatusOnCovers:
        json['showPublicationStatusOnCovers'] != false,
    libraryListView: json['libraryListView'] == true,
    libraryCoverWidth: _readCoverWidth(json['libraryCoverWidth']),
    mediaLibraryCoverWidth: _readCoverWidth(
      json.containsKey('mediaLibraryCoverWidth')
          ? json['mediaLibraryCoverWidth']
          : json['libraryCoverWidth'],
    ),
    hiddenMediaLibraryCardFields: Set.unmodifiable({
      if (json['hiddenMediaLibraryCardFields'] case final List<Object?> names)
        for (final field in MediaLibraryCardField.values)
          if (names.contains(field.name)) field,
    }),
    homeLayout:
        HomeLayout.values
            .where((value) => value.name == json['homeLayout'])
            .firstOrNull ??
        HomeLayout.coverShelves,
    homeCoverWidth: _readCoverWidth(
      json['homeCoverWidth'] ?? json['libraryCoverWidth'],
    ),
    showHomeComicTitles: json['showHomeComicTitles'] != false,
    homeProgressStyle: json['homeProgressStyle'] == 'percentage'
        ? HomeProgressStyle.percentage
        : HomeProgressStyle.bar,
    seriesVolumeCountMode: json['seriesVolumeCountMode'] == 'largestEdition'
        ? SeriesVolumeCountMode.largestEdition
        : SeriesVolumeCountMode.allEditions,
    seriesVolumesPerPage: _readPageSize(json['seriesVolumesPerPage']),
    seriesReadingRailSize:
        SeriesReadingRailSize.values
            .where((value) => value.name == json['seriesReadingRailSize'])
            .firstOrNull ??
        SeriesReadingRailSize.followPageSize,
    seriesDetailStyle:
        SeriesDetailStyle.values
            .where((value) => value.name == json['seriesDetailStyle'])
            .firstOrNull ??
        SeriesDetailStyle.classic,
    seriesVolumeLayout:
        SeriesVolumeLayout.values
            .where((value) => value.name == json['seriesVolumeLayout'])
            .firstOrNull ??
        SeriesVolumeLayout.adaptive,
    seriesCinematicVolumeLayout: _readCinematicVolumeLayout(json),
    seriesVolumeCaptionLayout:
        SeriesVolumeCaptionLayout.values
            .where((value) => value.name == json['seriesVolumeCaptionLayout'])
            .firstOrNull ??
        SeriesVolumeCaptionLayout.aligned,
    alternateSeriesVolumeLayout:
        SeriesVolumeLayout.values
            .where((value) => value.name == json['alternateSeriesVolumeLayout'])
            .firstOrNull ??
        SeriesVolumeLayout.galleryMedium,
    seriesDescriptionPosition: _readInfoPosition(
      json['seriesDescriptionPosition'],
    ),
    seriesResourceOverviewPosition: _readInfoPosition(
      json['seriesResourceOverviewPosition'],
    ),
    sidebarCollapsed: json['sidebarCollapsed'] == true,
    sidebarIconsOnly: json['sidebarIconsOnly'] == true,
    sidebarShelvesExpanded: json['sidebarShelvesExpanded'] != false,
    showArtbookSection: json['showArtbookSection'] != false,
    showLightNovelSection: json['showLightNovelSection'] != false,
    readerControlsAutoHideSeconds: _readReaderControlsAutoHideSeconds(
      json['readerControlsAutoHideSeconds'],
    ),
    continueOnLocalVolumeEndTurn: json['continueOnLocalVolumeEndTurn'] != false,
    noteGalleryLayout:
        NoteGalleryLayout.values
            .where((value) => value.name == json['noteGalleryLayout'])
            .firstOrNull ??
        NoteGalleryLayout.grid,
    noteGalleryGroupByWork: switch (json['noteGalleryGroupByWork']) {
      final bool value => value,
      _ => json['noteGalleryLayout'] == 'series',
    },
    noteGalleryCardWidth: _readNoteCardWidth(json['noteGalleryCardWidth']),
    visibleSeriesColumns: _readVisibleColumns(json['visibleSeriesColumns']),
    visibleSingleBookColumns: _readVisibleColumns(
      json['visibleSingleBookColumns'],
    ),
    seriesColumnStyles: _readColumnStyles(json['seriesColumnStyles']),
    singleBookColumnStyles: _readColumnStyles(json['singleBookColumnStyles']),
    seriesColumnWidths: _readColumnWidths(json['seriesColumnWidths']),
    singleBookColumnWidths: _readColumnWidths(json['singleBookColumnWidths']),
    seriesColumnOrder: _readColumnOrder(json['seriesColumnOrder']),
    singleBookColumnOrder: _readColumnOrder(json['singleBookColumnOrder']),
    libraryPreviewWidth: _readPreviewWidth(json['libraryPreviewWidth']),
    automaticCacheLimitMiB: switch (json['automaticCacheLimitMiB']) {
      final int limit when limit >= 0 => limit,
      _ => 0,
    },
  );

  static double _readCoverWidth(Object? value) =>
      value is num && libraryCoverWidths.contains(value.toDouble())
      ? value.toDouble()
      : 160;

  static int _readPageSize(Object? value) =>
      value is int && seriesPageSizes.contains(value) ? value : 10;

  static double _readNoteCardWidth(Object? value) =>
      value is num && noteGalleryCardWidths.contains(value.toDouble())
      ? value.toDouble()
      : 280;

  static SeriesInfoPosition _readInfoPosition(Object? value) =>
      SeriesInfoPosition.values
          .where((item) => item.name == value)
          .firstOrNull ??
      SeriesInfoPosition.aboveVolumes;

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

  static List<String> _readColumnOrder(Object? value) => value is List
      ? List.unmodifiable(
          value.whereType<String>().where((id) => id.isNotEmpty).toSet(),
        )
      : const [];

  static double _readPreviewWidth(Object? value) =>
      value is num && value.isFinite && value > 0
      ? value.clamp(160.0, 400.0).toDouble()
      : 0;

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

  static Map<String, ShelfGlyph> _readShelfIcons(Object? value) {
    if (value is! Map) return const {};
    return Map.unmodifiable({
      for (final entry in value.entries)
        if (entry.key is String)
          for (final icon in ShelfGlyph.values)
            if (icon != ShelfGlyph.list && icon.name == entry.value)
              entry.key as String: icon,
    });
  }

  static int _readReaderControlsAutoHideSeconds(Object? value) =>
      value is int && readerControlsAutoHideChoices.contains(value)
      ? value
      : defaultReaderControlsAutoHideSeconds;

  static SeriesVolumeLayout _readCinematicVolumeLayout(
    Map<String, dynamic> json,
  ) {
    // Earlier cinematic details shared the classic layout's gallery size.
    final value = json.containsKey('seriesCinematicVolumeLayout')
        ? json['seriesCinematicVolumeLayout']
        : json['seriesVolumeLayout'];
    return SeriesVolumeLayout.values
            .where(
              (layout) =>
                  layout.galleryCoverWidth != null && layout.name == value,
            )
            .firstOrNull ??
        SeriesVolumeLayout.galleryLarge;
  }

  static bool _validReadingEditionKey(Object? value) {
    if (value is! String || value.length > 4096) return false;
    try {
      final labels = jsonDecode(value);
      return labels is List &&
          labels.length <= 32 &&
          labels.every(
            (label) =>
                label is String &&
                label.trim().isNotEmpty &&
                label.length <= 512 &&
                !RegExp(r'[\x00-\x1f\x7f]').hasMatch(label),
          ) &&
          jsonEncode(labels) == value;
    } on FormatException {
      return false;
    }
  }

  static Map<String, String> _readSeriesReadingEditions(Object? value) =>
      Map.unmodifiable({
        if (value is Map)
          for (final entry in value.entries)
            if (entry.key is String &&
                (entry.key as String).isNotEmpty &&
                (entry.key as String).length <= 256 &&
                _validReadingEditionKey(entry.value))
              entry.key as String: entry.value as String,
      });

  static Map<SeriesEditionScope, SeriesEditionFilter> _readResourceEditions(
    Object? data, {
    bool reading = false,
  }) {
    final result = <SeriesEditionScope, SeriesEditionFilter>{};
    if (data is List) {
      for (final item in data) {
        if (item is! Map) continue;
        final id = item['seriesId'];
        final media = item['media'];
        if (id is! String ||
            id.isEmpty ||
            (media != null && media is! String)) {
          continue;
        }
        final filter = SeriesEditionFilter.fromJson(
          item[reading ? 'readingEdition' : 'filter'],
        );
        if (filter != null && (!reading || filter.selectsEdition)) {
          result[(seriesId: id, media: media as String?)] = filter;
        }
      }
    }
    return Map.unmodifiable(result);
  }

  Map<String, Object> toJson() => {
    'language': language.name,
    'theme': theme.name,
    if (shortcuts.isNotEmpty)
      'shortcuts': shortcuts.map(
        (action, value) => MapEntry(action.name, value),
      ),
    'skin': skin.name,
    'liquidGlass': liquidGlass,
    'liquidGlassBackground': liquidGlassBackground,
    'volumeReadingStyle': volumeReadingStyle.name,
    if (shelfIcons.isNotEmpty)
      'shelfIcons': shelfIcons.map((id, icon) => MapEntry(id, icon.name)),
    'startupPage': startupPage.name,
    'communityTagVisibility': communityTagVisibility.name,
    'communityTagLimit': communityTagLimit.name,
    'seriesRatingSource': seriesRatingSource.name,
    'seriesReadingStatusSource': seriesReadingStatusSource.name,
    'showPublicationStatusOnCovers': showPublicationStatusOnCovers,
    'libraryListView': libraryListView,
    'libraryCoverWidth': libraryCoverWidth,
    'mediaLibraryCoverWidth': mediaLibraryCoverWidth,
    if (hiddenMediaLibraryCardFields.isNotEmpty)
      'hiddenMediaLibraryCardFields': [
        for (final field in MediaLibraryCardField.values)
          if (hiddenMediaLibraryCardFields.contains(field)) field.name,
      ],
    'homeLayout': homeLayout.name,
    'homeCoverWidth': homeCoverWidth,
    'showHomeComicTitles': showHomeComicTitles,
    'homeProgressStyle': homeProgressStyle.name,
    'seriesVolumeCountMode': seriesVolumeCountMode.name,
    'seriesDetailStyle': seriesDetailStyle.name,
    if (seriesReadingEditions.isNotEmpty)
      'seriesReadingEditions': seriesReadingEditions,
    if (seriesResourceEditions.isNotEmpty)
      'seriesResourceEditions': [
        for (final entry in seriesResourceEditions.entries)
          {
            'seriesId': entry.key.seriesId,
            if (entry.key.media != null) 'media': entry.key.media,
            'filter': entry.value.toJson(),
            if (readingEditionsWhileFiltering[entry.key] case final choice?)
              'readingEdition': choice.toJson(),
          },
      ],
    'seriesVolumesPerPage': seriesVolumesPerPage,
    'seriesReadingRailSize': seriesReadingRailSize.name,
    'seriesVolumeLayout': seriesVolumeLayout.name,
    'seriesCinematicVolumeLayout': seriesCinematicVolumeLayout.name,
    'seriesVolumeCaptionLayout': seriesVolumeCaptionLayout.name,
    'alternateSeriesVolumeLayout': alternateSeriesVolumeLayout.name,
    'seriesDescriptionPosition': seriesDescriptionPosition.name,
    'seriesResourceOverviewPosition': seriesResourceOverviewPosition.name,
    'sidebarCollapsed': sidebarCollapsed,
    'sidebarIconsOnly': sidebarIconsOnly,
    'sidebarShelvesExpanded': sidebarShelvesExpanded,
    'showArtbookSection': showArtbookSection,
    'showLightNovelSection': showLightNovelSection,
    'readerControlsAutoHideSeconds': readerControlsAutoHideSeconds,
    'continueOnLocalVolumeEndTurn': continueOnLocalVolumeEndTurn,
    'noteGalleryLayout': noteGalleryLayout.name,
    'noteGalleryGroupByWork': noteGalleryGroupByWork,
    'noteGalleryCardWidth': noteGalleryCardWidth,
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
    if (seriesColumnOrder.isNotEmpty) 'seriesColumnOrder': seriesColumnOrder,
    if (singleBookColumnOrder.isNotEmpty)
      'singleBookColumnOrder': singleBookColumnOrder,
    if (libraryPreviewWidth > 0) 'libraryPreviewWidth': libraryPreviewWidth,
    if (automaticCacheLimitMiB > 0)
      'automaticCacheLimitMiB': automaticCacheLimitMiB,
  };
}

/// App presentation preferences, independent of credentials and reading data.
/// Persistence completes before the new value becomes visible to listeners.
class AppPreferencesStore extends ChangeNotifier {
  AppPreferencesStore({this.file, bool defaultLiquidGlass = false})
    : _value = AppPreferences(liquidGlass: defaultLiquidGlass) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        _value = AppPreferences.fromJson(
          json,
          defaultLiquidGlass: defaultLiquidGlass,
        );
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
  AppPreferences _value;
  AppPreferences get value => _value;

  void applySettings(AppPreferences value) => _save(value);

  void setShortcut(AppShortcut action, Object? value) => _save(
    _value.copyWith(
      shortcuts: AppShortcut.change(_value.shortcuts, action, value),
    ),
  );

  void setLanguage(AppLanguagePreference value) =>
      _save(_value.copyWith(language: value));
  void setTheme(ThemeMode value) => _save(_value.copyWith(theme: value));
  void setSkin(CNSkin value) => _save(_value.copyWith(skin: value));
  void setLiquidGlass(bool value) => _save(_value.copyWith(liquidGlass: value));
  void setLiquidGlassBackground(bool value) =>
      _save(_value.copyWith(liquidGlassBackground: value));
  void setVolumeReadingStyle(VolumeReadingStyle value) =>
      _save(_value.copyWith(volumeReadingStyle: value));
  void setShelfIcon(String id, ShelfGlyph value) {
    final icons = {..._value.shelfIcons};
    if (value == ShelfGlyph.list) {
      icons.remove(id);
    } else {
      icons[id] = value;
    }
    _save(_value.copyWith(shelfIcons: Map.unmodifiable(icons)));
  }

  void setStartupPage(AppStartupPage value) =>
      _save(_value.copyWith(startupPage: value));
  void setCommunityTagVisibility(CommunityTagVisibility value) =>
      _save(_value.copyWith(communityTagVisibility: value));
  void setCommunityTagLimit(CommunityTagLimit value) =>
      _save(_value.copyWith(communityTagLimit: value));
  void setSeriesRatingSource(SeriesRatingSource value) =>
      _save(_value.copyWith(seriesRatingSource: value));
  void setSeriesReadingStatusSource(SeriesReadingStatusSource value) =>
      _save(_value.copyWith(seriesReadingStatusSource: value));
  void setShowPublicationStatusOnCovers(bool value) =>
      _save(_value.copyWith(showPublicationStatusOnCovers: value));
  void setLibraryListView(bool value) =>
      _save(_value.copyWith(libraryListView: value));
  void setHomeLayout(HomeLayout value) =>
      _save(_value.copyWith(homeLayout: value));
  void setShowHomeComicTitles(bool value) =>
      _save(_value.copyWith(showHomeComicTitles: value));
  void setHomeProgressStyle(HomeProgressStyle value) =>
      _save(_value.copyWith(homeProgressStyle: value));
  void setHomeCoverWidth(double value) => _save(
    _value.copyWith(homeCoverWidth: AppPreferences._readCoverWidth(value)),
  );
  void setLibraryCoverWidth(double value) => _save(
    _value.copyWith(libraryCoverWidth: AppPreferences._readCoverWidth(value)),
  );
  void setMediaLibraryCoverWidth(double value) => _save(
    _value.copyWith(
      mediaLibraryCoverWidth: AppPreferences._readCoverWidth(value),
    ),
  );
  void toggleMediaLibraryCardField(MediaLibraryCardField field) {
    final hidden = {..._value.hiddenMediaLibraryCardFields};
    if (!hidden.remove(field)) hidden.add(field);
    _save(
      _value.copyWith(hiddenMediaLibraryCardFields: Set.unmodifiable(hidden)),
    );
  }

  void setSeriesVolumeCountMode(SeriesVolumeCountMode value) =>
      _save(_value.copyWith(seriesVolumeCountMode: value));
  void setSeriesDetailStyle(SeriesDetailStyle value) =>
      _save(_value.copyWith(seriesDetailStyle: value));

  void setSeriesReadingEdition(String seriesId, String? editionKey) {
    if (seriesId.isEmpty ||
        seriesId.length > 256 ||
        (editionKey != null &&
            !AppPreferences._validReadingEditionKey(editionKey))) {
      throw ArgumentError('Invalid reading edition preference');
    }
    final next = {..._value.seriesReadingEditions}..remove(seriesId);
    if (editionKey != null) next[seriesId] = editionKey;
    _save(_value.copyWith(seriesReadingEditions: Map.unmodifiable(next)));
  }

  void setSeriesResourceEdition(
    SeriesEditionScope scope,
    SeriesEditionFilter filter,
  ) {
    if (_value.seriesResourceEditions[scope] == filter) return;
    final previous = _value.readingEditionFor(scope);
    final retained = {..._value.readingEditionsWhileFiltering}..remove(scope);
    if (!filter.selectsEdition && previous != null) retained[scope] = previous;
    _save(
      _value.copyWith(
        readingEditionsWhileFiltering: Map.unmodifiable(retained),
        seriesResourceEditions: Map.unmodifiable({
          ..._value.seriesResourceEditions,
          scope: filter,
        }),
      ),
    );
  }

  void resetResourceReadingEdition(SeriesEditionScope scope) {
    final resource = {..._value.seriesResourceEditions};
    if (resource[scope]?.selectsEdition == true) resource.remove(scope);
    _save(
      _value.copyWith(
        seriesResourceEditions: Map.unmodifiable(resource),
        readingEditionsWhileFiltering: Map.unmodifiable(
          {..._value.readingEditionsWhileFiltering}..remove(scope),
        ),
        seriesReadingEditions: scope.media == null
            ? Map.unmodifiable(
                {..._value.seriesReadingEditions}..remove(scope.seriesId),
              )
            : _value.seriesReadingEditions,
      ),
    );
  }

  void setSeriesCinematicVolumeLayout(SeriesVolumeLayout value) =>
      _save(_value.copyWith(seriesCinematicVolumeLayout: value));
  void setSeriesVolumeCaptionLayout(SeriesVolumeCaptionLayout value) =>
      _save(_value.copyWith(seriesVolumeCaptionLayout: value));
  void setSeriesVolumesPerPage(int value) => _save(
    _value.copyWith(seriesVolumesPerPage: AppPreferences._readPageSize(value)),
  );
  void setSeriesReadingRailSize(SeriesReadingRailSize value) =>
      _save(_value.copyWith(seriesReadingRailSize: value));
  void setSeriesVolumeLayout(SeriesVolumeLayout value) {
    final current = _value.seriesVolumeLayout;
    final switchingView =
        (current.galleryCoverWidth == null) !=
        (value.galleryCoverWidth == null);
    _save(
      _value.copyWith(
        seriesVolumeLayout: value,
        alternateSeriesVolumeLayout: switchingView ? current : null,
      ),
    );
  }

  void toggleSeriesVolumeView() {
    final current = _value.seriesVolumeLayout;
    final alternate = _value.alternateSeriesVolumeLayout;
    final gallery = current.galleryCoverWidth != null;
    final isOtherView = gallery != (alternate.galleryCoverWidth != null);
    setSeriesVolumeLayout(
      isOtherView
          ? alternate
          : gallery
          ? SeriesVolumeLayout.adaptive
          : SeriesVolumeLayout.galleryMedium,
    );
  }

  void setSeriesDescriptionPosition(SeriesInfoPosition value) =>
      _save(_value.copyWith(seriesDescriptionPosition: value));
  void setSeriesResourceOverviewPosition(SeriesInfoPosition value) =>
      _save(_value.copyWith(seriesResourceOverviewPosition: value));
  void setSidebarCollapsed(bool value) =>
      _save(_value.copyWith(sidebarCollapsed: value));
  void setSidebarIconsOnly(bool value) =>
      _save(_value.copyWith(sidebarIconsOnly: value));
  void setSidebarShelvesExpanded(bool value) =>
      _save(_value.copyWith(sidebarShelvesExpanded: value));

  void setShowArtbookSection(bool value) =>
      _save(_value.copyWith(showArtbookSection: value));

  void setShowLightNovelSection(bool value) =>
      _save(_value.copyWith(showLightNovelSection: value));
  void setReaderControlsAutoHideSeconds(int value) => _save(
    _value.copyWith(
      readerControlsAutoHideSeconds:
          AppPreferences._readReaderControlsAutoHideSeconds(value),
    ),
  );
  void setContinueOnLocalVolumeEndTurn(bool value) =>
      _save(_value.copyWith(continueOnLocalVolumeEndTurn: value));
  void setNoteGalleryLayout(NoteGalleryLayout value) =>
      _save(_value.copyWith(noteGalleryLayout: value));
  void setNoteGalleryGroupByWork(bool value) =>
      _save(_value.copyWith(noteGalleryGroupByWork: value));
  void setNoteGalleryCardWidth(double value) => _save(
    _value.copyWith(
      noteGalleryCardWidth: AppPreferences._readNoteCardWidth(value),
    ),
  );
  void setVisibleLibraryColumns({
    required bool singleBooks,
    required Set<String>? columns,
    Map<String, LibraryColumnStyle>? styles,
    List<String>? order,
  }) => _save(
    _value._withLibraryColumns(
      singleBooks,
      columns == null ? null : Set.unmodifiable(columns),
      styles == null ? null : AppPreferences._normalizeColumnStyles(styles),
      order == null ? null : AppPreferences._readColumnOrder(order),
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

  void setLibraryPreviewWidth(double width) => _save(
    _value.copyWith(
      libraryPreviewWidth: AppPreferences._readPreviewWidth(width),
    ),
  );

  void setAutomaticCacheLimitMiB(int value) {
    RangeError.checkNotNegative(value, 'value');
    _save(_value.copyWith(automaticCacheLimitMiB: value));
  }

  void _save(AppPreferences next) {
    if (next.language == _value.language &&
        next.theme == _value.theme &&
        next.skin == _value.skin &&
        next.liquidGlass == _value.liquidGlass &&
        next.liquidGlassBackground == _value.liquidGlassBackground &&
        next.volumeReadingStyle == _value.volumeReadingStyle &&
        mapEquals(next.shelfIcons, _value.shelfIcons) &&
        next.startupPage == _value.startupPage &&
        next.communityTagVisibility == _value.communityTagVisibility &&
        next.communityTagLimit == _value.communityTagLimit &&
        next.seriesRatingSource == _value.seriesRatingSource &&
        next.seriesReadingStatusSource == _value.seriesReadingStatusSource &&
        next.showPublicationStatusOnCovers ==
            _value.showPublicationStatusOnCovers &&
        next.libraryListView == _value.libraryListView &&
        next.libraryCoverWidth == _value.libraryCoverWidth &&
        next.mediaLibraryCoverWidth == _value.mediaLibraryCoverWidth &&
        setEquals(
          next.hiddenMediaLibraryCardFields,
          _value.hiddenMediaLibraryCardFields,
        ) &&
        next.homeLayout == _value.homeLayout &&
        next.homeCoverWidth == _value.homeCoverWidth &&
        next.showHomeComicTitles == _value.showHomeComicTitles &&
        next.homeProgressStyle == _value.homeProgressStyle &&
        next.seriesVolumeCountMode == _value.seriesVolumeCountMode &&
        next.seriesVolumesPerPage == _value.seriesVolumesPerPage &&
        next.seriesReadingRailSize == _value.seriesReadingRailSize &&
        next.seriesDetailStyle == _value.seriesDetailStyle &&
        mapEquals(next.seriesReadingEditions, _value.seriesReadingEditions) &&
        mapEquals(next.seriesResourceEditions, _value.seriesResourceEditions) &&
        mapEquals(
          next.readingEditionsWhileFiltering,
          _value.readingEditionsWhileFiltering,
        ) &&
        next.seriesVolumeLayout == _value.seriesVolumeLayout &&
        next.seriesCinematicVolumeLayout ==
            _value.seriesCinematicVolumeLayout &&
        next.seriesVolumeCaptionLayout == _value.seriesVolumeCaptionLayout &&
        next.alternateSeriesVolumeLayout ==
            _value.alternateSeriesVolumeLayout &&
        next.seriesDescriptionPosition == _value.seriesDescriptionPosition &&
        next.seriesResourceOverviewPosition ==
            _value.seriesResourceOverviewPosition &&
        next.sidebarCollapsed == _value.sidebarCollapsed &&
        next.sidebarIconsOnly == _value.sidebarIconsOnly &&
        next.sidebarShelvesExpanded == _value.sidebarShelvesExpanded &&
        next.showArtbookSection == _value.showArtbookSection &&
        next.showLightNovelSection == _value.showLightNovelSection &&
        next.readerControlsAutoHideSeconds ==
            _value.readerControlsAutoHideSeconds &&
        next.continueOnLocalVolumeEndTurn ==
            _value.continueOnLocalVolumeEndTurn &&
        next.noteGalleryLayout == _value.noteGalleryLayout &&
        next.noteGalleryGroupByWork == _value.noteGalleryGroupByWork &&
        next.noteGalleryCardWidth == _value.noteGalleryCardWidth &&
        setEquals(next.visibleSeriesColumns, _value.visibleSeriesColumns) &&
        setEquals(
          next.visibleSingleBookColumns,
          _value.visibleSingleBookColumns,
        ) &&
        mapEquals(next.seriesColumnStyles, _value.seriesColumnStyles) &&
        mapEquals(next.singleBookColumnStyles, _value.singleBookColumnStyles) &&
        mapEquals(next.seriesColumnWidths, _value.seriesColumnWidths) &&
        mapEquals(next.singleBookColumnWidths, _value.singleBookColumnWidths) &&
        listEquals(next.seriesColumnOrder, _value.seriesColumnOrder) &&
        listEquals(next.singleBookColumnOrder, _value.singleBookColumnOrder) &&
        next.libraryPreviewWidth == _value.libraryPreviewWidth &&
        next.automaticCacheLimitMiB == _value.automaticCacheLimitMiB &&
        mapEquals(next.shortcuts, _value.shortcuts)) {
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
        try {
          if (temporary.existsSync()) temporary.deleteSync();
        } on FileSystemException {
          // Best-effort temporary cleanup.
        }
      }
    }
    _value = next;
    notifyListeners();
  }
}
