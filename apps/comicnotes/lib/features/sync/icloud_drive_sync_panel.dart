import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/sync_settings_status.dart';
import 'drive_conflict_dialog.dart';
import 'icloud_drive_sync.dart';
import 'personal_data_conflict_dialog.dart';
import 'reading_data_conflict_dialog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final _title = 'iCloud Drive 同步';
final _description = tr(
  '在 Mac、iPhone 或 iPad 上选择 iCloud Drive 中的同一专用文件夹，就能同步书库资料、阅读进度、笔记、截图、'
  '个人评分和短评、阅读时长、词汇收藏及人工翻译校正。'
  '也会同步 OPDS 服务名称、目录地址和个人阅读记录。密码留在本机，漫画原件需分别导入或下载。',
);

enum _Action {
  choose('选择 iCloud Drive 文件夹…'),
  sync('立即同步'),
  disable('停用同步');

  const _Action(this._label);
  final String _label;
  String get label => tr(_label);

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
    if (model.enabled) trf('同步文件夹 {folder}', {'folder': folder}),
  if (model.blockedByNutstore) tr('请先在「管理坚果云同步」中停用坚果云同步。'),
  if (model.syncing)
    tr('正在同步…')
  else if (model.enabled)
    tr('已启用')
  else
    tr('尚未启用'),
  ...iCloudDriveSyncSettingsStatus(model).details,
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
          'label': tr('检查个人资料冲突…'),
          'enabled': !model.busy,
        },
      if (model.readingData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'readingDataConflicts',
          'label': tr('检查 EPUB 书签与文字笔记冲突…'),
          'enabled': !model.busy,
        },
      if (model.conflictResolver?.noteConflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'noteConflicts',
          'label': tr('检查笔记冲突…'),
          'enabled': !model.busy,
        },
      if (model.conflictResolver?.organizationConflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'organizationConflicts',
          'label': tr('检查书库整理冲突…'),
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
          if (const {
            'personalDataConflicts',
            'readingDataConflicts',
            'noteConflicts',
            'organizationConflicts',
          }.contains(id)) {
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
      if (result == 'noteConflicts' || result == 'organizationConflicts') {
        final resolver = model.conflictResolver;
        if (resolver != null && !model.busy) {
          final review = result == 'noteConflicts'
              ? reviewDriveNoteConflicts
              : reviewDriveOrganizationConflicts;
          await review(context, resolver, parentSettings: parentSettings);
        }
      } else if (result == 'personalDataConflicts') {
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
        title: Text(_title),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_description),
                if (model.personalData?.unavailableReason case final reason?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(reason),
                  ),
                if ((model.personalData?.untrackedCorrections ?? 0) > 0)
                  Padding(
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
                    child: Text(tr('检查个人资料冲突…')),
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
                    child: Text(tr('检查 EPUB 书签与文字笔记冲突…')),
                  ),
                if (model.conflictResolver case final resolver?) ...[
                  if (resolver.noteConflicts.isNotEmpty)
                    TextButton(
                      onPressed: model.busy
                          ? null
                          : () => reviewDriveNoteConflicts(
                              context,
                              resolver,
                              parentSettings: false,
                            ),
                      child: Text(tr('检查笔记冲突…')),
                    ),
                  if (resolver.organizationConflicts.isNotEmpty)
                    TextButton(
                      onPressed: model.busy
                          ? null
                          : () => reviewDriveOrganizationConflicts(
                              context,
                              resolver,
                              parentSettings: false,
                            ),
                      child: Text(tr('检查书库整理冲突…')),
                    ),
                ],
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
            child: Text(tr('完成')),
          ),
        ],
      ),
    ),
  );
}
