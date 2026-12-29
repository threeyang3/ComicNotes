import 'dart:async';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app_bootstrap.dart';
import 'app/app_dependencies.dart';
import 'app/ipad_comicnotes_app.dart';
import 'app/local_error_log.dart';
import 'app/startup_progress.dart';
import 'app/workspace_app.dart';
import 'features/accounts/cloud_accounts.dart';
import 'features/backup/library_backup.dart';
import 'features/documents/quark_pdf_preview_probe.dart';
import 'platform/openlist_web_authorization.dart';

export 'app/comicnotes_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _configureImageCache();
  final testRoot = _windowsTestRoot();
  unawaited(LocalErrorLog().install(_errorLogDirectory(testRoot)));
  runApp(
    AppBootstrap(
      initialize: (progress) => _initializeApp(progress, testRoot),
      errorMessage: _startupError(),
      canCancelPendingRestore: testRoot != null
          ? null
          : () async {
              final dir = await getApplicationSupportDirectory();
              return LibraryBackup(dir.path).canCancelPendingRestore();
            },
      cancelPendingRestore: testRoot != null
          ? null
          : () async {
              final dir = await getApplicationSupportDirectory();
              await LibraryBackup(dir.path).cancelRestore();
            },
    ),
  );
}

void _configureImageCache() {
  final imageCache = PaintingBinding.instance.imageCache;
  final isDesktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  imageCache.maximumSize = isDesktop ? 1500 : 800;
  imageCache.maximumSizeBytes = isDesktop
      ? 256 * 1024 * 1024
      : 128 * 1024 * 1024;
}

Future<Directory> _errorLogDirectory(String? testRoot) async {
  if (testRoot != null) return Directory(p.join(testRoot, 'logs')).create();
  if (Platform.isWindows) {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local != null && p.isAbsolute(local)) {
      return Directory(
        p.join(local, 'Manjian', 'Logs'),
      ).create(recursive: true);
    }
  }
  return getApplicationCacheDirectory();
}

String? _windowsTestRoot() {
  if (!kDebugMode || !Platform.isWindows) return null;
  final root = Platform.environment['MANJIAN_WINDOWS_TEST_ROOT'];
  return root != null && p.isAbsolute(root) && Directory(root).existsSync()
      ? root
      : null;
}

Future<Widget> _initializeApp(
  ValueChanged<StartupProgress> onProgress,
  String? testRoot,
) async {
  await CNNativeGlass.initialize();
  await CNCompactWindowToolbar.initialize();
  final iPhone =
      Platform.isIOS &&
      await const MethodChannel(
            'comicnotes/platform',
          ).invokeMethod<bool>('isPhone') ==
          true;
  final dependencies = await openAppDependencies(
    iPhone: iPhone,
    isolatedTestDirectory: testRoot == null
        ? null
        : await Directory(p.join(testRoot, 'Library')).create(),
    onProgress: onProgress,
  );
  onProgress(const StartupProgress(StartupStage.openingHome));
  // Allow a frame for the label, even if home construction takes time.
  // A hidden window may stop receiving frames during startup.
  await WidgetsBinding.instance.endOfFrame.timeout(
    const Duration(milliseconds: 100),
    onTimeout: () {},
  );
  if (Platform.isIOS) {
    if (iPhone) {
      return buildComicNotesWorkspace(dependencies, iPhone: true);
    }
    return IPadComicNotesApp(dependencies: dependencies);
  }
  const previewBytes = int.fromEnvironment('MANJIAN_QUARK_PDF_PREVIEW_BYTES');
  if (quarkExperimentEnabled && previewBytes > 0) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(runQuarkPdfPreviewProbe(dependencies, previewBytes));
    });
  }
  return buildComicNotesWorkspace(
    dependencies,
    androidTablet: Platform.isAndroid,
  );
}

String _startupError() {
  if (Platform.isIOS) return tr('无法打开此设备上的资料库，请检查设备存储后重试。');
  if (Platform.isAndroid) return tr('无法打开漫笺资料库，请检查设备存储后重试。');
  if (quarkExperimentEnabled) return tr('夸克实验工作区未能打开。请使用 quark-preview 启动。');
  if (Platform.isMacOS && OpenListWebAuthorization.enabled) {
    return tr('网盘试用版无法打开独立资料库。请确认打开的是「漫笺网盘试用」应用，并检查本机存储后重试。');
  }
  return tr(
    '资料库未能打开。若刚准备了恢复，原资料仍保留在应用支持目录旁的 Manjian-before-restore 文件夹中。请保留这些文件并检查恢复状态。',
  );
}
