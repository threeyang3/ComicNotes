import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/remote_folder_picker.dart';
import '../sources/sources_controller.dart';
import 'nutstore_sync.dart';

const _title = '坚果云同步';
const _scope = '同步笔记、截图、书库与阅读进度，以及来源账号配置。在新设备上仍需连接网盘账号。';
const _help = '选择坚果云中的专用文件夹。要在多台设备间同步，请在每台设备选择同一个文件夹。';

String _status(NutstoreSyncController model) {
  if (model.busy) return '正在同步…';
  if (model.target == null) return '尚未启用';
  final last = model.lastSyncedAt;
  if (last == null) return '已配置同步目录';
  String two(int value) => value.toString().padLeft(2, '0');
  return '最近同步 ${last.month} 月 ${last.day} 日 ${two(last.hour)}:${two(last.minute)}';
}

Future<void> showNutstoreSyncPanel(
  BuildContext context,
  NutstoreSyncController model, {
  required SourcesController sources,
}) async {
  while (context.mounted && await _showOptions(context, model)) {
    if (!context.mounted) return;
    final destination = await chooseRemoteFolder(
      context,
      sources: sources,
      title: '选择同步目录',
      provider: '坚果云',
      accepts: model.canChooseFolder,
      allowCreate: true,
    );
    if (destination == null || !context.mounted) continue;
    final confirmed = await cnConfirm(
      context,
      title: '使用此目录同步？',
      message: '同步数据将写入「${destination.displayPath}」下的 Manjian Sync 文件夹。',
      confirm: '启用同步',
    );
    if (!confirmed || !context.mounted) continue;
    try {
      destination.binding.check();
      await model.chooseFolder(
        destination.binding.source.id,
        destination.folder.locator,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设置未完成，请检查坚果云连接。')));
      }
    }
  }
}

Future<bool> _showOptions(
  BuildContext context,
  NutstoreSyncController model,
) async {
  if (CNNativeForms.available) {
    List<Map<String, Object?>> content() => [
      {'label': _scope},
      if (model.target case final target?)
        {'type': 'heading', 'label': '${target.displayPath} · Manjian Sync'}
      else
        {'label': _help},
      {'label': _status(model)},
      if (model.message case final message?) {'label': message},
      if (model.target != null)
        {
          'type': 'button',
          'id': 'sync',
          'label': '立即同步',
          'enabled': !model.busy,
        },
      {
        'type': 'button',
        'id': 'choose',
        'label': model.target == null ? '选择同步目录…' : '更改同步目录…',
        'enabled': !model.busy,
      },
      if (model.target != null)
        {
          'type': 'button',
          'id': 'disable',
          'label': '停用坚果云同步',
          'enabled': !model.busy,
        },
    ];
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: _title,
      items: content(),
      onAction: (id, _) async {
        switch (id) {
          case 'sync':
            await model.syncNow();
          case 'choose':
            await panel.close('choose');
          case 'disable':
            await model.disable();
        }
      },
    );
    void refresh() => unawaited(panel.update(content()));
    model.addListener(refresh);
    try {
      return await panel.show() == 'choose';
    } finally {
      model.removeListener(refresh);
    }
  }

  final browse = await showDialog<bool>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => CNDialog(
        title: const Text(_title),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(_scope),
              const SizedBox(height: 12),
              if (model.target case final target?)
                SelectableText('${target.displayPath} · Manjian Sync')
              else
                const Text(_help),
              const SizedBox(height: 8),
              Semantics(liveRegion: true, child: Text(_status(model))),
              if (model.message case final message?) Text(message),
              if (model.target != null)
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: model.busy ? null : model.syncNow,
                      child: const Text('立即同步'),
                    ),
                    TextButton(
                      onPressed: model.busy ? null : model.disable,
                      child: const Text('停用坚果云同步'),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
          TextButton(
            onPressed: model.busy ? null : () => Navigator.pop(context, true),
            child: Text(model.target == null ? '选择同步目录…' : '更改同步目录…'),
          ),
        ],
      ),
    ),
  );
  return browse == true;
}
