import 'package:flutter/cupertino.dart'
    show CupertinoActionSheet, CupertinoActionSheetAction, showCupertinoModalPopup;
import 'package:flutter/material.dart';

import 'modal_activity.dart';

// Scope the guard to the owning Navigator, not the process or a native view.
final _menuOwners = Expando<Object>('comicnotes-menu-owner');

String _menuText(Widget? child, BuildContext context) {
  if (child is Text) return child.data ?? child.textSpan?.toPlainText() ?? '';
  if (child is RichText) return child.text.toPlainText();
  if (child is Builder) return _menuText(child.builder(context), context);
  if (child is Semantics) return _menuText(child.child, context);
  if (child is Flexible) return _menuText(child.child, context);
  if (child is Tooltip) return _menuText(child.child, context);
  if (child is ListTile) {
    return [_menuText(child.title, context), _menuText(child.subtitle, context)]
        .where((value) => value.isNotEmpty).join(' ');
  }
  if (child is DefaultTextStyle) return _menuText(child.child, context);
  if (child is SingleChildRenderObjectWidget) return _menuText(child.child, context);
  if (child is Flex) {
    return child.children.map((item) => _menuText(item, context))
        .where((value) => value.isNotEmpty).join(' ');
  }
  return '';
}

/// Application menus use the event loop of the controls that opened them.
///
/// NSMenu tracking through a synchronous platform callback can consume pointer
/// releases and re-enter the engine. Restoring firstResponder alone cannot
/// repair that sequence. Flutter routes own pointer cancellation, keyboard
/// focus and the modal barrier; the macOS system menu bar remains native.
Future<T?> cnShowMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  Offset? globalPosition,
  T? initialValue,
  String? semanticLabel,
  bool useRootNavigator = false,
  bool? requestFocus,
  double? elevation,
  Color? shadowColor,
  Color? surfaceTintColor,
  ShapeBorder? shape,
  EdgeInsetsGeometry? menuPadding,
  Color? color,
  BoxConstraints? constraints,
  Clip clipBehavior = Clip.none,
  RouteSettings? routeSettings,
  AnimationStyle? popUpAnimationStyle,
}) async {
  if (!context.mounted || items.isEmpty) return null;
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  if (_menuOwners[navigator] != null) return null;
  final owner = Object();
  _menuOwners[navigator] = owner;
  try {
    return await CNModalActivity.during<T?>(() async {
      final platform = Theme.of(context).platform;
      final supported = items.every(
        (item) => item is PopupMenuItem<T> || item is PopupMenuDivider,
      );
      if (platform == TargetPlatform.iOS && supported) {
        final selected = await showCupertinoModalPopup<int>(
          context: context,
          useRootNavigator: useRootNavigator,
          builder: (sheetContext) => CupertinoActionSheet(
            title: semanticLabel == null ? null : Text(semanticLabel),
            actions: [
              for (var index = 0; index < items.length; index++)
                if (items[index] case final PopupMenuItem<T> item)
                  Semantics(
                    enabled: item.enabled,
                    child: IgnorePointer(
                      ignoring: !item.enabled,
                      child: CupertinoActionSheetAction(
                        isDefaultAction: item is CheckedPopupMenuItem<T>
                            ? item.checked
                            : initialValue != null && item.value == initialValue,
                        onPressed: () {
                          if (item.enabled) Navigator.pop(sheetContext, index);
                        },
                        child: Opacity(opacity: item.enabled ? 1 : .4,
                          child: Text(_menuText(item.child, context))),
                      ),
                    ),
                  ),
            ],
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(sheetContext), child: const Text('取消')),
          ),
        );
        if (selected == null || !context.mounted ||
            selected < 0 || selected >= items.length) return null;
        final item = items[selected];
        if (item is! PopupMenuItem<T> || !item.enabled) return null;
        item.onTap?.call();
        return item.value;
      }
      final overlay = navigator.overlay?.context.findRenderObject();
      if (overlay is! RenderBox || !overlay.attached || !overlay.hasSize) return null;
      final selected = await showMenu<T>(
        context: context, items: items, initialValue: initialValue,
        semanticLabel: semanticLabel, useRootNavigator: useRootNavigator,
        requestFocus: requestFocus ?? true, elevation: elevation,
        shadowColor: shadowColor, surfaceTintColor: surfaceTintColor,
        shape: shape, menuPadding: menuPadding, color: color,
        constraints: constraints, clipBehavior: clipBehavior, routeSettings: routeSettings,
        // Do not leave a fading desktop barrier intercepting the next click.
        // Navigator restores focus; no timer is allowed to steal it afterwards.
        popUpAnimationStyle: platform == TargetPlatform.macOS
            ? AnimationStyle.noAnimation : popUpAnimationStyle,
        position: position ?? RelativeRect.fromSize(
          overlay.globalToLocal(globalPosition ?? Offset.zero) & Size.zero, overlay.size),
      );
      return context.mounted ? selected : null;
    });
  } finally {
    if (identical(_menuOwners[navigator], owner)) _menuOwners[navigator] = null;
  }
}

