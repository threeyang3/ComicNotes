import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef WindowsLibraryTitlebarMetrics = ({
  double height,
  double topInset,
  double trailingInset,
});

/// Integrates the system caption for library and online catalog pages.
class WindowsLibraryWindowChrome extends NavigatorObserver {
  WindowsLibraryWindowChrome() {
    _channel.setMethodCallHandler(_handleMessage);
  }

  static const _channel = MethodChannel('comicnotes/window-chrome');
  static const seriesRouteSettings = RouteSettings(
    name: 'windows-series-detail',
  );
  static const onlineRouteSettings = RouteSettings(
    name: 'windows-online-catalog',
  );
  final metrics = ValueNotifier<WindowsLibraryTitlebarMetrics?>(null);
  Route<dynamic>? _topRoute;
  bool _workspaceEnabled = true;
  bool _updateScheduled = false;
  bool _requested = false;
  bool _disposed = false;
  int _revision = 0;
  final _measuredDragRegions = <Route<dynamic>, Rect>{};
  Rect? _publishedDragRegion;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (topRoute is PopupRoute) return;
    if (_topRoute == topRoute) return;
    _topRoute = topRoute;
    _publishDragRegion();
    _scheduleNativeUpdate();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _measuredDragRegions.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _measuredDragRegions.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _measuredDragRegions.remove(oldRoute);
  }

  bool _canIntegrate(Route<dynamic>? route) =>
      route is PageRoute &&
      (route.settings == seriesRouteSettings ||
          route.settings == onlineRouteSettings ||
          route.isFirst && _workspaceEnabled);

  void setWorkspaceEnabled(bool enabled) {
    if (_workspaceEnabled == enabled) return;
    _workspaceEnabled = enabled;
    _publishDragRegion();
    _scheduleNativeUpdate();
  }

  void _scheduleNativeUpdate() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (_disposed) return;
      final enabled = _canIntegrate(_topRoute);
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

  void updateDragRegion(Route<dynamic> route, Rect bounds) {
    if (_disposed || !route.isActive || !_canIntegrate(route)) return;
    _measuredDragRegions[route] = bounds;
    _publishDragRegion();
  }

  void _publishDragRegion() {
    if (!_requested || metrics.value == null) return;
    // Mounted, covered routes can still lay out. Only publish the visible row.
    final bounds = _canIntegrate(_topRoute)
        ? _measuredDragRegions[_topRoute] ?? Rect.zero
        : Rect.zero;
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

class WindowsLibraryWindowChromeScope
    extends InheritedNotifier<ValueNotifier<WindowsLibraryTitlebarMetrics?>> {
  WindowsLibraryWindowChromeScope({
    super.key,
    required this.chrome,
    required super.child,
  }) : super(notifier: chrome.metrics);

  final WindowsLibraryWindowChrome chrome;

  static WindowsLibraryWindowChrome? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WindowsLibraryWindowChromeScope>()
      ?.chrome;
}

/// Places Flutter controls before the blank drag area and native buttons.
class WindowsIntegratedTitlebar extends StatelessWidget
    implements PreferredSizeWidget {
  const WindowsIntegratedTitlebar({
    super.key,
    required this.metrics,
    required this.controls,
    required this.dragRegionKey,
    this.captionSpaceKey,
    this.onDragRegionChanged,
  });

  final WindowsLibraryTitlebarMetrics metrics;
  final Widget controls;
  final Key dragRegionKey;
  final Key? captionSpaceKey;
  final ValueChanged<Rect>? onDragRegionChanged;

  static double _rowHeight(WindowsLibraryTitlebarMetrics metrics) =>
      math.max(36.0, metrics.height);

  static Size sizeFor(WindowsLibraryTitlebarMetrics metrics) =>
      Size.fromHeight(metrics.topInset + _rowHeight(metrics));

  @override
  Size get preferredSize => sizeFor(metrics);

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: metrics.topInset),
    child: SizedBox(
      height: _rowHeight(metrics),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final captionWidth = math.min(
            metrics.trailingInset,
            constraints.maxWidth,
          );
          final available = constraints.maxWidth - captionWidth;
          final gap = math.min(12.0, available / 3);
          return Row(
            textDirection: TextDirection.ltr,
            children: [
              SizedBox(width: gap),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: available - 2 * gap),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: controls,
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, _) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!context.mounted) return;
                      final box = context.findRenderObject() as RenderBox?;
                      if (box == null || !box.hasSize) return;
                      onDragRegionChanged?.call(
                        box.localToGlobal(Offset.zero) & box.size,
                      );
                    });
                    return SizedBox.expand(key: dragRegionKey);
                  },
                ),
              ),
              SizedBox(key: captionSpaceKey, width: captionWidth, height: 36),
            ],
          );
        },
      ),
    ),
  );
}
