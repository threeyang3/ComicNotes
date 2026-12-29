import 'dart:math' show min;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoIcons,
        showCupertinoModalPopup;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'glass.dart' show CNCheckedMenuItem, CNLiquidGlass, CNLiquidGlassScope;
import 'modal_activity.dart';
import 'native_glass.dart';
import 'tokens.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final _menuOwners = Expando<Object>('comicnotes-menu-owner');

bool _hasRegularTouchMenuViewport(BuildContext context) =>
    CNTheme.usesTouchLayout(context) &&
    !CNBreakpoints.isCompactViewport(MediaQuery.sizeOf(context));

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
        .where((value) => value.isNotEmpty)
        .join(' ');
  }
  return '';
}

List<PopupMenuEntry<T>> _desktopEntries<T>(
  BuildContext context,
  List<PopupMenuEntry<T>> items,
) {
  final theme = Theme.of(context);
  if (!const {
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  }.contains(theme.platform))
    return items;
  final style = theme.textTheme.bodyMedium?.copyWith(fontSize: 13);
  final labelStyle =
      theme.popupMenuTheme.labelTextStyle ??
      WidgetStateProperty.resolveWith<TextStyle?>(
        (states) => style?.copyWith(
          color: states.contains(WidgetState.disabled)
              ? theme.colorScheme.onSurface.withValues(alpha: .38)
              : theme.colorScheme.onSurface,
        ),
      );
  return [
    for (final item in items)
      if (item is CheckedPopupMenuItem<T>)
        CNCheckedMenuItem<T>(
          key: item.key,
          value: item.value,
          checked: item.checked,
          enabled: item.enabled,
          onTap: item.onTap,
          mouseCursor: item.mouseCursor,
          labelTextStyle: item.labelTextStyle ?? labelStyle,
          child: item.child ?? const SizedBox.shrink(),
        )
      else if (item is PopupMenuItem<T> && item.runtimeType == PopupMenuItem<T>)
        PopupMenuItem<T>(
          key: item.key,
          value: item.value,
          enabled: item.enabled,
          onTap: item.onTap,
          height: item.height == kMinInteractiveDimension ? 32 : item.height,
          padding:
              item.padding ??
              const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          textStyle: item.textStyle ?? style,
          labelTextStyle: item.labelTextStyle ?? labelStyle,
          mouseCursor: item.mouseCursor,
          child: item.child,
        )
      else
        // Preserve custom entry subclasses, callbacks and semantics unchanged.
        item,
  ];
}

List<PopupMenuEntry<T>> _tabletEntries<T>(List<PopupMenuEntry<T>> items) => [
  for (final item in items)
    if (item is CheckedPopupMenuItem<T> &&
        item.height < CNLayout.minTouchTarget &&
        item.runtimeType == CheckedPopupMenuItem<T>)
      CheckedPopupMenuItem<T>(
        key: item.key,
        value: item.value,
        checked: item.checked,
        enabled: item.enabled,
        onTap: item.onTap,
        height: CNLayout.minTouchTarget,
        padding: item.padding,
        labelTextStyle: item.labelTextStyle,
        mouseCursor: item.mouseCursor,
        child: item.child,
      )
    else if (item is PopupMenuItem<T> &&
        item.height < CNLayout.minTouchTarget &&
        {PopupMenuItem<T>, CNCheckedMenuItem<T>}.contains(item.runtimeType))
      PopupMenuItem<T>(
        key: item.key,
        value: item.value,
        enabled: item.enabled,
        onTap: item.onTap,
        height: CNLayout.minTouchTarget,
        padding: item.padding,
        textStyle: item.textStyle,
        labelTextStyle: item.labelTextStyle,
        mouseCursor: item.mouseCursor,
        child: item.child,
      )
    else
      item,
];

