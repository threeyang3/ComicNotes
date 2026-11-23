import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'agent_settings.dart';

const _accessHelp =
    '本机凭据允许客户端读取和编辑当前资料库，包括笔记正文、阅读进度和评价，也可使用已连接的网盘。请仅授权你信任的客户端。';
const _adapterHint = '/…/tools/manjian_mcp/server.mjs';
const _newCredentialMessage = '新凭据已生效。请复制新配置并重新连接 MCP 客户端。';

String _agentStatus(AgentSettings settings) => settings.enabled
    ? '正在监听 ${settings.endpoint}'
    : settings.configured
    ? '接入未启动，需恢复授权或检查本机端口'
    : '接入已关闭';

String _lastConnection(BuildContext context, DateTime seen) =>
    '最近连接 ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(seen))}';

Future<String> _copyConfig(
  AgentSettings settings,
  String adapterPath,
  String nodeCommand,
) async {
  final adapter = adapterPath.trim();
  final node = nodeCommand.trim();
  if (!p.isAbsolute(adapter) ||
      node.isEmpty ||
      [
        adapter,
        node,
      ].any((s) => s.runes.any((rune) => rune < 32 || rune == 127))) {
    return '请输入适配器的绝对路径与 Node 命令。';
  }
  try {
    await Clipboard.setData(
      ClipboardData(
        text: settings.codexConfiguration(
          adapterPath: adapter,
          nodeCommand: node,
        ),
      ),
    );
    return '已复制。请将配置合并到本机 Codex 设置并重新连接。';
  } catch (_) {
    return '无法复制配置，请重试。';
  }
}

Future<bool> _confirmCredential(
  BuildContext context,
  bool recover, {
  bool parentSettings = false,
}) => cnConfirm(
  context,
  title: recover ? '重新授权本机 Agent？' : '撤销旧 Agent 凭据？',
  message: '重新生成本机 Agent 连接凭据。现有客户端需要复制新配置后重新连接。',
  confirm: recover ? '重新授权并启用' : '撤销并生成新凭据',
  parentSettings: parentSettings,
);

Future<void> showAgentSettings(
  BuildContext context,
  AgentSettings settings, {
  bool parentSettings = false,
}) async {
  if (!parentSettings || !CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      builder: (_) => _AgentSettingsPanel(settings),
    );
    return;
  }
  var adapterPath = '';
  var nodeCommand = 'node';
  var formRevision = 0;
  String? message;
  late final CNNativePanel panel;
  List<Map<String, Object?>> items() => [
    {
      'type': 'toggle',
      'id': 'enabled',
      'label': '允许本机 Agent 接入',
      'value': settings.configured,
      'enabled': !settings.busy,
    },
    {'label': _agentStatus(settings)},
    if (settings.lastAuthenticatedAt case final seen?)
      {'label': _lastConnection(context, seen)},
    {'label': _accessHelp},
    {
      'type': 'field',
      'id': 'adapter',
      'label': '适配器脚本绝对路径',
      'value': adapterPath,
      'placeholder': _adapterHint,
      'draftKey': 'agent-$formRevision',
    },
    {
      'type': 'field',
      'id': 'node',
      'label': 'Node 命令或绝对路径',
      'value': nodeCommand,
    },
    {
      'type': 'buttonRow',
      'buttons': [
        {'id': 'pick', 'label': '选择脚本…', 'submitFields': true},
        {
          'id': 'copy',
          'label': '复制 Codex 配置',
          'submitFields': true,
          'enabled': settings.enabled && !settings.busy,
        },
      ],
    },
    if (settings.error ?? message case final status?) {'label': status},
    {
      'type': 'button',
      'id': 'credential',
      'label': settings.enabled ? '撤销旧凭据…' : '重新授权并启用…',
      'enabled': !settings.busy,
    },
  ];
  panel = CNNativePanel(
    title: 'Agent 接入',
    items: items(),
    parentSettings: true,
    onAction: (id, value) async {
      if (settings.busy || !context.mounted) return;
      if (value is Map) {
        adapterPath = value['adapter'] as String? ?? adapterPath;
        nodeCommand = value['node'] as String? ?? nodeCommand;
      }
      switch (id) {
        case 'enabled' when value is bool:
          message = null;
          await settings.setEnabled(value);
        case 'pick':
          try {
            if (await panel.file('选择脚本', extension: 'mjs')
                case final selected?) {
              adapterPath = selected;
              formRevision++;
            }
          } catch (_) {
            message = '无法选择适配器，请输入路径。';
          }
        case 'copy' when settings.enabled:
          message = await _copyConfig(settings, adapterPath, nodeCommand);
        case 'credential':
          final recover = !settings.enabled;
          if (!await _confirmCredential(
                context,
                recover,
                parentSettings: true,
              ) ||
              !context.mounted ||
              settings.busy) {
            return;
          }
          message = null;
          if (recover) {
            await settings.reauthorize();
          } else {
            await settings.revoke();
          }
          if (settings.error == null) message = _newCredentialMessage;
      }
      if (context.mounted) await panel.update(items());
    },
  );
  void refresh() {
    if (context.mounted) unawaited(panel.update(items()));
  }

  settings.addListener(refresh);
  try {
    await panel.show();
  } finally {
    settings.removeListener(refresh);
  }
}

