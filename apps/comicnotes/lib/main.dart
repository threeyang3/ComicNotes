import 'dart:async';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app_bootstrap.dart';
import 'app/app_dependencies.dart';
import 'app/comicnotes_app.dart';
import 'app/ipad_comicnotes_app.dart';
import 'app/local_error_log.dart';
import 'features/accounts/cloud_accounts.dart';
import 'features/documents/quark_pdf_preview_probe.dart';
import 'features/library/series_related_links_bar.dart';
import 'platform/openlist_web_authorization.dart';

export 'app/comicnotes_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(LocalErrorLog().install(getApplicationCacheDirectory()));
  runApp(
    AppBootstrap(initialize: _initializeApp, errorMessage: _startupError()),
  );
}

Future<Widget> _initializeApp(
  ValueChanged<OfflineRecoveryProgress> onOfflineRecovery,
) async {
  await CNNativeGlass.initialize();
  await CNCompactWindowToolbar.initialize();
  final dependencies = await openAppDependencies(
    onOfflineRecovery: onOfflineRecovery,
  );
  if (Platform.isIOS) {
    return IPadComicNotesApp(dependencies: dependencies);
  }
  const previewBytes = int.fromEnvironment('MANJIAN_QUARK_PDF_PREVIEW_BYTES');
  if (quarkExperimentEnabled && previewBytes > 0) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(runQuarkPdfPreviewProbe(dependencies, previewBytes));
    });
  }
  return ComicNotesApp(
    catalog: dependencies.catalog,
    appPreferences: dependencies.appPreferences,
    readerPreferences: dependencies.readerPreferences,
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
    buildSeriesRelatedLinks: (id, {bangumiId, inTable = false}) =>
        SeriesRelatedLinksBar(
          key: ValueKey(id),
          seriesId: id,
          store: dependencies.seriesRelatedLinks,
          icons: dependencies.seriesLinkIcons,
          bangumiId: bangumiId,
          inTable: inTable,
        ),
    openDocument: (documentId) => dependencies.preparations.open(documentId),
    openVolumeDocument: (documentId, cancellation) =>
        dependencies.preparations.open(documentId, cancellation: cancellation),
    chapterOpener: dependencies.openDocument,
    sources: dependencies.sources,
    preparations: dependencies.preparations,
    offline: dependencies.offline,
    downloadQueue: dependencies.downloadQueue,
  );
}

String _startupError() {
  if (Platform.isIOS) return '无法打开此 iPad 上的资料库，请检查设备存储后重试。';
  if (quarkExperimentEnabled) return '夸克实验工作区未能打开。请使用 quark-preview 启动。';
  if (Platform.isMacOS && OpenListWebAuthorization.enabled) {
    return '网盘试用版无法打开独立资料库。请确认打开的是「漫笺网盘试用」应用，并检查本机存储后重试。';
  }
  return '资料库未能打开。若刚准备了恢复，原资料仍保留在应用支持目录旁的 Manjian-before-restore 文件夹中。请保留这些文件并检查恢复状态。';
}
