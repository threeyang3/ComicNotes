import 'package:comicnotes_application/comicnotes_application.dart';

/// Only report work the current launch actually performs. In particular, a
/// regular open never goes through the upgrade or recovery snapshot stages.
enum StartupStage {
  preparing,
  restoring,
  inspectingDatabase,
  checkingSource,
  copyingSnapshot,
  checkingSnapshot,
  hashingSnapshot,
  migrating,
  checkingUpgrade,
  openingLibrary,
  loadingAccounts,
  restoringFolders,
  checkingSync,
  offline,
  connectingCatalogs,
  openingHome,
}

/// Counts apply to the current operation, never to the entire launch.
class StartupProgress {
  const StartupProgress(
    this.stage, {
    this.completedBytes = 0,
    this.totalBytes = 0,
    this.fromVersion,
    this.toVersion,
    this.offline,
  });

  final StartupStage stage;
  final int completedBytes;
  final int totalBytes;
  final int? fromVersion;
  final int? toVersion;
  final OfflineRecoveryProgress? offline;

  double? get fraction {
    final files = offline;
    if (files != null && files.total > 0) {
      return files.fraction.clamp(0.0, 1.0);
    }
    return totalBytes > 0
        ? (completedBytes / totalBytes).clamp(0.0, 1.0)
        : null;
  }
}
