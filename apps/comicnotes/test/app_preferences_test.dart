import 'dart:io';

import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('library section visibility defaults on and persists independently', () {
    final directory = Directory.systemTemp.createTempSync('library-sections-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/app-preferences.json')
      ..writeAsStringSync('{"theme":"dark"}');
    final preferences = AppPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    expect(preferences.value.showArtbookSection, isTrue);
    expect(preferences.value.showLightNovelSection, isTrue);
    expect(preferences.value.continueOnLocalVolumeEndTurn, isTrue);

    preferences.setShowArtbookSection(false);
    expect(preferences.value.showArtbookSection, isFalse);
    expect(preferences.value.showLightNovelSection, isTrue);
    preferences.setShowLightNovelSection(false);
    preferences.setVisibleLibraryColumns(singleBooks: false, columns: {});
    final hidden = AppPreferencesStore(file: file);
    addTearDown(hidden.dispose);
    expect(hidden.value.showArtbookSection, isFalse);
    expect(hidden.value.showLightNovelSection, isFalse);

    hidden.setShowArtbookSection(true);
    final restored = AppPreferencesStore(file: file);
    addTearDown(restored.dispose);
    expect(restored.value.showArtbookSection, isTrue);
    expect(restored.value.showLightNovelSection, isFalse);
  });

  test('app presentation preferences survive restart', () {
    final directory = Directory.systemTemp.createTempSync('app-preferences-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/app-preferences.json');
    final preferences = AppPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    preferences.setLiquidGlass(true);
    expect(preferences.value.liquidGlassBackground, isFalse);
    preferences.setLiquidGlassBackground(true);
    preferences.setCommunityTagLimit(CommunityTagLimit.twenty);
    preferences.setSeriesReadingStatusSource(SeriesReadingStatusSource.bangumi);
    preferences.setShowPublicationStatusOnCovers(false);
    preferences.setLibraryListView(true);
    preferences.setLibraryCoverWidth(240);
    preferences.setMediaLibraryCoverWidth(128);
    expect(preferences.value.hiddenMediaLibraryCardFields, isEmpty);
    preferences.toggleMediaLibraryCardField(MediaLibraryCardField.year);
    preferences.toggleMediaLibraryCardField(MediaLibraryCardField.rating);
    preferences.toggleMediaLibraryCardField(
      MediaLibraryCardField.wantToReadBookmark,
    );
    preferences.toggleMediaLibraryCardField(MediaLibraryCardField.year);
    preferences.setHomeLayout(HomeLayout.readingFocus);
    preferences.setSeriesDetailStyle(SeriesDetailStyle.cinematic);
    preferences.setSeriesVolumesPerPage(50);
    preferences.setSeriesReadingRailSize(SeriesReadingRailSize.twenty);
    preferences.setSeriesVolumeLayout(SeriesVolumeLayout.comfortable);
    preferences.setSeriesCinematicVolumeLayout(SeriesVolumeLayout.gallerySmall);
    preferences.setSeriesVolumeCaptionLayout(
      SeriesVolumeCaptionLayout.adaptive,
    );
    preferences.setSeriesDescriptionPosition(SeriesInfoPosition.belowVolumes);
    preferences.setSeriesResourceOverviewPosition(SeriesInfoPosition.hidden);
    preferences.setSidebarCollapsed(true);
    preferences.setSidebarIconsOnly(true);
    preferences.setSidebarShelvesExpanded(false);
    preferences.setReaderControlsAutoHideSeconds(10);
    preferences.setContinueOnLocalVolumeEndTurn(false);
    preferences.setNoteGalleryLayout(NoteGalleryLayout.masonry);
    preferences.setNoteGalleryCardWidth(220);
    preferences.setAutomaticCacheLimitMiB(2048);
    final widths = {'title': 280.0, 'author': 124.5};
    preferences.setLibraryColumnWidths(singleBooks: false, widths: widths);
    preferences.setLibraryColumnWidths(
      singleBooks: true,
      widths: {'title': 190},
    );
    preferences.setLibraryPreviewWidth(285);
    final columns = {'author', 'progress'};
    final styles = <String, LibraryColumnStyle>{
      'author': (title: ' 漫画家 ', template: '  '),
      'progress': (title: null, template: '  已读 {值}  '),
      'tags': (title: ' ', template: ''),
    };
    preferences.setVisibleLibraryColumns(
      singleBooks: false,
      columns: columns,
      styles: styles,
      order: ['progress', 'author'],
    );
    preferences.setVisibleLibraryColumns(
      singleBooks: true,
      columns: {},
      styles: {'title': (title: '卷名', template: null)},
      order: ['file', 'progress'],
    );
    columns.clear();
    styles.clear();
    widths.clear();
    preferences.setTheme(ThemeMode.dark);
    preferences.setStartupPage(AppStartupPage.lastRead);
    preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysHide);
    final reopened = AppPreferencesStore(file: file);
    addTearDown(reopened.dispose);
    expect(reopened.value.theme, ThemeMode.dark);
    expect(reopened.value.liquidGlass, isTrue);
    expect(reopened.value.liquidGlassBackground, isTrue);
    expect(reopened.value.startupPage, AppStartupPage.lastRead);
    expect(reopened.value.showPublicationStatusOnCovers, isFalse);
    expect(reopened.value.libraryListView, isTrue);
    expect(reopened.value.libraryCoverWidth, 240);
    expect(reopened.value.mediaLibraryCoverWidth, 128);
    expect(reopened.value.hiddenMediaLibraryCardFields, {
      MediaLibraryCardField.rating,
      MediaLibraryCardField.wantToReadBookmark,
    });
    expect(reopened.value.homeLayout, HomeLayout.readingFocus);
    expect(reopened.value.seriesDetailStyle, SeriesDetailStyle.cinematic);
    expect(reopened.value.seriesVolumesPerPage, 50);
    expect(reopened.value.seriesReadingRailSize, SeriesReadingRailSize.twenty);
    expect(reopened.value.seriesVolumeLayout, SeriesVolumeLayout.comfortable);
    expect(
      reopened.value.seriesCinematicVolumeLayout,
      SeriesVolumeLayout.gallerySmall,
    );
    expect(
      reopened.value.seriesVolumeCaptionLayout,
      SeriesVolumeCaptionLayout.adaptive,
    );
    expect(reopened.value.noteGalleryLayout, NoteGalleryLayout.masonry);
    expect(reopened.value.noteGalleryCardWidth, 220);
    expect(reopened.value.automaticCacheLimitMiB, 2048);
    expect(
      reopened.value.seriesDescriptionPosition,
      SeriesInfoPosition.belowVolumes,
    );
    expect(
      reopened.value.seriesResourceOverviewPosition,
      SeriesInfoPosition.hidden,
    );
    expect(reopened.value.sidebarCollapsed, isTrue);
    expect(reopened.value.sidebarIconsOnly, isTrue);
    expect(reopened.value.sidebarShelvesExpanded, isFalse);
    expect(reopened.value.readerControlsAutoHideSeconds, 10);
    expect(reopened.value.continueOnLocalVolumeEndTurn, isFalse);
    expect(
      reopened.value.seriesReadingStatusSource,
      SeriesReadingStatusSource.bangumi,
    );
    expect(
      reopened.value.communityTagVisibility,
      CommunityTagVisibility.alwaysHide,
    );
    expect(reopened.value.communityTagLimit, CommunityTagLimit.twenty);
    expect(reopened.value.visibleSeriesColumns, {'author', 'progress'});
    expect(reopened.value.visibleSingleBookColumns, isEmpty);
    expect(reopened.value.seriesColumnOrder, ['progress', 'author']);
    expect(reopened.value.singleBookColumnOrder, ['file', 'progress']);
    expect(reopened.value.libraryPreviewWidth, 285);
    expect(reopened.value.seriesColumnWidths, {'title': 280, 'author': 124.5});
    expect(reopened.value.singleBookColumnWidths, {'title': 190});
    expect(reopened.value.seriesColumnStyles, {
      'author': (title: '漫画家', template: null),
      'progress': (title: null, template: '已读 {值}'),
    });
    expect(reopened.value.singleBookColumnStyles, {
      'title': (title: '卷名', template: null),
    });

    reopened.setVisibleLibraryColumns(singleBooks: true, columns: null);
    var notifications = 0;
    reopened.addListener(() => notifications++);
    reopened.setVisibleLibraryColumns(
      singleBooks: true,
      columns: null,
      styles: {'title': (title: ' 卷名 ', template: '')},
    );
    expect(notifications, 0);
    final reset = AppPreferencesStore(file: file);
    addTearDown(reset.dispose);
    expect(reset.value.visibleSeriesColumns, {'author', 'progress'});
    expect(reset.value.visibleSingleBookColumns, isNull);
    expect(reset.value.communityTagLimit, CommunityTagLimit.twenty);
    expect(reset.value.showPublicationStatusOnCovers, isFalse);
    expect(reset.value.libraryListView, isTrue);
    expect(reset.value.libraryCoverWidth, 240);
    expect(reset.value.mediaLibraryCoverWidth, 128);
    expect(reset.value.homeLayout, HomeLayout.readingFocus);
    expect(reset.value.seriesDetailStyle, SeriesDetailStyle.cinematic);
    expect(reset.value.seriesVolumesPerPage, 50);
    expect(reset.value.seriesReadingRailSize, SeriesReadingRailSize.twenty);
    expect(reset.value.seriesVolumeLayout, SeriesVolumeLayout.comfortable);
    expect(
      reset.value.seriesCinematicVolumeLayout,
      SeriesVolumeLayout.gallerySmall,
    );
    expect(
      reset.value.seriesVolumeCaptionLayout,
      SeriesVolumeCaptionLayout.adaptive,
    );
    expect(reset.value.noteGalleryLayout, NoteGalleryLayout.masonry);
    expect(reset.value.noteGalleryCardWidth, 220);
    expect(
      reset.value.seriesDescriptionPosition,
      SeriesInfoPosition.belowVolumes,
    );
    expect(
      reset.value.seriesResourceOverviewPosition,
      SeriesInfoPosition.hidden,
    );
    expect(reset.value.seriesColumnWidths, reopened.value.seriesColumnWidths);
    expect(
      reset.value.singleBookColumnWidths,
      reopened.value.singleBookColumnWidths,
    );
    expect(
      reset.value.singleBookColumnStyles,
      reopened.value.singleBookColumnStyles,
    );
  });

  test('invalid and unfamiliar app preferences use safe defaults', () {
    final directory = Directory.systemTemp.createTempSync('app-preferences-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/app-preferences.json');
    for (final text in [
      '{',
      '[]',
      '{"theme":"unknown","startupPage":"unknown"}',
      '{"homeLayout":"future-layout"}',
      '{"mediaLibraryCoverWidth":-1}',
      '{"mediaLibraryCoverWidth":"200"}',
      '{"seriesDetailStyle":"future-style"}',
      '{"seriesDetailStyle":false}',
      '{"seriesCinematicVolumeLayout":"future-layout"}',
      '{"seriesCinematicVolumeLayout":"compact"}',
      '{"seriesCinematicVolumeLayout":false}',
      '{"seriesReadingRailSize":"future-size"}',
      '{"seriesReadingRailSize":20}',
      '{"liquidGlass":"true","liquidGlassBackground":"true"}',
      '{"libraryListView":"true"}',
      '{"sidebarIconsOnly":"true","readerControlsAutoHideSeconds":0}',
      '{"sidebarShelvesExpanded":"false"}',
      '{"seriesReadingStatusSource":"unknown"}',
      '{"communityTagLimit":"unknown"}',
      '{"noteGalleryLayout":"unknown","noteGalleryCardWidth":-1}',
      '{"noteGalleryLayout":null,"noteGalleryCardWidth":"220"}',
      '{"visibleSeriesColumns":false,"visibleSingleBookColumns":[1]}',
      '{"libraryCoverWidth":-1,"seriesVolumesPerPage":0,"seriesVolumeLayout":"new-layout","seriesDescriptionPosition":false,"seriesResourceOverviewPosition":null}',
    ]) {
      file.writeAsStringSync(text);
      final preferences = AppPreferencesStore(file: file);
      expect(preferences.value.theme, ThemeMode.system);
      expect(preferences.value.liquidGlass, isFalse);
      expect(preferences.value.liquidGlassBackground, isFalse);
      expect(preferences.value.startupPage, AppStartupPage.home);
      expect(preferences.value.showPublicationStatusOnCovers, isTrue);
      expect(preferences.value.libraryListView, isFalse);
      expect(preferences.value.libraryCoverWidth, 160);
      expect(preferences.value.mediaLibraryCoverWidth, 160);
      expect(preferences.value.homeLayout, HomeLayout.coverShelves);
      expect(preferences.value.seriesDetailStyle, SeriesDetailStyle.classic);
      expect(preferences.value.seriesVolumesPerPage, 10);
      expect(
        preferences.value.seriesReadingRailSize,
        SeriesReadingRailSize.followPageSize,
      );
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.adaptive);
      expect(
        preferences.value.seriesCinematicVolumeLayout,
        SeriesVolumeLayout.galleryLarge,
      );
      expect(preferences.value.noteGalleryLayout, NoteGalleryLayout.grid);
      expect(preferences.value.noteGalleryCardWidth, 280);
      expect(
        preferences.value.seriesDescriptionPosition,
        SeriesInfoPosition.aboveVolumes,
      );
      expect(
        preferences.value.seriesResourceOverviewPosition,
        SeriesInfoPosition.aboveVolumes,
      );
      expect(preferences.value.sidebarCollapsed, isFalse);
      expect(preferences.value.sidebarIconsOnly, isFalse);
      expect(preferences.value.sidebarShelvesExpanded, isTrue);
      expect(preferences.value.readerControlsAutoHideSeconds, 3);
      expect(
        preferences.value.seriesReadingStatusSource,
        SeriesReadingStatusSource.local,
      );
      expect(
        preferences.value.communityTagVisibility,
        CommunityTagVisibility.automatic,
      );
      expect(preferences.value.communityTagLimit, CommunityTagLimit.five);
      expect(preferences.value.visibleSeriesColumns, isNull);
      expect(preferences.value.visibleSingleBookColumns, isNull);
      expect(preferences.value.seriesColumnStyles, isEmpty);
      expect(preferences.value.singleBookColumnStyles, isEmpty);
      expect(preferences.value.seriesColumnWidths, isEmpty);
      expect(preferences.value.singleBookColumnWidths, isEmpty);
      preferences.dispose();
    }
    file.writeAsStringSync(
      '{"seriesColumnStyles":{"author":{"title":" 漫画家 ","template":1},"tags":false},"singleBookColumnStyles":[]}',
    );
    final partial = AppPreferencesStore(file: file);
    addTearDown(partial.dispose);
    expect(partial.value.seriesColumnStyles, {
      'author': (title: '漫画家', template: null),
    });
    expect(partial.value.singleBookColumnStyles, isEmpty);
    final widths = AppPreferences.fromJson({
      'seriesColumnWidths': {'title': 210, 'author': -1, 'tags': '300'},
      'singleBookColumnWidths': ['title', 210],
    });
    expect(widths.seriesColumnWidths, {'title': 210});
    expect(widths.singleBookColumnWidths, isEmpty);
  });

  test(
    'media cover width migrates once and remains independent of the original library',
    () {
      expect(const AppPreferences().mediaLibraryCoverWidth, 160);
      expect(
        AppPreferences.fromJson({
          'libraryCoverWidth': 200,
        }).hiddenMediaLibraryCardFields,
        isEmpty,
      );
      for (final width in AppPreferences.libraryCoverWidths) {
        final migrated = AppPreferences.fromJson({'libraryCoverWidth': width});
        expect(migrated.mediaLibraryCoverWidth, width);
        final saved = migrated.toJson()..['libraryCoverWidth'] = 128;
        expect(AppPreferences.fromJson(saved).mediaLibraryCoverWidth, width);
      }
      for (final invalid in [null, false, -1, 175, '240']) {
        expect(
          AppPreferences.fromJson({
            'libraryCoverWidth': 240,
            'mediaLibraryCoverWidth': invalid,
          }).mediaLibraryCoverWidth,
          160,
        );
      }
      expect(
        AppPreferences.fromJson({
          'libraryCoverWidth': 240,
          'mediaLibraryCoverWidth': 200,
        }).mediaLibraryCoverWidth,
        200,
      );

      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      preferences.setLibraryCoverWidth(240);
      var notifications = 0;
      preferences.addListener(() => notifications++);
      preferences.setMediaLibraryCoverWidth(200);
      expect(notifications, 1);
      expect(preferences.value.libraryCoverWidth, 240);
      expect(preferences.value.homeCoverWidth, 160);
      preferences.setMediaLibraryCoverWidth(200);
      expect(notifications, 1);
      preferences.setLibraryCoverWidth(128);
      expect(preferences.value.mediaLibraryCoverWidth, 200);
      preferences.setMediaLibraryCoverWidth(double.nan);
      expect(preferences.value.mediaLibraryCoverWidth, 160);
    },
  );

  test(
    'cinematic gallery sizes migrate once and stay independent of classic layouts',
    () {
      expect(
        const AppPreferences().seriesCinematicVolumeLayout,
        SeriesVolumeLayout.galleryLarge,
      );
      for (final layout in SeriesVolumeLayout.values) {
        final migrated = AppPreferences.fromJson({
          'seriesVolumeLayout': layout.name,
        });
        expect(migrated.seriesVolumeLayout, layout);
        expect(
          migrated.seriesCinematicVolumeLayout,
          layout.galleryCoverWidth == null
              ? SeriesVolumeLayout.galleryLarge
              : layout,
        );
        final saved = migrated.toJson()
          ..['seriesVolumeLayout'] = SeriesVolumeLayout.galleryMedium.name;
        expect(
          AppPreferences.fromJson(saved).seriesCinematicVolumeLayout,
          migrated.seriesCinematicVolumeLayout,
        );
      }
      for (final value in [
        null,
        false,
        'future-layout',
        'adaptive',
        'compact',
      ]) {
        expect(
          AppPreferences.fromJson({
            'seriesVolumeLayout': 'gallerySmall',
            'seriesCinematicVolumeLayout': value,
          }).seriesCinematicVolumeLayout,
          SeriesVolumeLayout.galleryLarge,
        );
      }
      expect(
        const AppPreferences(
          seriesCinematicVolumeLayout: SeriesVolumeLayout.compact,
        ).seriesCinematicVolumeLayout,
        SeriesVolumeLayout.galleryLarge,
      );

      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.compact);
      final alternate = preferences.value.alternateSeriesVolumeLayout;
      var notifications = 0;
      preferences.addListener(() => notifications++);
      preferences.setSeriesCinematicVolumeLayout(
        SeriesVolumeLayout.gallerySmall,
      );
      expect(notifications, 1);
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.compact);
      expect(preferences.value.alternateSeriesVolumeLayout, alternate);
      preferences.setSeriesCinematicVolumeLayout(
        SeriesVolumeLayout.gallerySmall,
      );
      expect(notifications, 1);
      preferences.toggleSeriesVolumeView();
      expect(
        preferences.value.seriesCinematicVolumeLayout,
        SeriesVolumeLayout.gallerySmall,
      );
      preferences.setSeriesCinematicVolumeLayout(SeriesVolumeLayout.adaptive);
      expect(
        preferences.value.seriesCinematicVolumeLayout,
        SeriesVolumeLayout.galleryLarge,
      );
    },
  );

  test('reading rail limits can follow or override the detail page size', () {
    final legacy = AppPreferences.fromJson({'seriesVolumesPerPage': 50});
    expect(
      legacy.seriesReadingRailSize.volumeLimit(legacy.seriesVolumesPerPage),
      50,
    );
    final preferences = AppPreferencesStore();
    addTearDown(preferences.dispose);
    preferences.applySettings(legacy);
    var notifications = 0;
    preferences.addListener(() => notifications++);
    for (final (size, limit) in [
      (SeriesReadingRailSize.ten, 10),
      (SeriesReadingRailSize.twenty, 20),
      (SeriesReadingRailSize.all, null),
      (SeriesReadingRailSize.followPageSize, 50),
    ]) {
      preferences.setSeriesReadingRailSize(size);
      preferences.setSeriesReadingRailSize(size);
      final saved = AppPreferences.fromJson(preferences.value.toJson());
      expect(saved.seriesReadingRailSize, size);
      expect(
        saved.seriesReadingRailSize.volumeLimit(saved.seriesVolumesPerPage),
        limit,
      );
      expect(saved.seriesVolumesPerPage, 50);
    }
    expect(notifications, 4);
  });

  test('reading-home captions default to aligned for existing preferences', () {
    for (final value in [null, false, 'future-layout']) {
      expect(
        AppPreferences.fromJson({
          'seriesVolumeCaptionLayout': value,
        }).seriesVolumeCaptionLayout,
        SeriesVolumeCaptionLayout.aligned,
      );
    }
    expect(
      AppPreferences.fromJson({}).seriesVolumeCaptionLayout,
      SeriesVolumeCaptionLayout.aligned,
    );
  });

  test('community visibility reads the former boolean preference', () {
    expect(
      AppPreferences.fromJson({
        'showCommunityTagsWithPersonal': true,
      }).communityTagVisibility,
      CommunityTagVisibility.alwaysShow,
    );
    expect(
      AppPreferences.fromJson({
        'showCommunityTagsWithPersonal': false,
      }).communityTagVisibility,
      CommunityTagVisibility.automatic,
    );
    expect(
      AppPreferences.fromJson({
        'showCommunityTagsWithPersonal': true,
        'communityTagVisibility': 'alwaysHide',
      }).communityTagVisibility,
      CommunityTagVisibility.alwaysHide,
    );
  });

  test(
    'failed app preference write keeps the previous value and sends no notification',
    () {
      final directory = Directory.systemTemp.createTempSync('app-preferences-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      preferences.setTheme(ThemeMode.light);
      file.deleteSync();
      Directory(file.path).createSync();
      var notifications = 0;
      preferences.addListener(() => notifications++);
      expect(
        () => preferences.setTheme(ThemeMode.dark),
        throwsA(isA<FileSystemException>()),
      );
      expect(preferences.value.theme, ThemeMode.light);
      expect(
        () => preferences.setLibraryCoverWidth(200),
        throwsA(isA<FileSystemException>()),
      );
      expect(preferences.value.libraryCoverWidth, 160);
      expect(
        () => preferences.setNoteGalleryLayout(NoteGalleryLayout.list),
        throwsA(isA<FileSystemException>()),
      );
      expect(preferences.value.noteGalleryLayout, NoteGalleryLayout.grid);
      expect(
        () => preferences.setNoteGalleryGroupByWork(true),
        throwsA(isA<FileSystemException>()),
      );
      expect(preferences.value.noteGalleryGroupByWork, isFalse);
      expect(preferences.value.noteGalleryCardWidth, 280);
      expect(preferences.value.startupPage, AppStartupPage.home);
      expect(notifications, 0);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    },
  );

  test('legacy series view becomes grouped grid', () {
    final legacy = AppPreferences.fromJson({'noteGalleryLayout': 'series'});
    expect(legacy.noteGalleryLayout, NoteGalleryLayout.grid);
    expect(legacy.noteGalleryGroupByWork, isTrue);
    final current = AppPreferences.fromJson(legacy.toJson());
    expect(current.noteGalleryLayout, NoteGalleryLayout.grid);
    expect(current.noteGalleryGroupByWork, isTrue);
  });
}
