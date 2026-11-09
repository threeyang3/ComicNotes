import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'volume_display_name.dart';

enum LibraryFileAvailability { readable, noReadableCopy, disconnected }

LibraryFileAvailability libraryFileAvailability(
  LibraryEntry entry, {
  Iterable<DocumentReplica>? replicas,
  bool Function(SourceId)? isConnected,
}) {
  var disconnected = false;
  for (final replica in replicas ?? [?entry.replica]) {
    if (replica.availability != DocumentAvailability.available) continue;
    if (replica.kind == DocumentReplicaKind.remote &&
        isConnected?.call(replica.sourceId) == false) {
      disconnected = true;
    } else {
      return LibraryFileAvailability.readable;
    }
  }
  if (disconnected) return LibraryFileAvailability.disconnected;
  if (replicas != null ||
      entry.replica != null ||
      entry.isSyncedOnly ||
      entry.originLocations.isNotEmpty) {
    return LibraryFileAvailability.noReadableCopy;
  }
  return LibraryFileAvailability.readable;
}

bool hasUnavailableLibraryFile(LibraryEntry entry) =>
    libraryFileAvailability(entry) != LibraryFileAvailability.readable;

enum LibraryFileLocationAction { selectLocal, recoverQuark, renewAuthorization }

Future<LibraryFileLocationAction?> showLibraryFileLocations(
  BuildContext context,
  LibraryEntry entry, {
  LibraryFileAvailability? availability,
  bool canSelectFile = false,
  bool canRecoverQuark = false,
  String? reconnectAccount,
}) => showDialog<LibraryFileLocationAction>(
  context: context,
  builder: (context) => CNDialog(
    title: Text(volumeDisplayName(entry, includeSeries: true)),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            availability == LibraryFileAvailability.disconnected
                ? '来源账号未连接，此 Mac 暂无可读文件。'
                : entry.isSyncedOnly
                ? '书库记录已同步，此 Mac 暂无可读文件。'
                : '此 Mac 暂无可读文件。',
          ),
          if (reconnectAccount != null) ...[
            const SizedBox(height: 8),
            Text('更新「$reconnectAccount」的授权后可继续阅读。'),
          ],
          if (entry.originLocations.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('原始位置', style: Theme.of(context).textTheme.titleSmall),
            for (final location in entry.originLocations)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(location),
              ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('完成'),
      ),
      if (canSelectFile)
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, LibraryFileLocationAction.selectLocal),
          child: const Text('选择原文件…'),
        ),
      if (canRecoverQuark)
        TextButton(
          onPressed: () =>
              Navigator.pop(context, LibraryFileLocationAction.recoverQuark),
          child: const Text('从夸克恢复此卷…'),
        ),
      if (reconnectAccount != null)
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            LibraryFileLocationAction.renewAuthorization,
          ),
          child: const Text('更新授权…'),
        ),
    ],
  ),
);
