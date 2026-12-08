import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/mobile_file_transfer.dart';
import '../privacy/privacy_space_controller.dart';
import '../privacy/privacy_space_dialogs.dart';
import 'backup_sheet_desktop.dart' as desktop;
import 'ipad_backup_sheet.dart';
import 'library_backup.dart';

export 'backup_sheet_desktop.dart' show BackupSheet;

/// Use the mobile document picker to transfer a validated backup snapshot.
Future<void> showBackupPanel(
  BuildContext context,
  LibraryBackup backup,
  bool Function() isDownloading, {
  bool parentSettings = false,
  PrivacySpaceController? privacy,
}) async {
  final platform = Theme.of(context).platform;
  final verify = privacy != null && privacy.hasProtectedSeries;
  if (verify &&
      !privacy.unlocked &&
      parentSettings &&
      platform == TargetPlatform.macOS) {
    try {
      await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<void>('showLibraryWindow');
    } on MissingPluginException {
      // Flutter settings and their dialogs share the same window in tests.
    }
    if (!context.mounted) return;
  }
  if (verify && !await unlockPrivacySpace(context, privacy)) return;
  try {
    if (!context.mounted) return;
    final gatedBackup = privacy == null
        ? backup
        : LibraryBackup(
            backup.dataDirectory,
            allowProtectedAccess: () => privacy.unlocked,
            beforeCreate: backup.beforeCreate,
          );
    if (platform == TargetPlatform.iOS || usesAndroidDocuments) {
      return await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => IPadBackupSheet(
          backup: gatedBackup,
          isDownloading: isDownloading,
          transfer: mobileFileTransfer,
        ),
      );
    }
    await desktop.showBackupPanel(
      context,
      gatedBackup,
      isDownloading,
      parentSettings: parentSettings,
    );
  } finally {
    if (verify) privacy.lock();
  }
}
