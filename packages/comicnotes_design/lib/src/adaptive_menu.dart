import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        showCupertinoModalPopup;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'modal_activity.dart';

// AppKit menu tracking runs a nested event loop. A second right-click can
// reach another card before the first request returns; never nest popUp calls.
bool _nativeMenuShowing = false;

String _menuText(Widget? child, BuildContext context) {
  if (child is Text) return child.data ?? child.textSpan?.toPlainText() ?? '';
  if (child is RichText) return child.text.toPlainText();
  if (child is Builder) return _menuText(child.builder(context), context);
  if (child is Semantics) return _menuText(child.child, context);
  if (child is Flexible) return _menuText(child.child, context);
  if (child is Tooltip) return _menuText(child.child, context);
  if (child is ListTile) {
    return [
      _menuText(child.title, context),
      _menuText(child.subtitle, context),
    ].where((value) => value.isNotEmpty).join(' ');
  }
  if (child is DefaultTextStyle) return _menuText(child.child, context);
  if (child is SingleChildRenderObjectWidget)
    return _menuText(child.child, context);
  if (child is Flex) {
    return child.children
        .map((item) => _menuText(item, context))
        .where((text) => text.isNotEmpty)
        .join(' ');
  }
  return '';
}

/// AppKit context menus are independent of macOS 26's glass platform views.
/// Existing typed menu values stay in Dart; only positional IDs cross the bridge.
Future<T?> cnShowMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  Offset? globalPosition,
  T? initialValue,
  String? semanticLabel,
  bool useRootNavigator = false,
}) async {
  if (items.isEmpty) return null;
  final platform = Theme.of(context).platform;
  final supported = items.every(
    (item) => item is PopupMenuItem<T> || item is PopupMenuDivider,
  );
  if (!kIsWeb && platform == TargetPlatform.macOS && supported) {
    if (_nativeMenuShowing) return null;
    final overlay =
        Navigator.of(
              context,
              rootNavigator: useRootNavigator,
            ).overlay!.context.findRenderObject()!
            as RenderBox;
    final origin =
        globalPosition ??
        overlay.localToGlobal(Offset(position?.left ?? 0, position?.top ?? 0));
    try {
      int? selected;
      _nativeMenuShowing = true;
      try {
        selected = await CNModalActivity.during(
          () => const MethodChannel('comicnotes/context-menu')
              .invokeMethod<int>('show', {
                'x': origin.dx,
                'y': origin.dy,
                'label': semanticLabel ?? '',
                'items': [
                  for (var index = 0; index < items.length; index++)
                    if (items[index] case final PopupMenuItem<T> item)
                      {
                        'id': index,
                        'label': _menuText(item.child, context),
                        'enabled': item.enabled,
                        'checked': item is CheckedPopupMenuItem<T>
                            ? item.checked
                            : item.child is Semantics &&
                                      (item.child as Semantics)
                                              .properties
                                              .checked ==
                                          true ||
                                  initialValue != null &&
                                      item.value == initialValue,
                      }
                    else
                      {'separator': true},
                ],
              }),
        );
      } finally {
        _nativeMenuShowing = false;
      }
      if (selected == null || selected < 0 || selected >= items.length)
        return null;
      final item = items[selected];
      if (item is! PopupMenuItem<T> || !item.enabled || !context.mounted)
        return null;
      item.onTap?.call();
      return item.value;
    } on MissingPluginException {
      // Older hosts and widget previews keep a themed, usable fallback.
    }
  }
  if (!context.mounted) return null;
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
                    onPressed: () => Navigator.pop(sheetContext, index),
                    child: Opacity(
                      opacity: item.enabled ? 1 : .4,
                      child: Text(_menuText(item.child, context)),
                    ),
                  ),
                ),
              ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheetContext),
          child: const Text('取消'),
        ),
      ),
    );
    if (selected == null || !context.mounted) return null;
    final item = items[selected] as PopupMenuItem<T>;
    item.onTap?.call();
    return item.value;
  }
  final overlay =
      Navigator.of(
            context,
            rootNavigator: useRootNavigator,
          ).overlay!.context.findRenderObject()!
          as RenderBox;
  return showMenu<T>(
    context: context,
    items: items,
    initialValue: initialValue,
    semanticLabel: semanticLabel,
    useRootNavigator: useRootNavigator,
    position:
        position ??
        RelativeRect.fromSize(
          overlay.globalToLocal(globalPosition ?? Offset.zero) & Size.zero,
          overlay.size,
        ),
  );
}

/// Preserves PopupMenuButton's typed entries and toolbar integration while
/// using the host menu on macOS, including systems without Liquid Glass.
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
    final platform = Theme.of(context).platform;
    if (platform != TargetPlatform.macOS && platform != TargetPlatform.iOS) {
      super.showButtonMenu();
      return;
    }
    if (_showing || !widget.enabled) return;
    final entries = widget.itemBuilder(context);
    if (entries.isEmpty) return;
    final box = context.findRenderObject()! as RenderBox;
    final origin =
        box.localToGlobal(Offset(0, box.size.height)) + widget.offset;
    _showing = true;
    T? value;
    try {
      widget.onOpened?.call();
      value = await cnShowMenu<T>(
        context: context,
        items: entries,
        initialValue: widget.initialValue,
        globalPosition: origin,
        semanticLabel: widget.tooltip,
        useRootNavigator: widget.useRootNavigator,
      );
    } finally {
      _showing = false;
      if (mounted) {
        if (value == null) {
          widget.onCanceled?.call();
        } else {
          widget.onSelected?.call(value);
        }
      }
    }
  }
}
