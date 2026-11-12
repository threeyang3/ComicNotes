import 'native_glass.dart';
import 'tokens.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
        height: 40,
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
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          );

    final toolbar = AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: child.foregroundColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: compact ? 48 : null,
      automaticallyImplyLeading: false,
      leadingWidth: CNNativeGlass.available ? 50 : 42,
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
    this.reserveWindowButtons = true,
  });

  static bool available = false;
  static const height = 44.0;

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
  }) => IconButton.styleFrom(
    foregroundColor: foregroundColor ?? CNPalette.of(context).textSecondary,
    fixedSize: const Size.square(30),
    minimumSize: const Size.square(30),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  final VoidCallback onBack;
  final List<Widget> actions;
  final Widget? title;
  final Color? foregroundColor;
  final bool reserveWindowButtons;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
    child: AppBar(
      primary: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 36,
      leadingWidth: reserveWindowButtons ? 95 : 30,
      leading: Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          style: buttonStyle(context, foregroundColor: foregroundColor),
          onPressed: onBack,
          icon: const Icon(CupertinoIcons.chevron_left, size: 14),
        ),
      ),
      title: title,
      centerTitle: true,
      actions: actions,
    ),
  );
}

/// Shared desktop menu row. Height is a minimum, so large text can grow rather
/// than clip. Long labels receive a finite width and preserve checked semantics.
class CNCheckedMenuItem<T> extends PopupMenuItem<T> {
  CNCheckedMenuItem({
    super.key,
    required super.value,
    required bool checked,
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
}
