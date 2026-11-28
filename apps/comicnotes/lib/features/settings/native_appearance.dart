import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keep native window chrome and controls in the app's theme.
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

  Future<void> setWindowsTitlebar(CNSkin skin) async {
    final light = CNPalette.forSkin(skin, dark: false);
    final dark = CNPalette.forSkin(skin, dark: true);
    int rgb(Color color) => color.toARGB32() & 0xFFFFFF;
    try {
      await _channel.invokeMethod<void>('setTitlebarColors', {
        'lightCaption': rgb(light.canvas),
        'lightText': rgb(light.textPrimary),
        'darkCaption': rgb(dark.canvas),
        'darkText': rgb(dark.textPrimary),
      });
    } on MissingPluginException {
      // Older Windows runners still apply the brightness via setTheme.
    }
  }
}
