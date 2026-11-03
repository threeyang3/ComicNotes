import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keep native menus, sheets and embedded AppKit controls in the app's theme.
class NativeAppearance {
  const NativeAppearance({
    MethodChannel channel = const MethodChannel('comicnotes/appearance'),
  }) : _channel = channel;

  final MethodChannel _channel;

  Future<void> setTheme(ThemeMode mode) async {
    try {
      await _channel.invokeMethod<void>('setTheme', mode.name);
    } on MissingPluginException {
      // Other platforms render the Flutter theme without an AppKit bridge.
    }
  }
}
