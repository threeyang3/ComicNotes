import 'dart:async';

/// Serializes exit confirmation and owns one document release. The widget
/// chooses how to confirm, stop controls, and dismiss its current route.
final class ReaderSessionExit {
  bool _confirming = false;
  bool _leaving = false;
  Future<void>? _release;

  bool get leaving => _leaving;

  Future<bool> prepare({
    required bool Function() stillCurrent,
    required void Function() cancelVolume,
    Future<bool> Function()? confirmDiscard,
  }) async {
    if (_confirming || _leaving) return false;
    _confirming = true;
    try {
      cancelVolume();
      if (confirmDiscard != null && !await confirmDiscard()) return false;
      if (_leaving || !stillCurrent()) return false;
      _leaving = true;
      return true;
    } finally {
      _confirming = false;
    }
  }

  void markLeaving() => _leaving = true;

  Future<void> release(FutureOr<void> Function() close) {
    markLeaving();
    return _release ??= Future<void>.sync(close);
  }
}
