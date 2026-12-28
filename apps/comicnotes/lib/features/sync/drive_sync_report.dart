import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';

import 'notes_sync_data.dart';

/// Counts at the last completed comparison, including partial results. Keeping
/// these values avoids a database scan whenever a settings widget rebuilds.
final class DriveSyncReport {
  const DriveSyncReport({
    required this.updatedNotes,
    required this.pendingAssets,
    required this.conflicts,
  });

  final int updatedNotes;
  final int pendingAssets;
  final int conflicts;

  List<String> get details => [
    if (conflicts > 0) trf('上次核对发现 {count} 项冲突', {'count': conflicts}),
    if (pendingAssets > 0)
      trf('上次核对有 {count} 项图片或封面待同步', {'count': pendingAssets}),
    if (updatedNotes > 0) trf('上次同步更新了 {count} 则笔记', {'count': updatedNotes}),
  ];
}

/// Shared by the folder-backed iCloud and WebDAV transports. The dialog
/// cannot reconfigure, replace or sign out of the underlying provider.
abstract interface class DriveConflictResolver {
  List<OrganizationConflict> get organizationConflicts;
  Listenable? get reviewVisibility;
  OrganizationConflictContext? reviewSubject(
    List<OrganizationConflict> conflicts,
  );
  Future<Uint8List?> reviewCover(String digest);
  List<NotesSyncConflict> get noteConflicts;
  void resolveOrganizationConflict(OrganizationConflict conflict, int choice);
  Future<void> resolveNoteConflict(
    AnnotationId id, {
    String? contentSelection,
    String? trashSelection,
  });
}
