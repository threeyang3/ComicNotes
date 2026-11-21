import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/sync_settings_status.dart';
import 'icloud_drive_sync.dart';
import 'personal_data_conflict_dialog.dart';
import 'reading_data_conflict_dialog.dart';

const _title = 'iCloud Drive 同步';
const _description =
    '在 Mac、iPhone 或 iPad 上选择 iCloud Drive 中的同一专用文件夹，就能同步书库资料、阅读进度、笔记、截图、'
    '个人评分和短评、阅读时长、词汇收藏及人工翻译校正。'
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
      if (model.personalData?.unavailableReason case final reason?)
        {'label': reason},
      if ((model.personalData?.untrackedCorrections ?? 0) > 0)
        {'label': personalDataUntrackedCorrectionsNotice},
      for (final line in _statusLines(model)) {'label': line},
      if (model.personalData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'personalDataConflicts',
          'label': '检查个人资料冲突…',
          'enabled': !model.busy,
        },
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
    while (context.mounted) {
      late final CNNativePanel panel;
      panel = CNNativePanel(
        title: _title,
        items: contents(),
        parentSettings: parentSettings,
        onAction: (id, _) async {
          if (id == 'personalDataConflicts' || id == 'readingDataConflicts') {
            if (!model.busy) await panel.close(id);
            return;
          }
          final action = _Action.values.firstWhere(
            (action) => action.name == id,
          );
          if (action.available(model)) await action.run(model);
        },
      );
      void refresh() => unawaited(panel.update(contents()));
      model.addListener(refresh);
      final String? result;
      try {
        result = await panel.show();
      } finally {
        model.removeListener(refresh);
      }
      if (!context.mounted) return;
      if (result == 'personalDataConflicts') {
        final data = model.personalData;
        if (data != null) {
          await showPersonalDataConflicts(
            context,
            data,
            parentSettings: parentSettings,
            canResolve: () =>
                !model.busy && identical(model.personalData, data),
          );
        }
      } else if (result == 'readingDataConflicts') {
        final data = model.readingData;
        if (data != null) {
          await showReadingDataConflicts(
            context,
            data,
            parentSettings: parentSettings,
            canResolve: () => !model.busy && identical(model.readingData, data),
          );
        }
      } else {
        return;
      }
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
                if (model.personalData?.unavailableReason case final reason?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(reason),
                  ),
                if ((model.personalData?.untrackedCorrections ?? 0) > 0)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(personalDataUntrackedCorrectionsNotice),
                  ),
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(_statusLines(model).join('\n')),
                ),
                if (model.personalData?.conflicts.isNotEmpty == true)
                  TextButton(
                    onPressed: model.busy
                        ? null
                        : () async {
                            final data = model.personalData!;
                            await showPersonalDataConflicts(
                              context,
                              data,
                              canResolve: () =>
                                  !model.busy &&
                                  identical(model.personalData, data),
                            );
                          },
                    child: const Text('检查个人资料冲突…'),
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