List<Widget> _compactMenuActions<T>(
  BuildContext context,
  List<PopupMenuEntry<T>> items,
  T? initialValue,
  ValueChanged<int> select,
) {
  final actions = <Widget>[];
  PopupMenuDivider? divider;
  for (final (index, entry) in items.indexed) {
    if (entry is PopupMenuDivider) {
      divider = actions.isEmpty ? null : entry;
      continue;
    }
    if (entry is! PopupMenuItem<T>) continue;
    if (divider != null) {
      actions.add(
        ExcludeSemantics(
          child: SizedBox(
            height: divider.height,
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
          ),
        ),
      );
      divider = null;
    }
    final checked = switch (entry) {
      CNCheckedMenuItem<T>() => entry.checked,
      CheckedPopupMenuItem<T>() => entry.checked,
      _ => initialValue == null ? null : entry.value == initialValue,
    };
    final label = Text(
      _menuText(entry.child, context),
      textAlign: TextAlign.center,
    );
    actions.add(
      Semantics(
        enabled: entry.enabled,
        checked: checked,
        child: IgnorePointer(
          ignoring: !entry.enabled,
          child: CupertinoActionSheetAction(
            isDefaultAction: checked == true,
            onPressed: () {
              if (entry.enabled) select(index);
            },
            child: Opacity(
              opacity: entry.enabled ? 1 : .4,
              child: checked == true
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        const Icon(CupertinoIcons.checkmark, size: 16),
                        Flexible(child: label),
                      ],
                    )
                  : label,
            ),
          ),
        ),
      ),
    );
  }
  return actions;
}

/// Routes own input and focus. Do not call NSMenu.popUp across a platform
/// channel: firstResponder restoration alone cannot repair consumed releases.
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
      final touch = CNTheme.usesTouchLayout(context);
      final anchoredTablet =
          _hasRegularTouchMenuViewport(context) &&
          (position != null || globalPosition != null);
      if (touch && supported && !anchoredTablet) {
        final selected = await showCupertinoModalPopup<int>(
          context: context,
          useRootNavigator: useRootNavigator,
          builder: (sheetContext) => CupertinoActionSheet(
            title: semanticLabel == null ? null : Text(semanticLabel),
            actions: _compactMenuActions(
              context,
              items,
              initialValue,
              (index) => Navigator.pop(sheetContext, index),
            ),
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(sheetContext),
              child: Text(tr('取消')),
            ),
          ),
        );
        if (selected == null ||
            !context.mounted ||
            selected < 0 ||
            selected >= items.length)
          return null;
        final item = items[selected];
        if (item is! PopupMenuItem<T> || !item.enabled) return null;
        item.onTap?.call();
        return item.value;
      }
      final overlay = navigator.overlay?.context.findRenderObject();
      if (overlay is! RenderBox || !overlay.attached || !overlay.hasSize)
        return null;
      final anchor =
          position ??
          RelativeRect.fromSize(
            overlay.globalToLocal(globalPosition ?? Offset.zero) & Size.zero,
            overlay.size,
          );
      final entries = anchoredTablet
          ? _tabletEntries(items)
          : _desktopEntries(context, items);
      final popupConstraints = anchoredTablet
          ? (constraints ?? const BoxConstraints(minWidth: 168, maxWidth: 300))
                .enforce(
                  BoxConstraints(
                    maxHeight: min(
                      540,
                      MediaQuery.sizeOf(context).height * .72,
                    ),
                  ),
                )
          : constraints;
      final mac = platform == TargetPlatform.macOS;
      final selected = mac && !kIsWeb && CNNativeGlass.available
          ? await navigator.push<T>(
              _MacMenuRoute(
                position: anchor,
                entries: entries,
                initialValue: initialValue,
                label:
                    semanticLabel ??
                    MaterialLocalizations.of(context).popupMenuLabel,
                barrierLabel: MaterialLocalizations.of(
                  context,
                ).menuDismissLabel,
                capturedThemes: InheritedTheme.capture(
                  from: context,
                  to: navigator.context,
                ),
                menuPadding: menuPadding,
                constraints: constraints,
                shadowColor: shadowColor,
                elevation: elevation,
                color: color,
                surfaceTintColor: surfaceTintColor,
                shape: shape,
                clipBehavior: clipBehavior,
                settings: routeSettings,
                requestFocus: requestFocus ?? true,
              ),
            )
          : await showMenu<T>(
              context: context,
              items: entries,
              initialValue: initialValue,
              semanticLabel: semanticLabel,
              useRootNavigator: useRootNavigator,
              requestFocus: requestFocus ?? true,
              elevation: elevation,
              shadowColor: shadowColor,
              surfaceTintColor: surfaceTintColor,
              shape: shape,
              menuPadding:
                  menuPadding ??
                  (anchoredTablet
                      ? const EdgeInsets.symmetric(vertical: 4)
                      : null),
              color: color,
              constraints: popupConstraints,
              clipBehavior: clipBehavior,
              routeSettings: routeSettings,
              popUpAnimationStyle: mac
                  ? AnimationStyle.noAnimation
                  : popUpAnimationStyle,
              position: anchor,
            );
      return context.mounted ? selected : null;
    });
  } finally {
    if (identical(_menuOwners[navigator], owner)) _menuOwners[navigator] = null;
  }
}

