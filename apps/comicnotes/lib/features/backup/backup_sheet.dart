import 'package:flutter/material.dart';

import 'backup_sheet_desktop.dart' as desktop;
import 'ipad_backup_sheet.dart';
import 'library_backup.dart';

export 'backup_sheet_desktop.dart' show BackupSheet;

/// UI adapts to Files on iPad; the storage/verification contract is unchanged.
Future<void> showBackupPanel(
  BuildContext context,
  LibraryBackup backup,
  bool Function() isDownloading, {
  bool parentSettings = false,
}) {
  if (Theme.of(context).platform == TargetPlatform.iOS) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          IPadBackupSheet(backup: backup, isDownloading: isDownloading),
    );
  }
  return desktop.showBackupPanel(
    context,
    backup,
    isDownloading,
    parentSettings: parentSettings,
  );
}
