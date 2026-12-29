import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../settings/remote_folder_picker.dart';
import '../sources/sources_controller.dart';
import 'drive_conflict_dialog.dart';
import '../settings/sync_settings_status.dart';
import 'nutstore_sync.dart';
import 'personal_data_conflict_dialog.dart';
import 'reading_data_conflict_dialog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get _title => tr('坚果云同步');
String get _scope => tr(
  '同步笔记、截图、书库与阅读进度、个人评分和短评、阅读时长、词汇收藏及人工翻译校正，以及来源账号配置。'
  '也会同步 OPDS 服务名称、目录地址和个人阅读记录。密码留在本机，新设备需重新连接网盘和自建书库。',
);
String get _help => tr('选择坚果云中的专用文件夹。要在多台设备间同步，请在每台设备选择同一个文件夹。');

enum _SyncAction {
  chooseDirectory,
  chooseIncrementalDirectory,
  migrateToIncremental,
  reviewNoteConflicts,
  reviewOrganizationConflicts,
  reviewReadingDataConflicts,
  reviewPersonalDataConflicts,
}

List<String> _status(NutstoreSyncController model) => [
  if (model.busy)
    tr('正在同步…')
  else if (model.target == null)
    tr('尚未启用')
  else if (!model.canSyncNow)
    tr('等待连接')
  else if (model.lastSuccessfulSyncAt == null && model.message == null)
    tr('已配置同步目录'),
  if (model.target != null) ...nutstoreSettingsStatus(model).details,
];

Future<void> showNutstoreSyncPanel(
  BuildContext context,
  NutstoreSyncController model, {
  required SourcesController sources,
  bool parentSettings = false,
}) async {
  while (true) {
    if (!context.mounted) return;
    final action = await _showOptions(
      context,
      model,
      parentSettings: parentSettings,
    );
    if (action == null || !context.mounted) return;
    if (action == _SyncAction.reviewPersonalDataConflicts) {
      final data = model.personalData;
      if (data != null) {
        await showPersonalDataConflicts(
          context,
          data,
          parentSettings: parentSettings,
          canResolve: () => !model.busy && identical(model.personalData, data),
        );
      }
      continue;
    }
    if (action == _SyncAction.reviewReadingDataConflicts) {
      final data = model.readingData;
      if (data != null) {
        await showReadingDataConflicts(
          context,
          data,
          parentSettings: parentSettings,
          canResolve: () => !model.busy,
        );
      }
      continue;
    }
    if (action == _SyncAction.reviewNoteConflicts) {
      await reviewDriveNoteConflicts(
        context,
        model,
        parentSettings: parentSettings,
      );
      continue;
    }
    if (action == _SyncAction.reviewOrganizationConflicts) {
      await reviewDriveOrganizationConflicts(
        context,
        model,
        parentSettings: parentSettings,
      );
      continue;
    }
    if (action == _SyncAction.migrateToIncremental) {
      final target = model.target;
      if (target == null || !model.canMigrateToIncremental) continue;
      final confirmed = await cnConfirm(
        context,
        title: tr('迁移到增量同步？'),
        message: trf(
          '漫笺会读取「{displayPath}」下的兼容同步资料，建立增量基准后再切换。原同步目录会保留。\n\n请先让其他设备上传完兼容模式里的本机改动，再逐台迁移。各设备切换到增量模式后，就能继续互相同步。',
          {'displayPath': target.displayPath},
        ),
        confirm: tr('开始迁移'),
        parentSettings: parentSettings,
      );
      if (confirmed && context.mounted && identical(model.target, target)) {
        await model.migrateToIncremental();
      }
      continue;
    }
    final destination = await chooseRemoteFolder(
      context,
      sources: sources,
      title: tr('选择同步目录'),
      provider: tr('坚果云'),
      accepts: model.canChooseFolder,
      allowCreate: true,
      parentSettings: parentSettings,
    );
    if (destination == null || !context.mounted) continue;
    final incremental = action == _SyncAction.chooseIncrementalDirectory;
    final directoryName = incremental
        ? WebDavSyncStorage.incrementalDirectoryName
        : WebDavSyncStorage.compatibleDirectoryName;
    final confirmed = await cnConfirm(
      context,
      title: incremental ? tr('启用增量同步？') : tr('使用此目录同步？'),
      message: trf('同步数据将写入「{displayPath}」下的 {directoryName} 文件夹。{n}', {
        'displayPath': destination.displayPath,
        'directoryName': directoryName,
        'n': incremental
            ? tr('\n\n其他设备需要使用同一个目录和增量模式。已有兼容同步的设备可使用「迁移到增量同步」。')
            : '',
      }),
      confirm: tr('启用同步'),
      parentSettings: parentSettings,
    );
    if (!confirmed || !context.mounted) continue;
    try {
      destination.binding.check();
      await model.chooseFolder(
        destination.binding.source.id,
        destination.folder.locator,
        incremental: incremental,
      );
    } catch (_) {
      if (context.mounted) {
        await showSyncPanelError(
          context,
          tr('设置未完成，请检查坚果云连接。'),
          parentSettings: parentSettings,
        );
      }
    }
  }
}

