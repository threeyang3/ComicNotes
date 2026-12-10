import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';

import 'translation_configuration.dart';
import 'translation_settings.dart';

Future<void> showDeepLSettingsDialog(
  BuildContext context, {
  required TranslationSettings initialSettings,
  required Future<bool> Function(String endpoint) hasSavedKey,
  required Future<void> Function(DeepLTranslationConfiguration) onSave,
  String? loadWarning,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _DeepLSettingsDialog(
    initialSettings: initialSettings,
    hasSavedKey: hasSavedKey,
    onSave: onSave,
    loadWarning: loadWarning,
  ),
);

class _DeepLSettingsDialog extends StatefulWidget {
  const _DeepLSettingsDialog({
    required this.initialSettings,
    required this.hasSavedKey,
    required this.onSave,
    this.loadWarning,
  });

  final TranslationSettings initialSettings;
  final Future<bool> Function(String endpoint) hasSavedKey;
  final Future<void> Function(DeepLTranslationConfiguration) onSave;
  final String? loadWarning;

  @override
  State<_DeepLSettingsDialog> createState() => _DeepLSettingsDialogState();
}

class _DeepLSettingsDialogState extends State<_DeepLSettingsDialog> {
  late String _endpoint = TranslationSettings.canonicalDeepLEndpoint(
    widget.initialSettings.deeplEndpoint,
  );
  final _key = TextEditingController();
  bool _hasSavedKey = false;
  bool _checkingKey = true;
  bool _saving = false;
  int _keyGeneration = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_checkSavedKey());
  }

  Future<void> _checkSavedKey() async {
    final generation = ++_keyGeneration;
    try {
      final saved = await widget.hasSavedKey(_endpoint);
      if (mounted && generation == _keyGeneration) {
        setState(() => _hasSavedKey = saved);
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

  bool _obscureKey = true;

  void _selectEndpoint(String? endpoint) {
    if (endpoint == null || endpoint == _endpoint || _saving) return;
    setState(() {
      _endpoint = endpoint;
      _key.clear();
      _hasSavedKey = false;
      _checkingKey = true;
      _error = null;
    });
    unawaited(_checkSavedKey());
  }

  Future<void> _save({bool deleteKey = false}) async {
    if (_saving || _checkingKey) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        DeepLTranslationConfiguration(
          endpoint: _endpoint,
          apiKey: deleteKey || _key.text.trim().isEmpty
              ? null
              : _key.text.trim(),
          deleteKey: deleteKey,
        ),
      );
      if (!mounted) return;
      if (deleteKey) {
        setState(() {
          _hasSavedKey = false;
          _key.clear();
        });
      } else {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is TranslationFailure
              ? error.message
              : tr('DeepL 设置未能保存，请检查密钥和本机存储后重试。');
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _keyGeneration++;
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return PopScope(
      canPop: !_saving,
      child: CNDialog(
        title: Text(tr('DeepL 翻译设置')),
        maxWidth: 540,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.loadWarning case final warning?) ...[
              Text(warning, style: TextStyle(color: palette.warning)),
              const SizedBox(height: 10),
            ],
            Text(
              tr(
                '需要 DeepL API 密钥，额度与费用由 DeepL 账户决定。仅发送选定日文文字，不发送漫画图片、上下文或 AI 提示词。保存设置不会发起翻译，也不会切换当前服务。',
              ),
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            CNDropdownButtonFormField<String>(
              key: const ValueKey('translation-deepl-endpoint'),
              initialValue: _endpoint,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: tr('API 类型'),
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: DeepLTranslationProvider.apiEndpoint,
                  child: Text(tr('标准 API')),
                ),
                const DropdownMenuItem(
                  value: DeepLTranslationProvider.freeApiEndpoint,
                  child: Text('API Free'),
                ),
              ],
              onChanged: _saving ? null : _selectEndpoint,
            ),
            const SizedBox(height: 8),
            SelectableText(
              _endpoint,
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('translation-deepl-key'),
              controller: _key,
              enabled: !_saving,
              obscureText: _obscureKey,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: 'DeepL API Key',
                helperText: _checkingKey
                    ? tr('正在检查此 API 地址的密钥…')
                    : _hasSavedKey
                    ? tr('此地址已保存密钥；留空保留，填写则替换。')
                    : tr('密钥单独保存在此设备的安全存储中。'),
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
            ),
            if (_hasSavedKey)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _saving || _checkingKey
                      ? null
                      : () => _save(deleteKey: true),
                  child: Text(tr('删除此地址的密钥')),
                ),
              ),
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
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
