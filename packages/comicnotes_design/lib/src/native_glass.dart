import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'modal_activity.dart';

/// Slider with non-committing hover/drag preview notifications.
class CNPreviewSlider extends Slider {
  const CNPreviewSlider({
    super.key,
    required super.value,
    required super.onChanged,
    super.onChangeEnd,
    super.min,
    super.max,
    super.divisions,
    super.label,
    required this.onPreview,
  });
  final ValueChanged<double?> onPreview;
}

/// Public AppKit platform views; enabled only after the host confirms macOS 26.
abstract final class CNNativeGlass {
  static bool available = false;
  static Future<void> initialize() async {
    try {
      available =
          await const MethodChannel(
            'comicnotes/native-glass',
          ).invokeMethod<bool>('available') ??
          false;
    } on MissingPluginException {
      available = false;
    }
  }

  static Widget? surface(
    BuildContext context,
    Widget child,
    double radius, {
    bool background = true,
  }) {
    if (!available) return null;
    final items = <Map<String, Object?>>[];
    final callbacks = <String, void Function(Object?)>{};
    String text(Widget? w) {
      if (w is Text) return w.data ?? '';
      if (w is Builder) return text(w.builder(context));
      if (w is Row) return w.children.map(text).join();
      if (w is DefaultTextStyle) return text(w.child);
      if (w is Semantics) return text(w.child);
      if (w is Center) return text(w.child);
      if (w is Flexible) return text(w.child);
      if (w is SingleChildRenderObjectWidget) return text(w.child);
      return '';
    }

    String? symbol(Widget? w) {
      if (w is Padding) return symbol(w.child);
      if (w is Row) {
        for (final child in w.children) {
          final value = symbol(child);
          if (value != null) return value;
        }
        return null;
      }
      final icon = w is Icon ? w.icon : null;
      return {
        CupertinoIcons.chevron_left: 'chevron.left',
        CupertinoIcons.chevron_right: 'chevron.right',
        CupertinoIcons.chevron_down: 'chevron.down',
        CupertinoIcons.arrow_left: 'arrow.left',
        CupertinoIcons.sort_down: 'line.3.horizontal.decrease',
        CupertinoIcons.line_horizontal_3_decrease: 'line.3.horizontal.decrease',
        CupertinoIcons.arrow_up_arrow_down: 'arrow.up.arrow.down',
        CupertinoIcons.slider_horizontal_3: 'slider.horizontal.3',
        CupertinoIcons.square_grid_2x2: 'square.grid.2x2',
        CupertinoIcons.rectangle_grid_2x2: 'rectangle.grid.2x2',
        CupertinoIcons.list_bullet: 'list.bullet',
        CupertinoIcons.collections: 'rectangle.stack',
        CupertinoIcons.square_stack: 'square.stack',
        CupertinoIcons.rectangle_on_rectangle: 'rectangle.on.rectangle',
        CupertinoIcons.plus: 'plus',
        CupertinoIcons.square_arrow_down: 'square.and.arrow.down',
        CupertinoIcons.square_arrow_up: 'square.and.arrow.up',
        CupertinoIcons.book: 'book',
        CupertinoIcons.arrow_up_left_arrow_down_right:
            'arrow.up.left.and.arrow.down.right',
        CupertinoIcons.pencil: 'pencil',
        CupertinoIcons.folder: 'folder',
        CupertinoIcons.ellipsis: 'ellipsis',
        CupertinoIcons.ellipsis_circle: 'ellipsis.circle',
        CupertinoIcons.tag: 'tag',
        CupertinoIcons.checkmark_circle: 'checkmark.circle',
        CupertinoIcons.checkmark_circle_fill: 'checkmark.circle.fill',
        CupertinoIcons.bookmark: 'bookmark',
        CupertinoIcons.doc_on_doc: 'doc.on.doc',
        CupertinoIcons.doc_text: 'doc.text',
        CupertinoIcons.link: 'link',
        CupertinoIcons.search: 'magnifyingglass',
        CupertinoIcons.arrow_clockwise: 'arrow.clockwise',
        CupertinoIcons.arrow_uturn_left: 'arrow.uturn.left',
        CupertinoIcons.photo_on_rectangle: 'photo.on.rectangle',
        CupertinoIcons.viewfinder: 'viewfinder',
        CupertinoIcons.eye: 'eye',
        CupertinoIcons.square_stack_3d_up: 'square.stack.3d.up',
        CupertinoIcons.cloud_download: 'icloud.and.arrow.down',
        CupertinoIcons.xmark: 'xmark',
        CupertinoIcons.xmark_circle: 'xmark.circle',
        CupertinoIcons.trash: 'trash',
        CupertinoIcons.rotate_right: 'rotate.right',
        Icons.checklist_rounded: 'checklist',
      }[icon];
    }

    bool collect(Widget? w) {
      if (w == null) return true;
      if (w is Row) return w.children.every(collect);
      if (w is Center) return collect(w.child);
      if (w is Expanded) return collect(w.child);
      if (w is SizedBox) return collect(w.child);
      if (w is Padding) return collect(w.child);
      final id = '${items.length}';
      if (w is BackButton) {
        items.add({
          'id': id,
          'kind': 'button',
          'label': '返回',
          'symbol': 'chevron.left',
          'enabled': true,
        });
        callbacks[id] = (_) =>
            (w.onPressed ?? () => Navigator.maybePop(context))();
      } else if (w is IconButton) {
        final active = w.isSelected == true;
        items.add({
          'id': id,
          'kind': 'button',
          'label': w.tooltip ?? '',
          'symbol':
              symbol(active ? w.selectedIcon ?? w.icon : w.icon) ?? 'ellipsis',
          'enabled': w.onPressed != null,
          'selected': active || w.color != null,
        });
        callbacks[id] = (_) => w.onPressed?.call();
      } else if (w is PopupMenuButton) {
        final entries = w.itemBuilder(context);
        // A heterogeneous toolbar erases T. Reading onSelected through
        // PopupMenuButton<dynamic> casts (T) -> void to (dynamic) -> void,
        // which fails for typed menus. Preserve the original function and
        // invoke it with the original entry value.
        final Function? onSelected = (w as dynamic).onSelected;
        callbacks['$id:opened'] = (_) => w.onOpened?.call();
        callbacks['$id:canceled'] = (_) => w.onCanceled?.call();
        final options = <Map<String, Object?>>[];
        for (var index = 0; index < entries.length; index++) {
          final entry = entries[index];
          if (entry is PopupMenuItem) {
            final optionId = '$id:$index';
            bool checked = entry is CheckedPopupMenuItem
                ? entry.checked
                : entry.child is Semantics &&
                      (entry.child as Semantics).properties.checked == true;
            options.add({
              'id': optionId,
              'label': text(entry.child),
              'checked': checked,
              'enabled': entry.enabled,
              if (symbol(entry.child) case final value?) 'symbol': value,
            });
            callbacks[optionId] = (_) {
              if (!entry.enabled) return;
              entry.onTap?.call();
              if (onSelected != null) Function.apply(onSelected, [entry.value]);
            };
          } else {
            options.add({'separator': true});
          }
        }
        items.add({
          'id': id,
          'kind': 'menu',
          'label': w.tooltip ?? '',
          'symbol': symbol(w.icon) ?? symbol(w.child) ?? 'ellipsis',
          'options': options,
          'enabled': w.enabled,
        });
      } else if (w is Text) {
        items.add({'id': id, 'kind': 'label', 'label': w.data ?? ''});
      } else if (w is Slider) {
        items.add({
          'id': id,
          'kind': 'slider',
          'min': w.min,
          'max': w.max,
          'value': w.value,
          'label': '阅读进度',
          'enabled': w.onChanged != null,
        });
        if (w is CNPreviewSlider) {
          callbacks['$id:preview'] = (v) =>
              w.onPreview((v as num?)?.toDouble());
        }
        callbacks[id] = (v) {
          final value = (v as num).toDouble();
          w.onChanged?.call(value);
          w.onChangeEnd?.call(value);
        };
      } else {
        return false;
      }
      return true;
    }

    if (!collect(child) || items.isEmpty) return null;
    final flexible = items.any((i) => i['kind'] == 'slider');
    final width = items.fold<double>(
      background ? 16 : 0,
      (n, i) => n + (i['kind'] == 'label' ? 72 : 34),
    );
    return SizedBox(
      width: flexible ? double.infinity : width,
      height: background ? 42 : 34,
      child: _NativeSurface(
        items: items,
        callbacks: callbacks,
        radius: radius,
        background: background,
      ),
    );
  }
}