class _MacMenuRoute<T> extends PopupRoute<T> {
  _MacMenuRoute({
    required this.position,
    required this.entries,
    required this.initialValue,
    required this.label,
    required this.barrierLabel,
    required this.capturedThemes,
    required this.menuPadding,
    required this.constraints,
    required this.shadowColor,
    required this.elevation,
    required this.color,
    required this.surfaceTintColor,
    required this.shape,
    required this.clipBehavior,
    super.settings,
    super.requestFocus,
  }) : super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  final RelativeRect position;
  final List<PopupMenuEntry<T>> entries;
  final T? initialValue;
  final String label;
  final CapturedThemes capturedThemes;
  final EdgeInsetsGeometry? menuPadding;
  final BoxConstraints? constraints;
  final Color? shadowColor;
  final double? elevation;
  final Color? color, surfaceTintColor;
  final ShapeBorder? shape;
  final Clip clipBehavior;
  final _initialItem = GlobalKey();

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  void install() {
    super.install();
    if (initialValue == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_initialItem.currentContext case final context?) {
        Scrollable.ensureVisible(context);
      }
    });
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final selectedIndex = initialValue == null
        ? -1
        : entries.indexWhere((item) => item.represents(initialValue));
    return CustomSingleChildLayout(
      delegate: _MacMenuPlacement(
        position,
        MediaQuery.paddingOf(context),
        Directionality.of(context),
      ),
      child: capturedThemes.wrap(
        Builder(
          builder: (context) {
            final popup = PopupMenuTheme.of(context);
            final theme = Theme.of(context);
            final prefersGlass = CNLiquidGlassScope.isEnabled(context);
            final oldColor =
                color ??
                popup.color ??
                (theme.useMaterial3
                    ? theme.colorScheme.surfaceContainer
                    : theme.cardColor);
            final oldTint = surfaceTintColor ?? popup.surfaceTintColor;
            final oldShape =
                shape ??
                popup.shape ??
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    theme.useMaterial3 ? 4 : 2,
                  ),
                );
            const radius = 14.0;
            const corners = BorderRadius.all(Radius.circular(radius));
            final edge =
                (theme.brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black)
                    .withValues(alpha: .20);
            final depth =
                elevation ??
                popup.elevation ??
                (theme.useMaterial3 ? 3.0 : 8.0);
            return ValueListenableBuilder(
              valueListenable: CNNativeGlass.systemAllowsGlass,
              builder: (context, allowed, child) {
                final active = prefersGlass && allowed;
                return Material(
                  type: MaterialType.card,
                  animationDuration: Duration.zero,
                  elevation: depth,
                  color: active ? Colors.transparent : oldColor,
                  surfaceTintColor: active ? Colors.transparent : oldTint,
                  shadowColor:
                      shadowColor ??
                      popup.shadowColor ??
                      theme.colorScheme.shadow,
                  shape: active
                      ? RoundedRectangleBorder(
                          borderRadius: corners,
                          side: BorderSide(color: edge, width: .6),
                        )
                      : oldShape,
                  clipBehavior: active ? Clip.antiAlias : clipBehavior,
                  child: child,
                );
              },
              child: CNLiquidGlass(
                radius: radius,
                // Material restores the original fill at its original opacity.
                child: ConstrainedBox(
                  constraints:
                      constraints ??
                      const BoxConstraints(minWidth: 112, maxWidth: 280),
                  child: IntrinsicWidth(
                    stepWidth: 56,
                    child: Semantics(
                      role: SemanticsRole.menu,
                      scopesRoute: true,
                      namesRoute: true,
                      explicitChildNodes: true,
                      label: label,
                      child: SingleChildScrollView(
                        padding:
                            menuPadding ??
                            popup.menuPadding ??
                            const EdgeInsets.symmetric(vertical: 8),
                        child: ListBody(
                          children: [
                            for (var index = 0; index < entries.length; index++)
                              if (index == selectedIndex)
                                ColoredBox(
                                  key: _initialItem,
                                  color: Theme.of(context).highlightColor,
                                  child: entries[index],
                                )
                              else
                                entries[index],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MacMenuPlacement extends SingleChildLayoutDelegate {
  const _MacMenuPlacement(this.position, this.padding, this.direction);

  final RelativeRect position;
  final EdgeInsets padding;
  final TextDirection direction;

  EdgeInsets get _insets => padding + const EdgeInsets.all(8);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest).deflate(_insets);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final insets = _insets;
    final growLeft =
        position.left > position.right ||
        position.left == position.right && direction == TextDirection.rtl;
    final x = growLeft
        ? size.width - position.right - childSize.width
        : position.left;
    return Offset(
      x.clamp(
        insets.left,
        (size.width - childSize.width - insets.right).clamp(
          insets.left,
          double.infinity,
        ),
      ),
      position.top.clamp(
        insets.top,
        (size.height - childSize.height - insets.bottom).clamp(
          insets.top,
          double.infinity,
        ),
      ),
    );
  }

  @override
  bool shouldRelayout(_MacMenuPlacement oldDelegate) =>
      position != oldDelegate.position ||
      padding != oldDelegate.padding ||
      direction != oldDelegate.direction;
}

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
    final selectedCallback = widget.onSelected;
    final cancelledCallback = widget.onCanceled;
    T? value;
    var completed = false;
    try {
      final entries = widget.itemBuilder(context);
      if (entries.isEmpty || !mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final menuTop = widget.position == PopupMenuPosition.over
          ? 0.0
          : box.size.height;
      final origin = box.localToGlobal(Offset(0, menuTop)) + widget.offset;
      RelativeRect? position;
      if (_hasRegularTouchMenuViewport(context)) {
        final overlay = Navigator.of(
          context,
          rootNavigator: widget.useRootNavigator,
        ).overlay?.context.findRenderObject();
        if (overlay is RenderBox && overlay.attached && overlay.hasSize) {
          final right =
              box.localToGlobal(Offset(box.size.width, menuTop)) +
              widget.offset;
          position = RelativeRect.fromSize(
            Rect.fromPoints(
              overlay.globalToLocal(origin),
              overlay.globalToLocal(right),
            ),
            overlay.size,
          );
        }
      }
      widget.onOpened?.call();
      if (!mounted) return;
      value = await cnShowMenu<T>(
        context: context,
        items: entries,
        initialValue: widget.initialValue,
        position: position,
        globalPosition: origin,
        semanticLabel: widget.tooltip,
        useRootNavigator: widget.useRootNavigator,
        requestFocus: widget.requestFocus,
        elevation: widget.elevation,
        shadowColor: widget.shadowColor,
        surfaceTintColor: widget.surfaceTintColor,
        shape: widget.shape,
        menuPadding: widget.menuPadding,
        color: widget.color,
        constraints: widget.constraints,
        clipBehavior: widget.clipBehavior,
        routeSettings: widget.routeSettings,
        popUpAnimationStyle: widget.popUpAnimationStyle,
      );
      completed = true;
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'comicnotes menus',
          context: ErrorDescription('while presenting an application menu'),
        ),
      );
    } finally {
      _showing = false;
    }
    if (!completed || !mounted) return;
    if (value == null) {
      cancelledCallback?.call();
    } else {
      selectedCallback?.call(value);
    }
  }
}
