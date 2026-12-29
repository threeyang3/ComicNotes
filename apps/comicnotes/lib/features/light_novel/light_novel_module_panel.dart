import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'light_novel_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get _moduleDescription => tr('按系列与卷册整理轻小说，区分语言、译本和修订版，保存文字摘录与段落笔记。');
String get _installationDescription => tr(
  '这是随漫笺提供的内置可选模块，启用时完成本机配置，无需额外下载。'
  '停用或移除入口会保留书籍、版本信息和笔记，重新启用后恢复。',
);

Future<void> showLightNovelModulePanel(
  BuildContext context,
  LightNovelStore store, {
  bool parentSettings = false,
}) async {
  if (parentSettings && CNNativeForms.available) {
    String? error;
    late final CNNativePanel panel;
    List<Map<String, Object?>> items() => [
      {'type': 'heading', 'label': tr('轻小说模块')},
      {'label': _moduleDescription},
      {'label': _installationDescription},
      {'label': _moduleStatus(store)},
      if (store.loadError != null) {'label': tr('模块资料未能读取，已暂停写入以保留原文件。')},
      if (error != null) {'label': error},
      {
        'type': 'button',
        'id': store.enabled ? 'disable' : 'enable',
        'label': store.enabled ? tr('停用模块') : tr('启用轻小说模块'),
        'enabled': store.loadError == null,
      },
      if (store.installed)
        {
          'type': 'button',
          'id': 'uninstall',
          'label': tr('移除模块入口，保留资料'),
          'enabled': store.loadError == null,
        },
    ];
    panel = CNNativePanel(
      title: tr('可选模块'),
      parentSettings: true,
      items: items(),
      onAction: (id, _) async {
        try {
          _mutateModule(store, id);
          error = null;
        } catch (_) {
          error = tr('模块设置未能保存，请检查本机存储权限。');
        }
        await panel.update(items());
      },
    );
    await panel.show();
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _ModuleDialog(store),
  );
}

String _moduleStatus(LightNovelStore store) => store.enabled
    ? tr('已启用 · 系列、卷册与文字笔记入口可用')
    : store.installed
    ? tr('已停用 · 阅读资料已保留')
    : tr('未启用');

void _mutateModule(LightNovelStore store, String action) {
  switch (action) {
    case 'enable':
      store.installed ? store.enable() : store.install();
    case 'disable':
      store.disable();
    case 'uninstall':
      store.uninstall();
  }
}

class _ModuleDialog extends StatefulWidget {
  const _ModuleDialog(this.store);
  final LightNovelStore store;

  @override
  State<_ModuleDialog> createState() => _ModuleDialogState();
}

class _ModuleDialogState extends State<_ModuleDialog> {
  String? _error;

  void _change(String action) {
    try {
      _mutateModule(widget.store, action);
      setState(() => _error = null);
    } catch (_) {
      setState(() => _error = tr('模块设置未能保存，请检查本机存储权限。'));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => CNDialog(
      maxWidth: 460,
      title: Text(tr('轻小说模块')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_moduleDescription),
          const SizedBox(height: 16),
          Text(_installationDescription),
          const SizedBox(height: 16),
          Text(_moduleStatus(widget.store)),
          if (widget.store.loadError != null) ...[
            const SizedBox(height: 12),
            Text(tr('模块资料未能读取，已暂停写入以保留原文件。请检查或恢复完整备份。')),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: widget.store.loadError != null
                ? null
                : () => _change(widget.store.enabled ? 'disable' : 'enable'),
            icon: CNSystemSymbol(
              widget.store.enabled ? 'pause' : 'books.vertical',
              fallback: widget.store.enabled
                  ? CupertinoIcons.pause
                  : CupertinoIcons.book,
              size: 16,
            ),
            label: Text(widget.store.enabled ? tr('停用模块') : tr('启用轻小说模块')),
          ),
          if (widget.store.installed)
            TextButton(
              onPressed: widget.store.loadError != null
                  ? null
                  : () => _change('uninstall'),
              child: Text(tr('移除模块入口，保留资料')),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('完成')),
        ),
      ],
    ),
  );
}
