import 'package:flutter/material.dart';

import '../features/library/series_related_links_bar.dart';
import 'app_dependencies.dart';
import 'comicnotes_app.dart';

/// Both hosts use one workspace and the same models, readers and account UI.
/// Desktop automation is not advertised as an iPad background service.
Widget buildComicNotesWorkspace(
  AppDependencies dependencies, {
  bool iPad = false,
  bool androidTablet = false,
}) => ComicNotesApp(
  androidTablet: androidTablet,
  catalog: dependencies.catalog,
  appPreferences: dependencies.appPreferences,
  readerPreferences: dependencies.readerPreferences,
  readingStatistics: dependencies.readingStatistics,
  personalReviews: dependencies.personalReviews,
  contentSearch: dependencies.contentSearch,
  accounts: dependencies.accounts,
  cloudAccounts: dependencies.accounts.cloud,
  readingProgressSync: dependencies.readingProgressSync,
  baiduImportUpload: dependencies.baiduImportUpload,
  nutstoreSync: dependencies.nutstoreSync,
  icloudDriveSync: dependencies.icloudDriveSync,
  libraryFolders: dependencies.libraryFolders,
  portableArchive: dependencies.portableArchive,
  agentSettings: iPad || androidTablet ? null : dependencies.agentSettings,
  agentResourceLinks: iPad || androidTablet
      ? null
      : dependencies.agentResourceLinks,
  annotationStore: dependencies.annotationStore,
  documentsDirectory: dependencies.documentsDirectory,
  localStorage: dependencies.localStorage,
  buildSeriesRelatedLinks: (id, {bangumiId, inTable = false}) =>
      SeriesRelatedLinksBar(
        key: ValueKey(id),
        seriesId: id,
        store: dependencies.seriesRelatedLinks,
        icons: dependencies.seriesLinkIcons,
        bangumiId: bangumiId,
        inTable: inTable,
      ),
  openDocument: (id) => dependencies.preparations.open(id),
  openVolumeDocument: (id, cancellation) => dependencies.preparations.open(
    id,
    cancellation: cancellation,
    deferCompanion: true,
  ),
  chapterOpener: dependencies.openDocument,
  sources: dependencies.sources,
  preparations: dependencies.preparations,
  offline: dependencies.offline,
  downloadQueue: dependencies.downloadQueue,
);