Future<_SyncAction?> _showOptions(
  BuildContext context,
  NutstoreSyncController model, {
  required bool parentSettings,
}) async {
  if (CNNativeForms.available) {
    List<Map<String, Object?>> content() => [
      {'label': _scope},
      if (model.personalData?.unavailableReason case final reason?)
        {'label': reason},
      if ((model.personalData?.untrackedCorrections ?? 0) > 0)
        {'label': personalDataUntrackedCorrectionsNotice},
      if (model.target case final target?)
        {
          'type': 'heading',
          'label': '${target.displayPath} · ${target.syncDirectoryName}',
        }
      else
        {'label': _help},
      for (final line in _status(model)) {'label': line},
      if (model.message case final message?) {'label': message},
      if (model.personalData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'reviewPersonalDataConflicts',
          'label': tr('检查个人资料冲突…'),
          'enabled': !model.busy,
        },
      if (model.readingData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'reviewReadingDataConflicts',
          'label': tr('检查 EPUB 书签与文字笔记冲突…'),
          'enabled': !model.busy,
        },
      if (model.notes.conflicts.isNotEmpty)
        {
          'type': 'button',
          'id': 'reviewNoteConflicts',
          'label': tr('检查笔记冲突…'),
          'enabled': !model.busy,
        },
      if (model.organizationConflicts.isNotEmpty)
        {
          'type': 'button',
          'id': 'reviewOrganizationConflicts',
          'label': tr('检查书库整理冲突…'),
          'enabled': !model.busy && model.target != null,
        },
      if (model.target != null)
        {
          'type': 'button',
          'id': 'sync',
          'label': tr('立即同步'),
          'enabled': model.canSyncNow,
        },
      {
        'type': 'button',
        'id': 'choose',
        'label': tr('选择兼容同步目录…'),
        'enabled': !model.busy,
      },
      {
        'type': 'button',
        'id': model.canMigrateToIncremental ? 'migrate' : 'chooseIncremental',
        'label': model.canMigrateToIncremental
            ? tr('迁移到增量同步…')
            : tr('选择增量同步目录…'),
        'enabled': !model.busy,
      },
      if (model.target != null)
        {
          'type': 'button',
          'id': 'disable',
          'label': tr('停用坚果云同步'),
          'enabled': !model.busy,
        },
    ];
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: _title,
      items: content(),
      parentSettings: parentSettings,
      onAction: (id, _) async {
        switch (id) {
          case 'sync':
            if (model.canSyncNow) await model.syncNow();
          case 'choose':
            await panel.close(_SyncAction.chooseDirectory.name);
          case 'chooseIncremental':
            await panel.close(_SyncAction.chooseIncrementalDirectory.name);
          case 'migrate':
            await panel.close(_SyncAction.migrateToIncremental.name);
          case 'reviewReadingDataConflicts':
            await panel.close(_SyncAction.reviewReadingDataConflicts.name);
          case 'reviewPersonalDataConflicts':
            await panel.close(_SyncAction.reviewPersonalDataConflicts.name);
          case 'reviewNoteConflicts':
            await panel.close(_SyncAction.reviewNoteConflicts.name);
          case 'reviewOrganizationConflicts':
            await panel.close(_SyncAction.reviewOrganizationConflicts.name);
          case 'disable':
            await model.disable();
        }
      },
    );
    void refresh() => unawaited(panel.update(content()));
    model.addListener(refresh);
    try {
      final result = await panel.show();
      return _SyncAction.values
          .where((action) => action.name == result)
          .firstOrNull;
    } finally {
      model.removeListener(refresh);
    }
  }

  return showDialog<_SyncAction>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => CNDialog(
        title: Text(_title),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_scope),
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
              if (model.target case final target?)
                SelectableText(
                  '${target.displayPath} · ${target.syncDirectoryName}',
                )
              else
                Text(_help),
              if (model.target?.incremental == true)
                Text(tr('增量同步 · 仅与使用同一目录和模式的新版设备互通')),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(_status(model).join('\n')),
              ),
              if (model.message case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (model.personalData?.conflicts.isNotEmpty == true)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewPersonalDataConflicts,
                        ),
                  child: Text(tr('检查个人资料冲突…')),
                ),
              if (model.readingData?.conflicts.isNotEmpty == true)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewReadingDataConflicts,
                        ),
                  child: Text(tr('检查 EPUB 书签与文字笔记冲突…')),
                ),
              if (model.notes.conflicts.isNotEmpty)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewNoteConflicts,
                        ),
                  child: Text(tr('检查笔记冲突…')),
                ),
              if (model.organizationConflicts.isNotEmpty)
                TextButton(
                  onPressed: model.busy || model.target == null
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewOrganizationConflicts,
                        ),
                  child: Text(tr('检查书库整理冲突…')),
                ),
              if (model.target != null)
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: model.canSyncNow ? model.syncNow : null,
                      child: Text(tr('立即同步')),
                    ),
                    TextButton(
                      onPressed: model.busy ? null : model.disable,
                      child: Text(tr('停用坚果云同步')),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('完成')),
          ),
          TextButton(
            onPressed: model.busy
                ? null
                : () => Navigator.pop(context, _SyncAction.chooseDirectory),
            child: Text(tr('兼容同步…')),
          ),
          TextButton(
            onPressed: model.busy
                ? null
                : () => Navigator.pop(
                    context,
                    model.canMigrateToIncremental
                        ? _SyncAction.migrateToIncremental
                        : _SyncAction.chooseIncrementalDirectory,
                  ),
            child: Text(
              model.canMigrateToIncremental ? tr('迁移到增量同步…') : tr('增量同步…'),
            ),
          ),
        ],
      ),
    ),
  );
}
