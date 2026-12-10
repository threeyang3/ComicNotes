import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';

import 'translation_configuration.dart';
import 'translation_settings.dart';

Future<void> showOnlineTranslationSettingsDialog(
  BuildContext context, {
  required TranslationSettings initialSettings,
  required Future<bool> Function() hasSavedKey,
  required Future<void> Function(OnlineTranslationConfiguration) onSave,
  String? loadWarning,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _OnlineTranslationSettingsDialog(
    initialSettings: initialSettings,
    hasSavedKey: hasSavedKey,
    onSave: onSave,
    loadWarning: loadWarning,
  ),
);

String _operationError(Object error) => error is TranslationFailure
    ? error.message
    : tr('设置未能保存，请检查服务地址、密钥和本机存储后重试。');

class _OnlineTranslationSettingsDialog extends StatefulWidget {
  const _OnlineTranslationSettingsDialog({
    required this.initialSettings,
    required this.hasSavedKey,
    required this.onSave,
    this.loadWarning,
  });
  final TranslationSettings initialSettings;
  final Future<bool> Function() hasSavedKey;
  final Future<void> Function(OnlineTranslationConfiguration) onSave;
  final String? loadWarning;

  @override
  State<_OnlineTranslationSettingsDialog> createState() =>
      _OnlineTranslationSettingsDialogState();
}

class _OnlineTranslationSettingsDialogState
    extends State<_OnlineTranslationSettingsDialog> {
  late final _endpoint = TextEditingController(
    text: widget.initialSettings.endpoint,
  );
  late final _model = TextEditingController(text: widget.initialSettings.model);
  final _key = TextEditingController();
  late final _translationPrompt = TextEditingController(
    text: widget.initialSettings.translationPrompt,
  );
  late final _explanationPrompt = TextEditingController(
    text: widget.initialSettings.explanationPrompt,
  );
  bool _hasSavedKey = false;
  bool _checkingKey = true;
  int _keyGeneration = 0;
  bool _obscureKey = true;
  bool _saving = false;
  String? _error;

  bool get _endpointChanged =>
      _endpoint.text.trim() != widget.initialSettings.endpoint.trim();

  @override
  void initState() {
    super.initState();
    unawaited(_checkSavedKey());
  }

  Future<void> _checkSavedKey() async {
    final generation = ++_keyGeneration;
    try {
      final hasKey = await widget.hasSavedKey();
      if (mounted && generation == _keyGeneration) {
        setState(() => _hasSavedKey = hasKey);
      }
    } catch (_) {
      if (mounted && generation == _keyGeneration) {
        setState(() => _error = tr('暂时无法读取密钥状态，请重试或重新填写。'));
      }
    } finally {
      if (mounted && generation == _keyGeneration) {
        setState(() => _checkingKey = false);
      }
    }
  }

  @override
  void dispose() {
    _keyGeneration++;
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    _translationPrompt.dispose();
    _explanationPrompt.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _save() async {
    if (_saving || _checkingKey) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        OnlineTranslationConfiguration(
          endpoint: _endpoint.text.trim(),
          model: _model.text.trim(),
          apiKey: _key.text.trim().isEmpty ? null : _key.text.trim(),
          translationPrompt: _translationPrompt.text,
          explanationPrompt: _explanationPrompt.text,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = _operationError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteSavedKey() async {
    if (_saving || _checkingKey) return;
    _keyGeneration++;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        OnlineTranslationConfiguration(
          endpoint: widget.initialSettings.endpoint,
          model: widget.initialSettings.model,
          deleteKey: true,
          translationPrompt: widget.initialSettings.translationPrompt,
          explanationPrompt: widget.initialSettings.explanationPrompt,
        ),
      );
      if (mounted) {
        setState(() {
          _hasSavedKey = false;
          _key.clear();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _operationError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final keyHint = _checkingKey
        ? tr('正在检查已保存的密钥…')
        : _endpointChanged
        ? tr('修改服务地址后请重新填写密钥。')
        : _hasSavedKey
        ? tr('已保存密钥；留空保留，填写则替换。')
        : tr('密钥将保存在此设备的安全存储中。');
    return PopScope(
      canPop: !_saving,
      child: CNDialog(
        title: Text(tr('AI 翻译与讲解设置')),
        maxWidth: 620,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.loadWarning case final warning?) ...[
              Text(
                warning,
                style: TextStyle(fontSize: 12, color: palette.warning),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              tr(
                'DeepSeek 或兼容 Chat Completions 的 AI 服务。只发送选定文字、可编辑的上下文和提示词；服务可能收费。保存配置不会发起请求。',
              ),
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('translation-deepseek-preset'),
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _endpoint.text = DeepSeekPreset.endpoint;
                        _model.text = DeepSeekPreset.model;
                        _error = null;
                      }),
                icon: const Icon(CupertinoIcons.sparkles, size: 16),
                label: Text(tr('使用 DeepSeek 预设')),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('translation-online-endpoint'),
              controller: _endpoint,
              enabled: !_saving,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: tr('完整接口地址'),
                hintText: tr('https://服务地址/v1/chat/completions'),
                helperText: tr('使用 HTTPS；本机服务可使用 localhost HTTP。'),
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('translation-online-model'),
              controller: _model,
              enabled: !_saving,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: tr('模型名称'),
                helperText: tr('填写服务提供方给出的模型标识。'),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => _clearError(),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('translation-online-key'),
              controller: _key,
              enabled: !_saving,
              obscureText: _obscureKey,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'API Key',
                helperText: keyHint,
                helperMaxLines: 3,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _obscureKey ? tr('显示密钥') : tr('隐藏密钥'),
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  icon: Icon(
                    _obscureKey ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
                    size: 18,
                  ),
                ),
              ),
              onChanged: (_) => _clearError(),
            ),
            if (_hasSavedKey && !_endpointChanged)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _saving || _checkingKey ? null : _deleteSavedKey,
                  child: Text(tr('删除已保存密钥')),
                ),
              ),
            const SizedBox(height: 10),
            ExpansionTile(
              key: const ValueKey('translation-prompt-settings'),
              tilePadding: EdgeInsets.zero,
              title: Text(tr('翻译与讲解提示词')),
              subtitle: Text(tr('调整语气、翻译风格和讲解重点')),
              children: [
                TextField(
                  key: const ValueKey('translation-prompt'),
                  controller: _translationPrompt,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: TranslationPrompts.maximumCharacters,
                  decoration: InputDecoration(
                    labelText: tr('翻译提示词'),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => _clearError(),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _saving
                        ? null
                        : () {
                            _translationPrompt.text =
                                TranslationPrompts.defaultTranslation;
                            _clearError();
                          },
                    child: Text(tr('恢复内置翻译提示词')),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('explanation-prompt'),
                  controller: _explanationPrompt,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: TranslationPrompts.maximumCharacters,
                  decoration: InputDecoration(
                    labelText: tr('讲解提示词'),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => _clearError(),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _saving
                        ? null
                        : () {
                            _explanationPrompt.text =
                                TranslationPrompts.defaultExplanation;
                            _clearError();
                          },
                    child: Text(tr('恢复内置讲解提示词')),
                  ),
                ),
                Text(tr('修改提示词后，重新翻译或查询会使用新设置。人工修订和已收藏的生词不会被改写。')),
                const SizedBox(height: 10),
              ],
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_saving) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: _saving || _checkingKey ? null : _save,
            child: Text(_saving ? tr('正在保存…') : tr('保存配置')),
          ),
        ],
      ),
    );
  }
}
