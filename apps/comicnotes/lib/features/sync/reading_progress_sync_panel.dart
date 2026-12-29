import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'reading_progress_sync.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get _title => tr('iCloud 书库与进度');
String get _folderDescription =>
    tr('在每台 Mac 选择 iCloud Drive 中的同一个文件夹，即可同步相同版本漫画的页码和读完状态。');
String get _migrationDescription =>
    tr('坚果云已启用。可选择原来的 iCloud Drive 同步文件夹，读取旧的阅读进度和书库记录。此迁移为只读。');
String get _libraryLabel => tr('同步书库记录和来源路径');
String get _libraryDescription =>
    tr('在各台 Mac 开启此选项后，可以看到已导入的漫画。缺少漫画文件时会显示来源路径，其中可能包含原 Mac 的用户名和目录名。');
String get _scope => tr('漫画文件、笔记和登录信息仍保存在原处。关闭此选项会保留已同步的书库记录。');

bool _canToggleLibrary(ReadingProgressSyncController model) =>
    model.folderName != null && !model.busy;

String _description(ReadingProgressSyncController model) =>
    model.nutstoreActive ? _migrationDescription : _folderDescription;

String _syncLabel(ReadingProgressSyncController model) =>
    model.nutstoreActive ? tr('从 iCloud 读取旧记录') : tr('立即同步');

String _status(ReadingProgressSyncController model) {
  if (model.busy) return tr('正在检查 iCloud 同步…');
  if (model.folderName == null) return tr('尚未启用');
  if (model.waitingForICloud) return tr('等待 iCloud Drive 下载其他设备的同步记录…');
  final last = model.lastSyncedAt;
  if (last == null) return tr('已选择同步文件夹');
  final action = model.nutstoreActive ? tr('最近读取') : tr('最近同步');
  String two(int value) => value.toString().padLeft(2, '0');
  return trf('{action}：{month} 月 {day} 日 {hour}:{minute}', {
    'action': action,
    'month': last.month,
    'day': last.day,
    'hour': two(last.hour),
    'minute': two(last.minute),
  });
}

Future<void> showReadingProgressSyncPanel(
  BuildContext context,
  ReadingProgressSyncController model,
) async {
  if (!model.supported) return;
  if (!CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      builder: (context) => AnimatedBuilder(
        animation: model,
        builder: (context, _) => CNDialog(
          title: Text(_title),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_description(model)),
                const SizedBox(height: 12),
                if (model.folderName case final folder?)
                  Text(trf('同步文件夹：{folder}', {'folder': folder})),
                Semantics(liveRegion: true, child: Text(_status(model))),
                if (model.error case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const Divider(height: 28),
                CNSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(_libraryLabel),
                  value: model.librarySyncEnabled,
                  onChanged: _canToggleLibrary(model)
                      ? model.setLibrarySyncEnabled
                      : null,
                ),
                Text(
                  '$_libraryDescription\n$_scope',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (model.folderName == null)
                      FilledButton(
                        onPressed: model.busy ? null : model.chooseFolder,
                        child: Text(tr('选择 iCloud Drive 文件夹…')),
                      )
                    else
                      OutlinedButton(
                        onPressed: model.busy ? null : model.chooseFolder,
                        child: Text(tr('更换文件夹…')),
                      ),
                    if (model.folderName != null) ...[
                      FilledButton(
                        onPressed: _canToggleLibrary(model)
                            ? model.syncNow
                            : null,
                        child: Text(_syncLabel(model)),
                      ),
                      TextButton(
                        onPressed: model.busy ? null : model.disable,
                        child: Text(tr('停用同步')),
                      ),
                    ],
                  ],
                ),
              ],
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
    return;
  }

  List<Map<String, Object?>> content() => [
    {'label': _description(model)},
    if (model.folderName case final folder?)
      {
        'type': 'heading',
        'label': trf('同步文件夹：{folder}', {'folder': folder}),
      },
    {'label': _status(model)},
    if (model.error case final error?) {'label': error},
    {
      'type': 'toggle',
      'id': 'library',
      'label': _libraryLabel,
      'value': model.librarySyncEnabled,
      'enabled': _canToggleLibrary(model),
    },
    {'label': '$_libraryDescription\n$_scope'},
    if (model.folderName != null)
      {
        'type': 'button',
        'id': 'sync',
        'label': _syncLabel(model),
        'enabled': _canToggleLibrary(model),
      },
    {
      'type': 'button',
      'id': 'choose',
      'label': model.folderName == null
          ? tr('选择 iCloud Drive 文件夹…')
          : tr('更换文件夹…'),
      'enabled': !model.busy,
    },
    if (model.folderName != null)
      {
        'type': 'button',
        'id': 'disable',
        'label': tr('停用同步'),
        'enabled': !model.busy,
      },
  ];
  final panel = CNNativePanel(
    title: _title,
    items: content(),
    onAction: (id, value) async {
      switch (id) {
        case 'choose':
          await model.chooseFolder();
        case 'sync':
          await model.syncNow();
        case 'disable':
          await model.disable();
        case 'library':
          if (value is bool && _canToggleLibrary(model)) {
            await model.setLibrarySyncEnabled(value);
          }
      }
    },
  );
  void refresh() => unawaited(panel.update(content()));
  model.addListener(refresh);
  try {
    await panel.show();
  } finally {
    model.removeListener(refresh);
  }
}
