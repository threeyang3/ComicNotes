import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'privacy_space_controller.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<bool> unlockPrivacySpace(
  BuildContext context,
  PrivacySpaceController privacy,
) async {
  if (privacy.unlocked) return true;
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PrivacyDialog(privacy: privacy),
  );
  return accepted == true && privacy.unlocked;
}

class _PrivacyDialog extends StatefulWidget {
  const _PrivacyDialog({required this.privacy});

  final PrivacySpaceController privacy;

  @override
  State<_PrivacyDialog> createState() => _PrivacyDialogState();
}

class _PrivacyDialogState extends State<_PrivacyDialog> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  final _recovery = TextEditingController();
  bool _recovering = false;
  bool _busy = false;
  String? _newRecoveryCode;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    _recovery.dispose();
    super.dispose();
  }

  void _changeMode() {
    _pin.clear();
    _confirm.clear();
    _recovery.clear();
    setState(() {
      _recovering = !_recovering;
      _error = null;
    });
  }

  Future<void> _submit() async {
    final privacy = widget.privacy;
    final pin = _pin.text;
    final settingUp = !privacy.configured;
    if (_busy || privacy.unavailable) return;
    if (!isPrivacyPin(pin)) {
      setState(() => _error = tr('请输入 6 到 12 位数字。'));
      return;
    }
    if ((settingUp || _recovering) && pin != _confirm.text) {
      setState(() => _error = tr('两次输入的 PIN 不一致。'));
      return;
    }
    if (settingUp && _newRecoveryCode == null) {
      setState(() {
        _error = null;
        _newRecoveryCode = createPrivacyRecoveryCode();
      });
      return;
    }
    if (privacy.retryDelay > Duration.zero) {
      setState(() => _error = tr('尝试次数过多，请稍后再试。'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final accepted = settingUp
          ? await privacy.setup(pin, _newRecoveryCode!)
          : _recovering
          ? await privacy.recover(_recovery.text, pin)
          : await privacy.unlock(pin);
      if (!mounted) return;
      if (accepted) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = false;
        _error = privacy.retryDelay > Duration.zero
            ? tr('尝试次数过多，请稍后再试。')
            : settingUp
            ? tr('未能启用隐私空间，请重新打开后再试。')
            : _recovering
            ? tr('无法用此恢复码重设 PIN。')
            : tr('无法用此 PIN 解锁。');
      });
    } on Exception {
      if (mounted) _showSaveError();
    } on StateError {
      if (mounted) _showSaveError();
    }
  }

  void _showSaveError() {
    setState(() {
      _busy = false;
      _error = tr('无法保存隐私空间设置，请稍后再试。');
    });
  }

  Widget _pinField(
    TextEditingController controller,
    String label, {
    bool autofocus = false,
    bool submit = false,
  }) => TextField(
    controller: controller,
    autofocus: autofocus,
    enabled: !_busy,
    obscureText: true,
    enableSuggestions: false,
    autocorrect: false,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(12),
    ],
    textInputAction: submit ? TextInputAction.done : TextInputAction.next,
    onSubmitted: submit ? (_) => _submit() : null,
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.privacy,
    builder: (context, _) {
      final privacy = widget.privacy;
      final palette = CNPalette.of(context);
      final settingUp = !privacy.configured;
      final recoveryCode = settingUp ? _newRecoveryCode : null;
      if (privacy.unavailable) {
        return CNDialog(
          title: Text(tr('隐私空间')),
          content: Text(tr('暂时无法读取隐私设置。请重新打开漫笺后再试。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('关闭')),
            ),
          ],
        );
      }
      return PopScope(
        canPop: !_busy,
        child: CNDialog(
          title: Text(
            settingUp
                ? recoveryCode == null
                      ? tr('设置隐私空间')
                      : tr('保存恢复码')
                : _recovering
                ? tr('重设隐私空间 PIN')
                : tr('解锁隐私空间'),
          ),
          maxWidth: 420,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (recoveryCode != null) ...[
                Text(tr('请妥善保存恢复码。忘记 PIN 时，可凭恢复码重设 PIN。')),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.canvas,
                    borderRadius: CNRadius.control,
                    border: Border.all(
                      color: MediaQuery.highContrastOf(context)
                          ? palette.textSecondary
                          : palette.separator,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(CNSpace.sm),
                    child: SelectableText(
                      recoveryCode,
                      textDirection: TextDirection.ltr,
                      style: CNTypography.body.copyWith(
                        fontFamily: 'monospace',
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ),
              ] else ...[
                if (settingUp) Text(tr('设置 6 到 12 位数字作为漫笺的独立 PIN。')),
                if (_recovering)
                  TextField(
                    controller: _recovery,
                    autofocus: true,
                    enabled: !_busy,
                    enableSuggestions: false,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: tr('恢复码')),
                  ),
                _pinField(
                  _pin,
                  _recovering ? tr('新 PIN') : 'PIN',
                  autofocus: !_recovering,
                  submit: !settingUp && !_recovering,
                ),
                if (settingUp || _recovering)
                  _pinField(_confirm, tr('再次输入 PIN'), submit: true),
              ],
              if (_error case final error?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            if (!settingUp)
              TextButton(
                onPressed: _busy ? null : _changeMode,
                child: Text(_recovering ? tr('返回解锁') : tr('忘记 PIN')),
              ),
            TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(
                _busy
                    ? tr('处理中…')
                    : recoveryCode != null
                    ? tr('我已保存，启用')
                    : settingUp
                    ? tr('继续')
                    : _recovering
                    ? tr('重设 PIN')
                    : tr('解锁'),
              ),
            ),
          ],
        ),
      );
    },
  );
}
