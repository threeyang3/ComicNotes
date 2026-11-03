import 'native_glass.dart';
import 'dart:ui';
import 'package:flutter/material.dart';

/// A restrained glass-like control surface, not Apple's native Liquid Glass.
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final opaque = MediaQuery.maybeOf(context)?.highContrast ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .18 : .07),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: opaque ? 0 : 18,
            sigmaY: opaque ? 0 : 18,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [
                        Color(opaque ? 0xff393a3e : 0xe6393a3e),
                        Color(opaque ? 0xff27282c : 0xdb27282c),
                      ]
                    : [
                        Color(opaque ? 0xffffffff : 0xf5ffffff),
                        Color(opaque ? 0xfff0f1f5 : 0xd9f0f1f5),
                      ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: dark ? .14 : .75),
                width: .7,
              ),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

class CNGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const CNGlassAppBar({
    super.key,
    required this.child,
    this.leadingBackground = true,
  });
  final AppBar child;
  final bool leadingBackground;
  @override
  Size get preferredSize => const Size.fromHeight(74);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
    child: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: child.foregroundColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      automaticallyImplyLeading: false,
      leadingWidth: CNNativeGlass.available ? 50 : 42,
      leading: Center(
        child: CNGlass(
          radius: 20,
          background: leadingBackground,
          child: child.leading ?? const BackButton(),
        ),
      ),
      title: child.title,
      titleSpacing: 14,
      centerTitle: child.centerTitle ?? false,
      actions: [
        if (child.actions?.isNotEmpty ?? false)
          Center(
            child: CNGlass(
              radius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: child.actions!,
              ),
            ),
          ),
      ],
    ),
  );
}

/// Desktop menu row; Material's CheckedPopupMenuItem embeds a mobile ListTile.
class CNCheckedMenuItem<T> extends PopupMenuItem<T> {
  CNCheckedMenuItem({
    super.key,
    required super.value,
    required bool checked,
    required Widget child,
  }) : super(
         height: 30,
         padding: const EdgeInsets.symmetric(horizontal: 12),
         child: Semantics(
           checked: checked,
           child: Row(
             children: [
               SizedBox(
                 width: 22,
                 child: checked ? const Icon(Icons.check, size: 15) : null,
               ),
               DefaultTextStyle.merge(
                 style: const TextStyle(
                   fontSize: 13,
                   fontWeight: FontWeight.w400,
                 ),
                 child: child,
               ),
             ],
           ),
         ),
       );
}