class _AgentSettingsPanel extends StatefulWidget {
  const _AgentSettingsPanel(this.settings);

  final AgentSettings settings;

  @override
  State<_AgentSettingsPanel> createState() => _AgentSettingsPanelState();
}

class _AgentSettingsPanelState extends State<_AgentSettingsPanel> {
  final _nodeCommand = TextEditingController(text: 'node');
  final _adapterPath = TextEditingController();
  String? _message;

  Future<void> _copyConfiguration() async {
    final message = await _copyConfig(
      widget.settings,
      _adapterPath.text,
      _nodeCommand.text,
    );
    if (mounted) setState(() => _message = message);
  }

  Future<void> _selectAdapter() async {
    try {
      final selected = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'MCP 适配器', extensions: ['mjs']),
        ],
      );
      if (mounted && selected != null) _adapterPath.text = selected.path;
    } catch (_) {
      if (mounted) setState(() => _message = '无法选择适配器，请输入路径。');
    }
  }

  Future<void> _replaceCredential() async {
    final settings = widget.settings;
    final recover = !settings.enabled;
    final accepted = await _confirmCredential(context, recover);
    if (!mounted || !accepted || settings.busy) return;
    setState(() => _message = null);
    if (recover) {
      await settings.reauthorize();
    } else {
      await settings.revoke();
    }
    if (mounted && settings.error == null) {
      setState(() => _message = _newCredentialMessage);
    }
  }

  @override
  void dispose() {
    _nodeCommand.dispose();
    _adapterPath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final settings = widget.settings;
      return CNDialog(
        title: const Text('Agent 接入'),
        content: SizedBox(
          width: 470,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CNSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许本机 Agent 接入'),
                  subtitle: Text(_agentStatus(settings)),
                  value: settings.configured,
                  onChanged: settings.busy
                      ? null
                      : (enabled) {
                          setState(() => _message = null);
                          settings.setEnabled(enabled);
                        },
                ),
                if (settings.lastAuthenticatedAt case final seen?)
                  Text(_lastConnection(context, seen)),
                const SizedBox(height: 8),
                const Text(_accessHelp),
                const SizedBox(height: 14),
                TextField(
                  controller: _adapterPath,
                  decoration: InputDecoration(
                    labelText: '适配器脚本绝对路径',
                    hintText:
                        Theme.of(context).platform == TargetPlatform.windows
                        ? r'D:\…\manjian_mcp\server.mjs'
                        : _adapterHint,
                    suffixIcon: IconButton(
                      onPressed: _selectAdapter,
                      tooltip: '选择脚本',
                      icon: const Icon(CupertinoIcons.folder_open, size: 18),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _nodeCommand,
                  decoration: const InputDecoration(labelText: 'Node 命令或绝对路径'),
                ),
                if (settings.error ?? _message case final message?) ...[
                  const SizedBox(height: 12),
                  Text(message),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: settings.busy ? null : _replaceCredential,
            child: Text(settings.enabled ? '撤销旧凭据' : '重新授权并启用'),
          ),
          FilledButton.tonal(
            onPressed: settings.enabled && !settings.busy
                ? _copyConfiguration
                : null,
            child: const Text('复制 Codex 配置'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ],
      );
    },
  );
}
