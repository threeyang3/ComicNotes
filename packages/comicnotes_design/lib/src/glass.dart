import 'native_glass.dart';
import 'system_symbol.dart';
import 'tokens.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';

class CNLiquidGlassScope extends InheritedWidget {
  const CNLiquidGlassScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool isEnabled(BuildContext context) =>
      CNNativeGlass.supports(Theme.of(context).platform) &&
      !MediaQuery.highContrastOf(context) &&
      (context
              .dependOnInheritedWidgetOfExactType<CNLiquidGlassScope>()
              ?.enabled ??
          false);

  @override
  bool updateShouldNotify(CNLiquidGlassScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// Exposes the material and its base tint drawn by the native window.
/// Controls and artwork can keep their own surface color above it.
class CNWindowGlassScope extends InheritedWidget {
  const CNWindowGlassScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool isEnabled(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<CNWindowGlassScope>()
          ?.enabled ??
      false;

  static Color color(BuildContext context, Color color, {double opacity = 0}) =>
      isEnabled(context) ? color.withValues(alpha: color.a * opacity) : color;

  @override
  bool updateShouldNotify(CNWindowGlassScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// Draws one system material behind a group. Flutter keeps ownership of the
/// foreground, including its focus tree, shortcuts, menus, and gestures.
class CNLiquidGlass extends StatelessWidget {
  const CNLiquidGlass({
    super.key,
    required this.child,
    this.radius = 16,
    this.enabled = true,
    this.fallbackDecoration,
  });

  final Widget child;
  final double radius;
  final bool enabled;
  final BoxDecoration? fallbackDecoration;

  @override
  Widget build(BuildContext context) {
    final prefersGlass = enabled && CNLiquidGlassScope.isEnabled(context);
    final iPad = Theme.of(context).platform == TargetPlatform.iOS;
    final palette = CNPalette.of(context);
    final fallbackColor = fallbackDecoration?.color ?? palette.surfaceElevated;
    return ValueListenableBuilder(
      valueListenable: CNNativeGlass.systemAllowsGlass,
      child: child,
      builder: (context, allowed, child) {
        final active = prefersGlass && allowed;
        return Stack(
          children: [
            Positioned.fill(
              child: active
                  ? ExcludeFocus(
                      child: ExcludeSemantics(
                        child: iPad
                            ? IgnorePointer(
                                child: UiKitView(
                                  key: ValueKey(radius),
                                  viewType: 'comicnotes/ipad-native-glass',
                                  hitTestBehavior:
                                      PlatformViewHitTestBehavior.transparent,
                                  creationParamsCodec:
                                      const StandardMessageCodec(),
                                  creationParams: {'radius': radius},
                                ),
                              )
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(radius),
                                child: AppKitView(
                                  key: ValueKey((
                                    radius,
                                    palette.dark,
                                    fallbackColor,
                                  )),
                                  viewType: 'comicnotes/glass-backdrop',
                                  hitTestBehavior:
                                      PlatformViewHitTestBehavior.transparent,
                                  creationParamsCodec:
                                      const StandardMessageCodec(),
                                  creationParams: {
                                    'radius': radius,
                                    'dark': palette.dark,
                                    'fallback': fallbackColor.toARGB32(),
                                  },
                                ),
                              ),
                      ),
                    )
                  : DecoratedBox(
                      decoration: fallbackDecoration ?? const BoxDecoration(),
                    ),
            ),
            // Foreground paint bounds keep AppKit from taking Flutter input.
            ColoredBox(
              color: active && !iPad
                  ? const Color(0x01000000)
                  : Colors.transparent,
              child: child,
            ),
          ],
        );
      },
    );
  }
}

/// Rounded floating controls with a solid material when glass is unavailable.
class CNGlassCapsule extends StatelessWidget {
  const CNGlassCapsule({
    super.key,
    required this.child,
    this.radius = 24,
    this.enabled = true,
  });

  final Widget child;
  final double radius;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    return CNLiquidGlass(
      radius: radius,
      enabled: enabled,
      fallbackDecoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: contrast ? palette.textSecondary : palette.separator,
          width: contrast ? 1 : .6,
        ),
        boxShadow: [
          if (!contrast)
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.dark ? .20 : .07),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
        ],
      ),
      child: child,
    );
  }
}

/// A compact macOS control capsule with a solid accessibility fallback.
/// Controls alongside scrolling content can share its finish without sampling
/// the content beneath them.
class CNMacControlGroup extends StatelessWidget {
  const CNMacControlGroup({
    super.key,
    required this.child,
    this.liveGlass = true,
    this.glassEnabled = true,
    this.radius = 17,
    this.padding = const EdgeInsets.all(2),
  });

  final Widget child;
  final bool liveGlass;
  final bool glassEnabled;
  final double radius;
  final EdgeInsetsGeometry padding;

