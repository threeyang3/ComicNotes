import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/sync_settings_status.dart';
import 'icloud_drive_sync.dart';
import 'reading_data_conflict_dialog.dart';

const _title = 'iCloud Drive 同步';
const _description =
    '在 Mac 和 iPad 分别选择 iCloud Drive 中的同一专用文件夹，就能同步书库资料、阅读进度、笔记和截图。'
    '漫画原件仍需在每台设备分别导入或下载。';

enum _Action {
  choose('选择 iCloud Drive 文件夹…'),
  sync('立即同步'),
  disable('停用同步');

  const _Action(this.label);
  final String label;

  bool available(ICloudDriveSyncController model) => switch (this) {
    choose => model.canChooseFolder,
    sync => model.canSyncNow,
    disable => model.enabled && !model.busy,
  };

  Future<void> run(ICloudDriveSyncController model) => switch (this) {
    choose => model.chooseFolder(),
    sync => model.syncNow(),
    disable => model.disable(),
  };
}

List<String> _statusLines(ICloudDriveSyncController model) => [
  if (model.folderName case final folder?)
    if (model.enabled) '同步文件夹 $folder',
  if (model.blockedByNutstore) '请先在「管理坚果云同步」中停用坚果云同步。',
  if (model.syncing) '正在同步…' else if (model.enabled) '已启用' else '尚未启用',
  lastSyncSuccessText(model.lastSuccessfulSyncAt),
  ?model.message,
];

List<_Action> _actions(ICloudDriveSyncController model) =>
    model.enabled && model.folderName != null
    ? const [_Action.sync, _Action.disable]
    : [_Action.choose, if (model.enabled) _Action.disable];

Future<void> showICloudDriveSyncPanel(
  BuildContext context,
  ICloudDriveSyncController model, {
  bool parentSettings = false,
}) async {
  if (CNNativeForms.available) {
    List<Map<String, Object?>> contents() => [
      {'label': _description},
      for (final line in _statusLines(model)) {'label': line},
      if (model.readingData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'readingDataConflicts',
          'label': '检查 EPUB 书签与文字笔记冲突…',
          'enabled': !model.busy,
        },
      for (final action in _actions(model))
        {
          'type': 'button',
          'id': action.name,
          'label': action.label,
          'enabled': action.available(model),
        },
    ];
    final panel = CNNativePanel(
      title: _title,
      items: contents(),
      parentSettings: parentSettings,
      onAction: (id, _) async {
        if (id == 'readingDataConflicts') {
          final data = model.readingData;
          if (data != null) {
            await showReadingDataConflicts(
              context,
              data,
              parentSettings: parentSettings,
              canResolve: () => !model.busy,
            );
          }
          return;
        }
        final action = _Action.values.firstWhere((action) => action.name == id);
        if (action.available(model)) await action.run(model);
      },
    );
    void refresh() => unawaited(panel.update(contents()));
    model.addListener(refresh);
    try {
      await panel.show();
    } finally {
      model.removeListener(refresh);
    }
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => CNDialog(
        title: const Text(_title),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(_description),
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(_statusLines(model).join('\n')),
                ),
                if (model.readingData?.conflicts.isNotEmpty == true)
                  TextButton(
                    onPressed: model.busy
                        ? null
                        : () => showReadingDataConflicts(
                            context,
                            model.readingData!,
                            canResolve: () => !model.busy,
                          ),
                    child: const Text('检查 EPUB 书签与文字笔记冲突…'),
                  ),
                const Divider(height: 28),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final action in _actions(model))
                      OutlinedButton(
                        onPressed: action.available(model)
                            ? () => action.run(model)
                            : null,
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
            child: const Text('完成'),
          ),
        ],
      ),
    ),
  );
}
