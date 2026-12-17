import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../settings/sync_settings_status.dart';
import 'cloud_account.dart';

part 'cloud_account_form.dart';

Future<void> showCloudAccountPanel(
  BuildContext context,
  CloudAccount model, {
  bool parentSettings = false,
}) async {
  final form = _AccountForm(model);
  try {
    unawaited(model.loadOptions());
    if (CNNativeForms.available) {
      await _showNative(form, parentSettings);
    } else {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AccountDialog(form: form),
      );
    }
  } finally {
    form.dispose();
  }
}

Future<void> _showNative(_AccountForm form, bool parentSettings) async {
  final model = form.account;
  late final CNNativePanel panel;
  Map<String, Object?> button(
    String id,
    String label, {
    bool submit = false,
    bool requestCode = false,
    bool destructive = false,
  }) => {
    'id': id,
    'label': label,
    'enabled': !model.busy && (!requestCode || form.canRequestCode),
    if (submit || requestCode) 'submitFields': true,
    if (requestCode) 'requestEmailCode': true,
    if (destructive) 'destructive': true,
  };

  List<Map<String, Object?>> items() => [
    if (model.signedIn) {'type': 'heading', 'label': model.username},
    {'label': form.description},
    if (form.step == _Step.library || form.step == _Step.publishSettings) ...[
      {
        'type': 'toggle',
        'id': 'autoLibrary',
        'label': _autoLibraryLabel,
        'value': model.autoLibrary,
        'enabled': !model.busy,
      },
      {'label': _autoLibraryHint},
      if (model.libraryUsage case final usage?) {'label': usage},
      {'label': lastSyncSuccessText(model.lastLibrarySync)},
    ],
    if (form.step == _Step.sync) ...[
      {
        'type': 'toggle',
        'id': 'auto',
        'label': _automatic,
        'value': model.autoSync,
        'enabled': !model.busy,
      },
      if (model.syncReport case final report?) {'label': report.summary},
      {'label': lastSyncSuccessText(model.lastSync)},
    ],
    if (form.step == _Step.security && model.email != null)
      {'label': model.email},
    if (form.links.isNotEmpty)
      {
        'type': 'buttonRow',
        'buttons': [
          for (final (page, label) in form.links)
            button('go-${page.name}', label),
        ],
      },
    for (final device in form.devices)
      {
        'type': 'account',
        'label': _deviceName(device),
        'subtitle': _deviceDates(device),
        if (!device.current && form.step == _Step.security)
          'buttons': [button('revoke-${device.id}', _disconnect)],
      },
    for (final field in form.inputs) ...[
      {
        'type': field.secure ? 'secureField' : 'field',
        'id': field.name,
        'label': form.label(field),
        'draftKey': 'manjian-${form.step.name}',
        'placeholder': ?form.hint(field),
        'enabled': !model.busy,
      },
      if (field == _Input.email)
        {
          'type': 'button',
          ...button(form.requestId, form.requestLabel, requestCode: true),
        },
    ],
    if (model.busy)
      {'label': tr('正在处理…'), 'busy': true}
    else if (form.error ?? form.notice case final message?)
      {'label': message},
    {
      'type': 'buttonRow',
      'buttons': [
        button(
          form.step.name,
          form.submit,
          submit: form.inputs.isNotEmpty,
          destructive: form.step.destructive,
        ),
        if (form.secondary case final label?) button(form.secondaryId, label),
        if (form.step == _Step.sync)
          button('remove', _remove, destructive: true),
      ],
    },
  ];
  void refresh() => unawaited(panel.update(items()));
  panel = CNNativePanel(
    title: tr('漫笺账号'),
    items: items(),
    parentSettings: parentSettings,
    onAction: form.handle,
  );
  form.addListener(refresh);
  try {
    await panel.show();
  } finally {
    form.removeListener(refresh);
  }
}

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.form});
  final _AccountForm form;
  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _fields = {
    for (final field in _Input.values) field: TextEditingController(),
  };
  final _statusKey = GlobalKey();
  _AccountForm get form => widget.form;
  late _Step _draft;

  @override
  void initState() {
    super.initState();
    _draft = form.step;
    form.addListener(_refresh);
  }

  @override
  void dispose() {
    form.removeListener(_refresh);
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _refresh() {
    // Also discard secrets if a background sync expires the active session.
    if (_draft != form.step) {
      for (final controller in _fields.values) {
        controller.clear();
      }
      _draft = form.step;
    }
    setState(() {});
  }

  Future<void> _submit({bool sending = false}) async {
    if (form.account.busy || (sending && !form.canRequestCode)) return;
    final before = form.step;
    if (sending) _fields[_Input.code]!.clear();
    await form.handle(sending ? form.requestId : before.name, {
      for (final field in form.inputs) field.name: _fields[field]!.text,
    });
    if (!mounted) return;
    if (!sending && before == form.step && form._validation == null) {
      for (final field in form.inputs.where((field) => field.secure)) {
        _fields[field]!.clear();
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_statusKey.currentContext case final context?) {
        unawaited(Scrollable.ensureVisible(context));
      }
    });
  }

  Widget _field(_Input field) => TextField(
    key: ValueKey(field),
    controller: _fields[field],
    enabled: !form.account.busy,
    obscureText: field.secure,
    keyboardType: switch (field) {
      _Input.email => TextInputType.emailAddress,
      _Input.code => TextInputType.number,
      _ => TextInputType.text,
    },
    autofillHints: field == _Input.code
        ? const [AutofillHints.oneTimeCode]
        : null,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    textInputAction: field == form.inputs.last
        ? TextInputAction.done
        : TextInputAction.next,
    onSubmitted: field == form.inputs.last && !form.step.destructive
        ? (_) => _submit()
        : null,
    decoration: InputDecoration(
      labelText: form.label(field),
      hintText: form.hint(field),
    ),
  );

  Widget _link(String id, String label, {bool destructive = false}) =>
      TextButton(
        onPressed: form.account.busy ? null : () => form.handle(id),
        style: destructive
            ? TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              )
            : null,
        child: Text(label),
      );

  @override
  Widget build(BuildContext context) {
    final model = form.account;
    final busy = model.busy;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !busy,
      child: CNDialog(
        title: Text(tr('漫笺账号')),
        content: SizedBox(
          width: 404,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (model.signedIn)
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.person_crop_circle,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        model.username ?? '',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
              Text(form.description),
              if (form.step == _Step.library ||
                  form.step == _Step.publishSettings)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: model.autoLibrary,
                  title: Text(_autoLibraryLabel),
                  subtitle: Text(
                    '$_autoLibraryHint\n${lastSyncSuccessText(model.lastLibrarySync)}',
                  ),
                  onChanged: busy
                      ? null
                      : (value) => form.handle('autoLibrary', value),
                ),
              if ((form.step == _Step.library ||
                      form.step == _Step.publishSettings) &&
                  model.libraryUsage != null)
                Text(model.libraryUsage!),
              if (form.step == _Step.sync) ...[
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: model.autoSync,
                  title: Text(_automatic),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (model.syncReport case final report?)
                        Semantics(
                          liveRegion: true,
                          child: Text(report.summary),
                        ),
                      Text(lastSyncSuccessText(model.lastSync)),
                    ],
                  ),
                  onChanged: busy
                      ? null
                      : (value) => form.handle('auto', value),
                ),
                const Divider(height: 1),
              ],
              if (form.step == _Step.security && model.email != null)
                Text(model.email!),
              if (form.links.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (page, label) in form.links)
                      _link('go-${page.name}', label),
                    if ((form.step == _Step.library ||
                            form.step == _Step.publishSettings) &&
                        model.libraryUsage != null)
                      Text(model.libraryUsage!),
                    if (form.step == _Step.sync) ...[
                      _link('signOut', _signOut),
                      _link('remove', _remove, destructive: true),
                    ],
                  ],
                ),
              for (final device in form.devices) ...[
                const Divider(height: 1),
                Text(_deviceName(device), style: theme.textTheme.titleSmall),
                Text(_deviceDates(device), style: theme.textTheme.bodySmall),
                if (form.step == _Step.security && !device.current)
                  _link('revoke-${device.id}', _disconnect),
              ],
              for (final field in form.inputs) ...[
                _field(field),
                if (field == _Input.email)
                  OutlinedButton(
                    onPressed: busy || !form.canRequestCode
                        ? null
                        : () => _submit(sending: true),
                    child: Text(form.requestLabel),
                  ),
              ],
              if (busy)
                LinearProgressIndicator(
                  semanticsLabel: tr('正在处理…'),
                  value: model.syncReport?.phase == CloudSyncPhase.sending
                      ? model.syncReport?.fraction
                      : null,
                )
              else if (form.error ?? form.notice case final message?)
                Semantics(
                  key: _statusKey,
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: form.error != null ? colors.error : colors.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (form.step != _Step.sync && form.secondary != null)
            _link(form.secondaryId, form.secondary!),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
          FilledButton(
            onPressed: busy ? null : _submit,
            style: form.step.destructive
                ? FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  )
                : null,
            child: Text(form.submit),
          ),
        ],
      ),
    );
  }
}
