import 'dart:async';

import 'package:flutter/gestures.dart';

enum _Visibility { pinned, hidden, temporary, edge }

/// Coordinates the two toolbars without rebuilding the page for each pointer
/// movement. The host owns route state and decides when hiding is unsafe.
final class ReaderControls {
  ReaderControls({
    required bool initiallyTemporary,
    bool initiallyHidden = false,
    required this.blocked,
    required this.onChanged,
    required this.delay,
  }) : _state = initiallyHidden
           ? _Visibility.hidden
           : initiallyTemporary
           ? _Visibility.temporary
           : _Visibility.pinned;

  final bool Function() blocked;
  final void Function() onChanged;
  final Duration Function() delay;
  static const edgeDelay = Duration(milliseconds: 350);
  _Visibility _state;
  bool _atEdge = false;
  final _regions = <bool>{};
  Timer? _hideTimer;
  Timer? _tapTimer;
  ({Offset position, PointerDeviceKind kind, _Visibility before})? _tap;

  bool get visible => _state != _Visibility.hidden;
  bool get focusMode => _state != _Visibility.pinned;
  bool get temporary => _state == _Visibility.temporary;
  bool get _canHide =>
      (temporary || _state == _Visibility.edge) &&
      !_atEdge &&
      _regions.isEmpty &&
      !blocked();

  void _show(_Visibility next) {
    if (_state == next) return;
    cancelHide();
    _state = next;
    if (!visible) _regions.clear();
    onChanged();
  }

  void setFocusMode(bool active) {
    clearTap();
    _show(active ? _Visibility.hidden : _Visibility.pinned);
  }

  void reveal() {
    cancelHide();
    _show(_Visibility.temporary);
    scheduleHide();
  }

  void toggle() => visible ? setFocusMode(true) : reveal();

  /// Act on the first tap immediately. A nearby second tap restores the
  /// previous mode and asks the host to zoom at the tap position instead.
  bool tap(Offset position, PointerDeviceKind kind) {
    final first = _tap;
    clearTap();
    if (first != null &&
        first.kind == kind &&
        (position - first.position).distance <= kDoubleTapSlop) {
      _show(first.before);
      scheduleHide();
      return true;
    }
    final before = _state;
    toggle();
    _tap = (position: position, kind: kind, before: before);
    _tapTimer = Timer(kDoubleTapTimeout, clearTap);
    return false;
  }

  void clearTap() {
    _tapTimer?.cancel();
    _tapTimer = null;
    _tap = null;
  }

  void edge(bool inside) {
    _atEdge = inside;
    if (inside && !visible) _show(_Visibility.edge);
    scheduleHide();
  }

  void hover({required bool top, required bool inside}) {
    if (inside) {
      _regions.add(top);
    } else {
      _regions.remove(top);
    }
    scheduleHide();
  }

  void cancelHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  void scheduleHide() {
    if (!_canHide) {
      cancelHide();
      return;
    }
    _hideTimer ??= Timer(temporary ? delay() : edgeDelay, () {
      _hideTimer = null;
      if (_canHide) _show(_Visibility.hidden);
    });
  }

  // A window can lose focus without receiving the matching pointer exits.
  void resetPointers() {
    _regions.clear();
    _atEdge = false;
    clearTap();
    cancelHide();
  }

  void dispose() => resetPointers();
}
