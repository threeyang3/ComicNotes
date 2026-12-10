import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../../platform/local_file_access.dart';
import 'local_import_mode.dart';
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
  builder: (context) {
    final origins = entry.originLocations.where(
      (location) => !LocalFileAccess.isAndroidDocumentIdentity(location),
    );
    final replica = entry.replica;
    final reference = replica != null && isReferencedLocalReplica(replica);
    final device = switch (Theme.of(context).platform) {
      TargetPlatform.iOS => tr('这台 iPad'),
      TargetPlatform.android when CNTheme.usesTouchLayout(context) => tr('此设备'),
      TargetPlatform.macOS => tr('此 Mac'),
      _ => tr('此设备'),
    };
    return CNDialog(
      title: Text(volumeDisplayName(entry, includeSeries: true)),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              reference
                  ? Theme.of(context).platform == TargetPlatform.iOS
                        ? tr(
                            '暂时无法读取原文件。请在「文件」中确认原件可用，或重新选择同一版本的文件。书库记录、笔记和阅读进度仍保留。',
                          )
                        : tr(
                            '暂时无法读取原文件。请检查文件位置和访问权限，或重新选择同一版本的文件。书库记录、笔记和阅读进度仍保留。',
                          )
                  : availability == LibraryFileAvailability.disconnected
                  ? trf('来源账号未连接，{device} 暂无可读文件。', {'device': device})
                  : entry.isSyncedOnly
                  ? trf('书库记录已同步，{device} 暂无可读文件。', {'device': device})
                  : trf('{device} 暂无可读文件。', {'device': device}),
            ),
            if (reconnectAccount != null) ...[
              const SizedBox(height: 8),
              Text(
                trf('更新「{account}」的授权后可继续阅读。', {'account': reconnectAccount}),
              ),
            ],
            if (origins.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(tr('原始位置'), style: Theme.of(context).textTheme.titleSmall),
              for (final location in origins)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SelectableText(
                    LocalFileAccess.displayLocation(location),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('完成')),
        ),
        if (canSelectFile)
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, LibraryFileLocationAction.selectLocal),
            child: Text(tr('选择原文件…')),
          ),
        if (canRecoverQuark)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, LibraryFileLocationAction.recoverQuark),
            child: Text(tr('从夸克恢复此卷…')),
          ),
        if (reconnectAccount != null)
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              LibraryFileLocationAction.renewAuthorization,
            ),
            child: Text(tr('更新授权…')),
          ),
      ],
    );
  },
);