/// Typed popup values and styling remain intact. Native glass must leave this
/// widget in Flutter rather than extracting a second NSMenu lifecycle.
class CNPopupMenuButton<T> extends PopupMenuButton<T> {
  const CNPopupMenuButton({
    super.key,
    required super.itemBuilder,
    super.initialValue,
    super.onOpened,
    super.onSelected,
    super.onCanceled,
    super.tooltip,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.padding,
    super.menuPadding,
    super.child,
    super.borderRadius,
    super.splashRadius,
    super.icon,
    super.iconSize,
    super.offset,
    super.enabled,
    super.shape,
    super.color,
    super.iconColor,
    super.enableFeedback,
    super.constraints,
    super.position,
    super.clipBehavior,
    super.useRootNavigator,
    super.popUpAnimationStyle,
    super.routeSettings,
    super.style,
    super.requestFocus,
  });

  @override
  PopupMenuButtonState<T> createState() => _CNPopupMenuButtonState<T>();
}

class _CNPopupMenuButtonState<T> extends PopupMenuButtonState<T> {
  bool _showing = false;

  @override
  void showButtonMenu() async {
    if (!mounted || _showing || !widget.enabled) return;
    _showing = true;
    // Freeze callbacks with the displayed entries. A background rebuild must
    // not reinterpret a clicked value using another book's new callback.
    final selectedCallback = widget.onSelected;
    final cancelledCallback = widget.onCanceled;
    T? value;
    var completed = false;
    try {
      final entries = widget.itemBuilder(context);
      if (entries.isEmpty || !mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final origin = box.localToGlobal(Offset(0,
          widget.position == PopupMenuPosition.over ? 0 : box.size.height)) + widget.offset;
      widget.onOpened?.call();
      if (!mounted) return;
      value = await cnShowMenu<T>(
        context: context, items: entries, initialValue: widget.initialValue,
        globalPosition: origin, semanticLabel: widget.tooltip,
        useRootNavigator: widget.useRootNavigator, requestFocus: widget.requestFocus,
        elevation: widget.elevation, shadowColor: widget.shadowColor,
        surfaceTintColor: widget.surfaceTintColor, shape: widget.shape,
        menuPadding: widget.menuPadding, color: widget.color,
        constraints: widget.constraints, clipBehavior: widget.clipBehavior,
        routeSettings: widget.routeSettings, popUpAnimationStyle: widget.popUpAnimationStyle,
      );
      completed = true;
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error, stack: stack, library: 'comicnotes menus',
        context: ErrorDescription('while presenting an application menu'),
      ));
    } finally {
      _showing = false;
    }
    if (!completed || !mounted) return;
    // Actions run after release. Opening another dialog must not be followed
    // by stale focus restoration to the old control.
    if (value == null) {
      cancelledCallback?.call();
    } else {
      selectedCallback?.call(value);
    }
  }
}
