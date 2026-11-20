import 'package:flutter/material.dart';

import '../../platform/mobile_file_transfer.dart';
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
}) {
  final platform = Theme.of(context).platform;
  if (platform == TargetPlatform.iOS || usesAndroidDocuments) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IPadBackupSheet(
        backup: backup,
        isDownloading: isDownloading,
        transfer: mobileFileTransfer,
      ),
    );
  }
  return desktop.showBackupPanel(
    context,
    backup,
    isDownloading,
    parentSettings: parentSettings,
  );
}
