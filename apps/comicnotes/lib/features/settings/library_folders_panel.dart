import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import '../../platform/library_folder_locations.dart';
import '../sync/portable_library_archive.dart';

enum _Action {
  chooseDownloads('选择下载文件夹…', LibraryFolderPurpose.downloads, true),
  defaultDownloads('恢复默认下载位置', LibraryFolderPurpose.downloads, false),
  chooseNotes('选择笔记文件夹…', LibraryFolderPurpose.notes, true),
  defaultNotes('恢复默认笔记位置', LibraryFolderPurpose.notes, false);

  const _Action(this._label, this.purpose, this.choose);
  final String _label;
  String get label => tr(_label);
  final LibraryFolderPurpose purpose;
  final bool choose;
}

Future<void> showLibraryFoldersPanel(
  BuildContext context,
  LibraryFolderLocations folders,
  PortableLibraryArchive archive, {
  required String? iCloudFolder,
  required Future<void> Function() downloadLocationChanged,
  bool parentSettings = false,
}) async {
  final title = tr('资料文件夹');
  final changes = Listenable.merge([folders, archive]);
  bool hasCustomDownloads() => folders.activeDownloadId != null;
  List<_Action> actions() => [
    _Action.chooseDownloads,
    if (hasCustomDownloads()) _Action.defaultDownloads,
    _Action.chooseNotes,
    if (folders.notes != null) _Action.defaultNotes,
  ];
  List<String> details() {
    final downloads = folders.downloads;
    final notes = folders.notes;
    return [
      tr('导入的漫画保存在本机书库。'),
      if (downloads == null)
        folders.activeDownloadId == null
            ? tr('下载位置 · 本机默认目录')
            : tr('下载位置 · 原自选目录暂不可访问')
      else if (downloads.path == null)
        trf('下载位置 · {name}（暂不可访问）', {'name': downloads.name})
      else
        trf('下载位置 · {name}', {'name': downloads.name}),
      tr('新下载使用所选位置，已有文件仍由漫笺通过原目录读取。完整备份包含默认目录中的下载。'),
      if (notes != null)
        notes.path == null
            ? trf('笔记文件 · {name}（暂不可访问）', {'name': notes.name})
            : trf('笔记文件 · {name}', {'name': notes.name})
      else if (iCloudFolder != null)
        trf('笔记文件 · iCloud Drive / {folder} / 漫笺笔记', {'folder': iCloudFolder})
      else
        tr('笔记文件 · 本机资料目录 / portable-library / 漫笺笔记'),
      tr('使用普通 Markdown 和原始 PNG。可以选择 Obsidian 库所在的文件夹。'),
      ?folders.message,
      ?archive.message,
    ];
  }

  Future<void> run(_Action action) async {
    if (action.choose) {
      await folders.choose(action.purpose);
    } else {
      await folders.useDefault(action.purpose);
    }
    if (folders.message == null &&
        action.purpose == LibraryFolderPurpose.downloads) {
      await downloadLocationChanged();
    }
  }

  if (CNNativeForms.available) {
    List<Map<String, Object?>> contents() => [
      for (final detail in details()) {'label': detail},
      for (final action in actions())
        {
          'type': 'button',
          'id': action.name,
          'label': action.label,
          'enabled': !folders.busy,
        },
    ];
    final panel = CNNativePanel(
      title: title,
      items: contents(),
      parentSettings: parentSettings,
      onAction: (id, _) async {
        if (!folders.busy) {
          await run(_Action.values.firstWhere((action) => action.name == id));
        }
      },
    );
    void refresh() => unawaited(panel.update(contents()));
    changes.addListener(refresh);
    try {
      await panel.show();
    } finally {
      changes.removeListener(refresh);
    }
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: changes,
      builder: (context, _) => CNDialog(
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in details())
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(line),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final action in actions())
                      OutlinedButton(
                        onPressed: folders.busy ? null : () => run(action),
                        child: Text(action.label),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('完成')),
          ),
        ],
      ),
    ),
  );
}
