import 'package:flutter/foundation.dart';

/// Native sheets and menus do not push a Flutter route. Readers can observe
/// this signal alongside route visibility to suspend foreground reading time.
abstract final class CNModalActivity {
  static final ValueNotifier<bool> _active = ValueNotifier(false);
  static ValueListenable<bool> get active => _active;
  static int _depth = 0;

  static VoidCallback begin() {
    _depth++;
    if (_depth == 1) _active.value = true;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _depth--;
      if (_depth == 0) _active.value = false;
    };
  }

  static Future<T> during<T>(Future<T> Function() show) async {
    final release = begin();
    try {
      return await show();
    } finally {
      release();
    }
  }
}
