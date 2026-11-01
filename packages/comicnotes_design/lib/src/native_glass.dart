import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';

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

  static Widget? surface(BuildContext context, Widget child, double radius) {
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
      return '';
    }

    String symbol(Widget? w) {
      final icon = w is Icon ? w.icon : null;
      return {
            CupertinoIcons.chevron_left: 'chevron.left',
            CupertinoIcons.chevron_right: 'chevron.right',
            CupertinoIcons.sort_down: 'line.3.horizontal.decrease',
            CupertinoIcons.slider_horizontal_3: 'slider.horizontal.3',
            CupertinoIcons.square_grid_2x2: 'square.grid.2x2',
            CupertinoIcons.list_bullet: 'list.bullet',
            CupertinoIcons.collections: 'rectangle.stack',
            CupertinoIcons.plus: 'plus',
            CupertinoIcons.square_arrow_down: 'square.and.arrow.down',
            CupertinoIcons.book: 'book',
            CupertinoIcons.arrow_up_left_arrow_down_right:
                'arrow.up.left.and.arrow.down.right',
            CupertinoIcons.pencil: 'pencil',
            CupertinoIcons.folder: 'folder',
          }[icon] ??
          'ellipsis';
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
        items.add({
          'id': id,
          'kind': 'button',
          'label': w.tooltip ?? '',
          'symbol': symbol(w.icon),
          'enabled': w.onPressed != null,
          'selected': w.color != null,
        });
        callbacks[id] = (_) => w.onPressed?.call();
      } else if (w is PopupMenuButton) {
        final entries = w.itemBuilder(context);
        // A heterogeneous toolbar erases T. Reading onSelected through
        // PopupMenuButton<dynamic> casts (T) -> void to (dynamic) -> void,
        // which fails for typed menus. Preserve the original function and
        // invoke it with the original entry value.
        final Function? onSelected = (w as dynamic).onSelected;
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
            });
            callbacks[optionId] = (_) {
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
          'symbol': symbol(w.icon),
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
      16,
      (n, i) => n + (i['kind'] == 'label' ? 72 : 34),
    );
    return SizedBox(
      width: flexible ? double.infinity : width,
      height: 42,
      child: _NativeSurface(items: items, callbacks: callbacks, radius: radius),
    );
  }
}

class _NativeSurface extends StatefulWidget {
  const _NativeSurface({
    required this.items,
    required this.callbacks,
    required this.radius,
  });
  final List<Map<String, Object?>> items;
  final Map<String, void Function(Object?)> callbacks;
  final double radius;
  @override
  State<_NativeSurface> createState() => _NativeSurfaceState();
}

class _NativeSurfaceState extends State<_NativeSurface> {
  MethodChannel? channel;
  Map<String, Object?> get params => {
    'items': widget.items,
    'radius': widget.radius,
  };
  @override
  void didUpdateWidget(covariant _NativeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (jsonEncode(oldWidget.items) != jsonEncode(widget.items))
      channel?.invokeMethod<void>('update', params);
  }

  @override
  void dispose() {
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
        if (!mounted || call.method != 'action') return;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        widget.callbacks[args['id']]?.call(args['value']);
      });
    },
  );
}
