import 'package:flutter/material.dart';

import '../features/library/series_related_links_bar.dart';
import 'app_dependencies.dart';
import 'comicnotes_app.dart';

/// Both Apple hosts compose the same workspace and use the same stores.
/// Platform presentation belongs to the navigation/native capability layers,
/// not a second catalog, notes implementation or account configuration.
Widget buildComicNotesWorkspace(AppDependencies dependencies) => ComicNotesApp(
  catalog: dependencies.catalog,
  readingStatistics: dependencies.readingStatistics,
  personalReviews: dependencies.personalReviews,
  accounts: dependencies.accounts,
  cloudAccounts: dependencies.accounts.cloud,
  readingProgressSync: dependencies.readingProgressSync,
  baiduImportUpload: dependencies.baiduImportUpload,
  nutstoreSync: dependencies.nutstoreSync,
  agentSettings: dependencies.agentSettings,
  agentResourceLinks: dependencies.agentResourceLinks,
  annotationStore: dependencies.annotationStore,
  documentsDirectory: dependencies.documentsDirectory,
  localStorage: dependencies.localStorage,
  buildSeriesRelatedLinks: (id) => SeriesRelatedLinksBar(
    key: ValueKey(id),
    seriesId: id,
    store: dependencies.seriesRelatedLinks,
    icons: dependencies.seriesLinkIcons,
  ),
  openDocument: (id) => dependencies.preparations.open(id),
  openVolumeDocument: (id, cancellation) =>
      dependencies.preparations.open(id, cancellation: cancellation),
  chapterOpener: dependencies.openDocument,
  sources: dependencies.sources,
  preparations: dependencies.preparations,
  offline: dependencies.offline,
  downloadQueue: dependencies.downloadQueue,
);