class _NativeSurface extends StatefulWidget {
  const _NativeSurface({
    required this.items,
    required this.callbacks,
    required this.radius,
    required this.background,
  });
  final List<Map<String, Object?>> items;
  final Map<String, void Function(Object?)> callbacks;
  final double radius;
  final bool background;
  @override
  State<_NativeSurface> createState() => _NativeSurfaceState();
}

class _NativeSurfaceState extends State<_NativeSurface> {
  MethodChannel? channel;
  final _openMenus = <String, VoidCallback>{};
  final _menuSessions = <String, Object?>{};
  final _menuCallbacks = <String, Map<String, void Function(Object?)>>{};
  bool _updatePending = false;
  Map<String, Object?> get params => {
    'items': widget.items,
    'radius': widget.radius,
    'background': widget.background,
  };
  @override
  void didUpdateWidget(covariant _NativeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (jsonEncode(oldWidget.items) != jsonEncode(widget.items)) {
      if (_openMenus.isNotEmpty) {
        _updatePending = true;
      } else {
        channel?.invokeMethod<void>('update', params);
      }
    }
  }

  @override
  void dispose() {
    for (final release in _openMenus.values) {
      release();
    }
    _openMenus.clear();
    _menuSessions.clear();
    _menuCallbacks.clear();
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppKitView(
    viewType: 'comicnotes/native-glass',
    creationParams: params,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      channel = MethodChannel('comicnotes/native-glass/$id');
      channel!.setMethodCallHandler((call) async {
        if (!mounted) return;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final id = args['id'] as String;
        final session = args['session'];
        if (call.method == 'menuOpened') {
          final previous = _openMenus[id];
          if (previous != null && _menuSessions[id] == session) return;
          _openMenus[id] = CNModalActivity.begin();
          _menuSessions[id] = session;
          // A rapid reopen can precede the previous close notification.
          // AppKit still displays the same items until the deferred update.
          final callbacks = _menuCallbacks[id] ?? Map.of(widget.callbacks);
          _menuCallbacks[id] = callbacks;
          previous?.call();
          callbacks['$id:opened']?.call(null);
          return;
        }
        if (call.method == 'menuClosed') {
          if (!_openMenus.containsKey(id) || _menuSessions[id] != session) {
            return;
          }
          final release = _openMenus.remove(id);
          _menuSessions.remove(id);
          final callbacks = _menuCallbacks.remove(id) ?? widget.callbacks;
          try {
            if (release != null) {
              if (args['selected'] != true)
                callbacks['$id:canceled']?.call(null);
            }
          } finally {
            release?.call();
            if (_openMenus.isEmpty && _updatePending) {
              _updatePending = false;
              await channel?.invokeMethod<void>('update', params);
            }
          }
          return;
        }
        if (call.method != 'action') return;
        final menuId = args['menuId'] as String? ?? id.split(':').first;
        if (session != null && _menuSessions[menuId] != session) return;
        final callbacks = _menuCallbacks[menuId] ?? widget.callbacks;
        callbacks[id]?.call(args['value']);
      });
    },
  );
}
