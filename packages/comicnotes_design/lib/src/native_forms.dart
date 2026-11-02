import 'package:flutter/material.dart';
import 'dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// AppKit sheets, independent of the macOS 26 Liquid Glass capability.
abstract final class CNNativeForms {
  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  static Future<Map<String, dynamic>?> show({
    required String title,
    String message = '',
    String submit = '保存',
    List<Map<String, Object?>> fields = const [],
    bool destructive = false,
    bool inlineTitle = false,
  }) => const MethodChannel('comicnotes/forms')
      .invokeMapMethod<String, dynamic>('show', {
        'title': title,
        'message': message,
        'submit': submit,
        'fields': fields,
        'destructive': destructive,
        'inlineTitle': inlineTitle,
      });
}

Future<bool> cnConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool destructive = false,
}) async {
  if (CNNativeForms.available) {
    return await CNNativeForms.show(
          title: title,
          message: message,
          submit: confirm,
          destructive: destructive,
        ) !=
        null;
  }
  return await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ) ??
      false;
}