  static BoxDecoration decoration(BuildContext context, {double radius = 17}) {
    final palette = CNPalette.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    return BoxDecoration(
      color: Color.alphaBlend(
        palette.textPrimary.withValues(alpha: palette.dark ? .055 : .04),
        palette.canvas,
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: contrast ? palette.textSecondary : palette.separator,
        width: contrast ? 1 : .5,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!CNTheme.usesDesktopControls(context)) return child;
    final fallback = decoration(context, radius: radius);
    final iconStyle = IconButtonTheme.of(context).style ?? const ButtonStyle();
    final content = ClipPath(
      clipper: ShapeBorderClipper(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      child: Padding(
        padding: padding,
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: iconStyle.copyWith(
              shape: const WidgetStatePropertyAll(StadiumBorder()),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          child: child,
        ),
      ),
    );
    if (liveGlass) {
      return CNLiquidGlass(
        enabled: glassEnabled,
        radius: radius,
        fallbackDecoration: fallback,
        child: content,
      );
    }
    final prefersGlass = glassEnabled && CNLiquidGlassScope.isEnabled(context);
    final palette = CNPalette.of(context);
    return ValueListenableBuilder(
      valueListenable: CNNativeGlass.systemAllowsGlass,
      child: content,
      builder: (context, allowed, child) => DecoratedBox(
        decoration: prefersGlass && allowed
            ? fallback.copyWith(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: palette.dark
                      ? [
                          Color.lerp(palette.canvas, Colors.white, .035)!,
                          Color.lerp(palette.canvas, Colors.black, .10)!,
                        ]
                      : [
                          Color.lerp(palette.canvas, Colors.white, .80)!,
                          Color.lerp(palette.canvas, palette.sidebar, .52)!,
                        ],
                ),
                border: Border.all(
                  color: palette.textPrimary.withValues(
                    alpha: palette.dark ? .17 : .13,
                  ),
                  width: .65,
                ),
              )
            : fallback,
        child: child,
      ),
    );
  }
}

/// A restrained control surface. Native-only groups can use AppKit; mixed
/// groups use a stable tinted surface rather than another live backdrop blur.
class CNGlass extends StatelessWidget {
  const CNGlass({
    super.key,
    required this.child,
    this.radius = 22,
    this.useNative = true,
    this.background = true,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final double radius;
  final bool useNative;
  final bool background;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final native = useNative
        ? CNNativeGlass.surface(context, child, radius, background: background)
        : null;
    if (native != null) return native;
    if (!background) return child;
    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(
          alpha: highContrast ? 1 : .96,
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: palette.separator,
          width: highContrast ? 1 : .7,
        ),
        boxShadow: highContrast
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: palette.dark ? .14 : .06,
                  ),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class CNGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const CNGlassAppBar({
    super.key,
    required this.child,
    this.leadingBackground = true,
    this.compact = false,
    this.splitSurface = false,
  });
  final AppBar child;
  final bool leadingBackground;
  final bool compact;
  final bool splitSurface;
  @override
  Size get preferredSize => Size.fromHeight(compact ? 56 : 74);
  @override
  Widget build(BuildContext context) {
    final touch = splitSurface && CNTheme.usesTouchLayout(context);
    final leading = CNGlass(
      radius: 20,
      background: leadingBackground && !splitSurface,
      child: child.leading ?? const BackButton(),
    );
    final title = child.title;
    final actions = child.actions;

    Widget floatingGroup(Widget content, EdgeInsetsGeometry padding) {
      final palette = CNPalette.of(context);
      return SizedBox(
        height: touch ? 48 : 40,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceElevated.withValues(
              alpha: MediaQuery.highContrastOf(context) ? 1 : .94,
            ),
            borderRadius: CNRadius.pill,
            border: Border.all(color: palette.separator),
          ),
          child: Padding(padding: padding, child: content),
        ),
      );
    }

    final actionGroup = actions == null || actions.isEmpty
        ? null
        : CNGlass(
            radius: 22,
            background: !splitSurface,
            padding: EdgeInsets.symmetric(
              horizontal: 6,
              vertical: touch ? 2 : 4,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          );

    final toolbar = AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: child.foregroundColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: compact ? 48 : null,
      automaticallyImplyLeading: false,
      leadingWidth:
          CNNativeGlass.available && CNTheme.usesDesktopControls(context)
          ? 50
          : 42,
      leading: splitSurface ? null : Center(child: leading),
      excludeHeaderSemantics: splitSurface,
      title: splitSurface
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: floatingGroup(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    leading,
                    if (title != null)
                      Flexible(child: Semantics(header: true, child: title)),
                  ],
                ),
                const EdgeInsetsDirectional.only(start: 4, end: 14),
              ),
            )
          : title,
      titleSpacing: splitSurface ? 0 : (compact ? 8 : 14),
      centerTitle: child.centerTitle ?? false,
      actions: [
        if (actionGroup != null)
          Center(
            child: splitSurface
                ? floatingGroup(
                    actionGroup,
                    const EdgeInsets.symmetric(horizontal: 4),
                  )
                : actionGroup,
          ),
      ],
    );
    return Padding(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 18, vertical: 4)
          : const EdgeInsets.fromLTRB(18, 10, 18, 8),
      child: splitSurface ? SafeArea(bottom: false, child: toolbar) : toolbar,
    );
  }
}

class CNCompactWindowToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const CNCompactWindowToolbar({
    super.key,
    required this.onBack,
    required this.actions,
    this.title,
    this.foregroundColor,
    this.reserveWindowButtons,
    this.glassActions = true,
    this.glassActionsEnabled = true,
    this.liveGlassActions = true,
  });

  static bool available = false;
  static const height = CNLayout.minTouchTarget;

  static bool _usesWindowsLayout(BuildContext context) =>
      !kIsWeb && Theme.of(context).platform == TargetPlatform.windows;

  /// Windows draws its caption buttons outside the Flutter surface.
  static bool usesCompactLayout(BuildContext context) =>
      available || _usesWindowsLayout(context);

  static Future<void> initialize() async {
    try {
      available =
          await const MethodChannel(
            'comicnotes/platform',
          ).invokeMethod<bool>('usesCompactWindowToolbar') ??
          false;
    } on MissingPluginException {
      available = false;
    }
  }

  static ButtonStyle buttonStyle(
    BuildContext context, {
    Color? foregroundColor,
  }) {
    final palette = CNPalette.of(context);
    final foreground = foregroundColor ?? palette.textSecondary;
    final touch = CNTheme.usesTouchLayout(context);
    final size = Size.square(touch ? CNLayout.minTouchTarget : 30);
    return IconButton.styleFrom(
      foregroundColor: foreground,
      fixedSize: size,
      minimumSize: size,
      visualDensity: touch ? VisualDensity.standard : null,
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ).copyWith(
      shape: WidgetStatePropertyAll(
        CNTheme.usesDesktopControls(context)
            ? const StadiumBorder()
            : const RoundedRectangleBorder(borderRadius: CNRadius.control),
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: palette.accent, width: 2)
            : BorderSide.none,
      ),
    );
  }

  final VoidCallback onBack;
  final List<Widget> actions;
  final Widget? title;
  final Color? foregroundColor;
  final bool? reserveWindowButtons;
  final bool glassActions;
  final bool glassActionsEnabled;
  final bool liveGlassActions;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final touch = CNTheme.usesTouchLayout(context);
    final reserveSpace =
        reserveWindowButtons ?? (available || !_usesWindowsLayout(context));
    final tooltip = MaterialLocalizations.of(context).backButtonTooltip;
    final back = IconButton(
      tooltip: tooltip,
      style: buttonStyle(context, foregroundColor: foregroundColor),
      onPressed: onBack,
      icon: const CNSystemSymbol(
        'chevron.left',
        fallback: CupertinoIcons.chevron_left,
        size: 19,
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(18, touch ? 0 : 8, 18, 0),
      child: AppBar(
        primary: false,
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: touch ? height : 36,
        leadingWidth: touch
            ? height
            : reserveSpace
            ? 95
            : 30,
        leading: Align(alignment: AlignmentDirectional.centerEnd, child: back),
        title: title,
        centerTitle: true,
        actions: glassActions && actions.isNotEmpty
            ? [
                CNMacControlGroup(
                  glassEnabled: glassActionsEnabled,
                  liveGlass: liveGlassActions,
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ]
            : actions,
      ),
    );
  }
}

/// Shared desktop menu row. Height is a minimum, so large text can grow rather
/// than clip. Long labels receive a finite width and preserve checked semantics.
class CNCheckedMenuItem<T> extends PopupMenuItem<T> {
  CNCheckedMenuItem({
    super.key,
    required super.value,
    required this.checked,
    required Widget child,
    super.enabled,
    super.onTap,
    super.mouseCursor,
    super.textStyle,
    super.labelTextStyle,
  }) : super(
         height: 32,
         padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
         child: Semantics(
           checked: checked,
           child: Row(
             mainAxisSize: MainAxisSize.min,
             children: [
               SizedBox(
                 width: 22,
                 child: checked
                     ? const Icon(CupertinoIcons.checkmark, size: 14)
                     : null,
               ),
               Flexible(
                 child: DefaultTextStyle.merge(
                   style: const TextStyle(
                     fontSize: 13,
                     fontWeight: FontWeight.w400,
                   ),
                   maxLines: 2,
                   overflow: TextOverflow.ellipsis,
                   child: child,
                 ),
               ),
             ],
           ),
         ),
       );

  final bool checked;
}
