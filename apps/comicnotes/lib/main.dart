import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'app/app_dependencies.dart';
import 'app/comicnotes_app.dart';
import 'features/library/series_related_links_bar.dart';
import 'features/accounts/cloud_accounts.dart';
import 'features/documents/quark_pdf_preview_probe.dart';

export 'app/comicnotes_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CNNativeGlass.initialize();
  await CNCompactWindowToolbar.initialize();
  late final AppDependencies dependencies;
  try {
    dependencies = await openAppDependencies();
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: SelectableText(
                quarkExperimentEnabled
                    ? '夸克实验工作区未能打开。请使用 quark-preview 启动。'
                    : '资料库未能打开。若刚准备了恢复，原资料仍保留在应用支持目录旁的 Manjian-before-restore 文件夹中。请保留这些文件并检查恢复状态。',
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  runApp(
    ComicNotesApp(
      catalog: dependencies.catalog,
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
      openDocument: (documentId) => dependencies.preparations.open(documentId),
      openVolumeDocument: (documentId, cancellation) => dependencies
          .preparations
          .open(documentId, cancellation: cancellation),
      chapterOpener: dependencies.openDocument,
      sources: dependencies.sources,
      preparations: dependencies.preparations,
      offline: dependencies.offline,
      downloadQueue: dependencies.downloadQueue,
    ),
  );
  const previewBytes = int.fromEnvironment('MANJIAN_QUARK_PDF_PREVIEW_BYTES');
  if (quarkExperimentEnabled && previewBytes > 0) {
    unawaited(runQuarkPdfPreviewProbe(dependencies, previewBytes));
  }
}
