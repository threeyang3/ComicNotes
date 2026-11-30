import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class MacLibraryWindowLayout
    extends ValueNotifier<({bool fullscreen, double topInset})> {
  MacLibraryWindowLayout() : super((fullscreen: false, topInset: 0)) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'libraryWindowLayoutChanged') return;
      final layout = _parseLayout(call.arguments);
      if (layout == null) return;
      _receivedLayoutEvent = true;
      value = layout;
    });
    unawaited(_loadInitialLayout());
  }

  static const _channel = MethodChannel('comicnotes/library-window');
  bool _receivedLayoutEvent = false;
  bool _disposed = false;

  static ({bool fullscreen, double topInset})? _parseLayout(Object? payload) {
    if (payload case {
      'fullscreen': final bool fullscreen,
      'topInset': final num inset,
    }) {
      final points = inset.toDouble();
      return (
        fullscreen: fullscreen,
        topInset: fullscreen && points.isFinite && points > 0 ? points : 0,
      );
    }
    return null;
  }

  Future<void> _loadInitialLayout() async {
    try {
      final layout = _parseLayout(
        await _channel.invokeMethod<Object>('getLibraryWindowLayout'),
      );
      if (!_disposed && !_receivedLayoutEvent && layout != null) {
        value = layout;
      }
    } on MissingPluginException {
      // Keep the windowed layout when the native bridge is unavailable.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}

class MacLibraryFullscreenScope extends InheritedWidget {
  const MacLibraryFullscreenScope({
    super.key,
    required this.fullscreen,
    required super.child,
  });

  final bool fullscreen;

  static bool isFullscreen(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS &&
      context
              .dependOnInheritedWidgetOfExactType<MacLibraryFullscreenScope>()
              ?.fullscreen ==
          true;

  @override
  bool updateShouldNotify(MacLibraryFullscreenScope oldWidget) =>
      oldWidget.fullscreen != fullscreen;
}

/// The compact bar for routes presented in the library window.
class LibraryCompactWindowToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const LibraryCompactWindowToolbar({
    super.key,
    required this.onBack,
    required this.actions,
    this.title,
    this.glassActions = true,
  });

  final VoidCallback onBack;
  final List<Widget> actions;
  final Widget? title;
  final bool glassActions;

  @override
  Size get preferredSize =>
      const Size.fromHeight(CNCompactWindowToolbar.height);

  @override
  Widget build(BuildContext context) => CNCompactWindowToolbar(
    onBack: onBack,
    actions: actions,
    title: title,
    glassActions: glassActions,
    reserveWindowButtons: MacLibraryFullscreenScope.isFullscreen(context)
        ? false
        : null,
  );
}

bool usesDesktopLibraryChrome(BuildContext context) =>
    CNTheme.usesDesktopControls(context);

double mediaLibraryContentInset(double width) => width < 520 ? 18 : 32;

double libraryBrowseSymbolSize(BuildContext context) =>
    CNTheme.usesTouchLayout(context)
    ? 22
    : usesDesktopLibraryChrome(context)
    ? 19
    : 18;

const macLibraryControlRadius = BorderRadius.all(Radius.circular(9));
const macLibraryControlShape = RoundedRectangleBorder(
  borderRadius: macLibraryControlRadius,
);

/// Keeps the standard Flutter button and menu focus behavior on macOS.
ButtonStyle macLibraryIconStyle(
  BuildContext context, {
  Size size = const Size.square(30),
  bool active = false,
}) {
  final palette = CNPalette.of(context);
  return IconButton.styleFrom(
    fixedSize: size,
    minimumSize: size,
    visualDensity: VisualDensity.standard,
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const StadiumBorder(),
    foregroundColor: active ? palette.accent : palette.textSecondary,
    disabledForegroundColor: palette.textSecondary.withValues(alpha: .5),
    backgroundColor: active ? palette.selected : Colors.transparent,
    splashFactory: NoSplash.splashFactory,
  ).copyWith(
    side: macLibraryFocusSide(context),
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? palette.textPrimary.withValues(alpha: .14)
          : states.contains(WidgetState.hovered)
          ? palette.textPrimary.withValues(alpha: .08)
          : Colors.transparent,
    ),
  );
}

WidgetStateProperty<BorderSide> macLibraryFocusSide(
  BuildContext context, {
  BorderSide idle = BorderSide.none,
  bool accented = false,
}) {
  final theme = Theme.of(context);
  final contrast = MediaQuery.highContrastOf(context);
  final focusColor = accented
      ? theme.colorScheme.onPrimary
      : CNPalette.of(context).accent;
  return WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: focusColor, width: contrast ? 2 : 1.5)
        : idle,
  );
}

const macLibraryGroupRadius = 14.0;

/// The opaque treatment for related controls, including the fallback for glass.
BoxDecoration macLibraryControlGroup(BuildContext context) =>
    CNMacControlGroup.decoration(context, radius: macLibraryGroupRadius);
