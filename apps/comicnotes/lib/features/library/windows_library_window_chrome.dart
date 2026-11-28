import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef WindowsLibraryTitlebarMetrics = ({
  double height,
  double topInset,
  double trailingInset,
});

/// Keeps the system caption integrated only while the library page is on top.
class WindowsLibraryWindowChrome extends NavigatorObserver {
  WindowsLibraryWindowChrome() {
    _channel.setMethodCallHandler(_handleMessage);
  }

  static const _channel = MethodChannel('comicnotes/window-chrome');
  final metrics = ValueNotifier<WindowsLibraryTitlebarMetrics?>(null);
  bool _rootPageOnTop = false;
  bool _workspaceEnabled = true;
  bool _updateScheduled = false;
  bool _requested = false;
  bool _disposed = false;
  int _revision = 0;
  Rect? _measuredDragRegion;
  Rect? _publishedDragRegion;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (topRoute is PopupRoute) return;
    final rootPageOnTop = topRoute is PageRoute && topRoute.isFirst;
    if (_rootPageOnTop == rootPageOnTop) return;
    _rootPageOnTop = rootPageOnTop;
    _scheduleNativeUpdate();
  }

  void setWorkspaceEnabled(bool enabled) {
    if (_workspaceEnabled == enabled) return;
    _workspaceEnabled = enabled;
    _scheduleNativeUpdate();
  }

  void _scheduleNativeUpdate() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (_disposed) return;
      final enabled = _rootPageOnTop && _workspaceEnabled;
      if (_requested == enabled) return;
      _requested = enabled;
      _publishedDragRegion = null;
      unawaited(_setIntegratedTitlebar(enabled, ++_revision));
    });
  }

  Future<void> _setIntegratedTitlebar(bool enabled, int revision) async {
    final response = await _invoke('setIntegratedTitlebar', {
      'enabled': enabled,
    });
    if (_disposed || _revision != revision || !enabled) return;
    // Preserve the mounted library layout when a full page covers it.
    final previous = metrics.value;
    final next = _decodeMetrics(response);
    metrics.value = next;
    if (next != null && next == previous) _publishDragRegion();
  }

  Future<void> _handleMessage(MethodCall call) async {
    if (_disposed || !_requested || call.method != 'metricsChanged') return;
    metrics.value = _decodeMetrics(call.arguments);
  }

  static WindowsLibraryTitlebarMetrics? _decodeMetrics(Object? response) {
    if (response
        case {
          'height': final num height,
          'topInset': final num top,
          'trailingInset': final num trailing,
        }
        when height.isFinite &&
            height > 0 &&
            top.isFinite &&
            top >= 0 &&
            trailing.isFinite &&
            trailing > 0) {
      return (
        height: height.toDouble(),
        topInset: top.toDouble(),
        trailingInset: trailing.toDouble(),
      );
    }
    return null;
  }

  void updateDragRegion(Rect bounds) {
    if (_disposed) return;
    _measuredDragRegion = bounds;
    _publishDragRegion();
  }

  void _publishDragRegion() {
    final bounds = _measuredDragRegion;
    if (!_requested || metrics.value == null || bounds == null) return;
    if (_publishedDragRegion == bounds) return;
    _publishedDragRegion = bounds;
    unawaited(
      _invoke('updateDragRegion', {
        'left': bounds.left,
        'top': bounds.top,
        'width': bounds.width,
        'height': bounds.height,
      }),
    );
  }

  Future<Object?> _invoke(String method, Map<String, Object?> arguments) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    metrics.dispose();
    if (_requested) {
      unawaited(_invoke('setIntegratedTitlebar', {'enabled': false}));
    }
  }
}
