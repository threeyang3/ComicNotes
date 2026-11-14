import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_settings.dart';

Future<void> showAgentSettings(BuildContext context, AgentSettings settings) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AgentSettingsPanel(settings),
    );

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
    final adapter = _adapterPath.text.trim();
    final node = _nodeCommand.text.trim();
    if (!adapter.startsWith('/') ||
        node.isEmpty ||
        [
          adapter,
          node,
        ].any((s) => s.runes.any((rune) => rune < 32 || rune == 127))) {
      setState(() => _message = '请输入适配器的绝对路径与 Node 命令。');
      return;
    }
    try {
      await Clipboard.setData(
        ClipboardData(
          text: widget.settings.codexConfiguration(
            adapterPath: adapter,
            nodeCommand: node,
          ),
        ),
      );
      if (mounted) {
        setState(() => _message = '已复制。请将配置合并到本机 Codex 设置并重新连接。');
      }
    } catch (_) {
      if (mounted) setState(() => _message = '无法复制配置，请重试。');
    }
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
    final accepted = await cnConfirm(
      context,
      title: recover ? '重新授权本机 Agent？' : '撤销旧 Agent 凭据？',
      message:
          '仅重新生成本机 Agent 连接凭据，不修改书库、网盘账号或下载。'
          '现有客户端需要复制新配置后重新连接。',
      confirm: recover ? '重新授权并启用' : '撤销并生成新凭据',
    );
    if (!mounted || !accepted || settings.busy) return;
    setState(() => _message = null);
    if (recover) {
      await settings.reauthorize();
    } else {
      await settings.revoke();
    }
    if (mounted && settings.error == null) {
      setState(() => _message = '新凭据已生效。请复制新配置并重新连接 MCP 客户端。');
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
                  subtitle: Text(
                    settings.enabled
                        ? '正在监听 ${settings.endpoint}'
                        : settings.configured
                        ? '接入未启动，需恢复授权或检查本机端口'
                        : '接入已关闭',
                  ),
                  value: settings.configured,
                  onChanged: settings.busy
                      ? null
                      : (enabled) {
                          setState(() => _message = null);
                          settings.setEnabled(enabled);
                        },
                ),
                if (settings.lastAuthenticatedAt case final seen?)
                  Text(
                    '最近连接 ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(seen))}',
                  ),
                const SizedBox(height: 8),
                const Text(
                  '本机凭据允许客户端读取和编辑当前资料库，包括笔记正文、阅读进度和评价，也可使用已连接的网盘。请仅授权你信任的客户端。',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _adapterPath,
                  decoration: InputDecoration(
                    labelText: '适配器脚本绝对路径',
                    hintText: '/…/tools/manjian_mcp/server.mjs',
                    suffixIcon: IconButton(
                      onPressed: _selectAdapter,
                      tooltip: '选择脚本',
                      icon: const Icon(Icons.folder_open_outlined),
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
