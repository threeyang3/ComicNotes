import 'package:flutter/widgets.dart';

import 'translation_settings.dart';

/// Share the lazy app-owned settings across the reader, OCR and Settings.
class TranslationSettingsScope extends InheritedWidget {
  const TranslationSettingsScope({
    super.key,
    required this.read,
    required super.child,
  });

  final TranslationSettingsStore Function() read;

  static TranslationSettingsStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TranslationSettingsScope>()?.read();

  @override
  bool updateShouldNotify(TranslationSettingsScope oldWidget) =>
      read != oldWidget.read;
}
