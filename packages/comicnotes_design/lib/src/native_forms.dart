import 'tokens.dart';
import 'package:flutter/material.dart';
import 'dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, showCupertinoDialog;
import 'modal_activity.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// AppKit sheets, independent of the macOS 26 Liquid Glass capability.
abstract final class CNNativeForms {
  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  static Future<Map<String, dynamic>?> show({
    required String title,
    String message = '',
    String? submit,
    String? secondaryAction,
    List<Map<String, Object?>> fields = const [],
    bool destructive = false,
    bool inlineTitle = false,
    bool parentSettings = false,
  }) => CNModalActivity.during(
    () => const MethodChannel('comicnotes/forms')
        .invokeMapMethod<String, dynamic>('show', {
          'title': title,
          'message': message,
          'submit': submit ?? tr('保存'),
          if (secondaryAction != null) 'secondaryAction': secondaryAction,
          'fields': fields,
          'destructive': destructive,
          'inlineTitle': inlineTitle,
          if (parentSettings) 'parentSettings': true,
        }),
  );
}

class CNAlertAction<T> {
  const CNAlertAction({
    this.value,
    required this.label,
    this.isDefault = false,
    this.isCancel = false,
    this.destructive = false,
  });
  final T? value;
  final String label;
  final bool isDefault, isCancel, destructive;
}

/// Small decisions use actual AppKit alerts and Cupertino alerts on iPad.
/// Rich forms and searchable lists belong in [CNDialog] instead.
Future<T?> cnAlert<T>(
  BuildContext context, {
  required String title,
  String message = '',
  required List<CNAlertAction<T>> actions,
  bool parentSettings = false,
}) async {
  if (CNNativeForms.available) {
    try {
      final index = await CNModalActivity.during(
        () =>
            const MethodChannel('comicnotes/forms').invokeMethod<int>('alert', {
              'title': title,
              'message': message,
              if (parentSettings) 'parentSettings': true,
              'actions': [
                for (var i = 0; i < actions.length; i++)
                  {
                    'id': i,
                    'label': actions[i].label,
                    'default': actions[i].isDefault,
                    'cancel': actions[i].isCancel,
                    'destructive': actions[i].destructive,
                  },
              ],
            }),
      );
      return index == null || index < 0 || index >= actions.length
          ? null
          : actions[index].value;
    } on MissingPluginException {
      // Allows previews and an older host to retain the same decision flow.
    }
  }
  if (!context.mounted) return null;
  if (CNTheme.usesTouchLayout(context)) {
    return showCupertinoDialog<T>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(title),
        content: message.isEmpty ? null : Text(message),
        actions: [
          for (final action in actions)
            CupertinoDialogAction(
              isDefaultAction: action.isDefault || action.isCancel,
              isDestructiveAction: action.destructive,
              onPressed: () => Navigator.pop(dialogContext, action.value),
              child: Text(action.label),
            ),
        ],
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (dialogContext) => CNDialog(
      title: Text(title),
      content: message.isEmpty ? null : Text(message),
      actions: [
        for (final action in actions)
          if (action.isDefault)
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, action.value),
              style: action.destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              child: Text(action.label),
            )
          else
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, action.value),
              style: action.destructive
                  ? TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    )
                  : null,
              child: Text(action.label),
            ),
      ],
    ),
  );
}

Future<bool> cnConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool destructive = false,
  bool parentSettings = false,
}) async =>
    await cnAlert<bool>(
      context,
      title: title,
      message: message,
      parentSettings: parentSettings,
      actions: [
        CNAlertAction(value: false, label: tr('取消'), isCancel: true),
        CNAlertAction(
          value: true,
          label: confirm,
          isDefault: !destructive,
          destructive: destructive,
        ),
      ],
    ) ??
    false;
