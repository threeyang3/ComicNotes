import 'dart:async';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';

import 'system_symbol.dart';

/// Slider with non-committing hover/drag preview notifications.
class CNPreviewSlider extends Slider {
  const CNPreviewSlider({
    super.key,
    required super.value,
    required super.onChanged,
    super.onChangeStart,
    super.onChangeEnd,
    super.min,
    super.max,
    super.divisions,
    super.label,
    required this.onPreview,
  });
  final ValueChanged<double?> onPreview;
}

/// System glass capabilities and embedded AppKit controls.
/// Menus deliberately remain Flutter widgets, including inside a glass group.
abstract final class CNNativeGlass {
  static const _host = MethodChannel('comicnotes/native-glass');
  static const _window = MethodChannel('comicnotes/window-background-material');

  static bool available = false;
  static bool supports(TargetPlatform platform) =>
      available &&
      (platform == TargetPlatform.macOS || platform == TargetPlatform.iOS);
  static bool supportsWindowBackground(TargetPlatform platform) =>
      available && platform == TargetPlatform.macOS;

  static final systemAllowsGlass = ValueNotifier(true);
  static Future<void> initialize() async {
    try {
      available = await _host.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      available = false;
    }
    if (!available) return;
    _host.setMethodCallHandler((call) async {
      if (call.method == 'systemChanged' && call.arguments is bool) {
        systemAllowsGlass.value = call.arguments as bool;
      }
    });
    try {
      systemAllowsGlass.value =
          await _host.invokeMethod<bool>('systemAllowsGlass') ?? false;
    } on MissingPluginException {
      systemAllowsGlass.value = false;
    }
  }

  static Future<void> setEnabled(bool enabled) async {
    if (!available) return;
    try {
      await _host.invokeMethod<void>('setEnabled', enabled);
    } on MissingPluginException {
      // An older host only supports the original embedded controls.
    }
  }

  /// Reports whether the host actually installed a material behind Flutter.
  static Future<bool> setWindowBackgroundMaterial(bool enabled) async {
    try {
      return await _window.invokeMethod<bool>(
            'setWindowBackgroundMaterial',
            enabled,
          ) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  static Widget? surface(
    BuildContext context,
    Widget child,
    double radius, {
    bool background = true,
  }) {
    if (!available || Theme.of(context).platform != TargetPlatform.macOS) {
      return null;
    }
    final items = <Map<String, Object?>>[];
    final callbacks = <String, void Function(Object?)>{};
    String? fallbackSymbol(IconData? icon) {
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

    (String?, String?, double?) symbol(Widget? widget) {
      if (widget is Padding) return symbol(widget.child);
      if (widget is Row) {
        for (final child in widget.children) {
          final value = symbol(child);
          if (value.$1 != null) return value;
        }
      }
      if (widget is CNSystemSymbol) {
        return (widget.name, fallbackSymbol(widget.fallback), widget.size);
      }
      if (widget is Icon) {
        return (fallbackSymbol(widget.icon), null, null);
      }
      return (null, null, null);
    }

    bool collect(Widget? w) {
      if (w == null) return true;
      if (w is Row) return w.children.every(collect);
      if (w is Center) return collect(w.child);
      if (w is Expanded) return collect(w.child);
      if (w is SizedBox) return collect(w.child);
      if (w is Padding) return collect(w.child);
      // Converting a PopupMenuButton here bypassed cnShowMenu's input fixes.
      // Falling back the entire group also preserves custom glyphs, keyboard
      // focus and typed callbacks without a second native menu lifecycle.
      if (w is PopupMenuButton) return false;
      final id = '${items.length}';
      if (w is BackButton) {
        items.add({
          'id': id,
          'kind': 'button',
          'label': tr('返回'),
          'symbol': 'chevron.left',
          'enabled': true,
        });
        callbacks[id] = (_) =>
            (w.onPressed ?? () => Navigator.maybePop(context))();
      } else if (w is IconButton) {
        final active = w.isSelected == true;
        final (name, fallback, size) = symbol(
          active ? w.selectedIcon ?? w.icon : w.icon,
        );
        items.add({
          'id': id,
          'kind': 'button',
          'label': w.tooltip ?? '',
          'symbol': name ?? 'ellipsis',
          if (fallback != null) 'fallbackSymbol': fallback,
          if (size != null) 'symbolSize': size,
          'enabled': w.onPressed != null,
          'selected': active || w.color != null,
        });
        callbacks[id] = (_) => w.onPressed?.call();
      } else if (w is Text) {
        items.add({'id': id, 'kind': 'label', 'label': w.data ?? ''});
      } else if (w is Slider) {
        items.add({
          'id': id,
          'kind': 'slider',
          'min': w.min,
          'max': w.max,
          'value': w.value,
          'label': tr('阅读进度'),
          'enabled': w.onChanged != null,
        });
        if (w is CNPreviewSlider) {
          callbacks['$id:preview'] = (v) =>
              w.onPreview((v as num?)?.toDouble());
        }
        callbacks[id] = (v) {
          if (v is! num) return;
          final value = v.toDouble();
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
        key: ValueKey(background),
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
    super.key,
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
  bool _needsUpdate = false;
  Map<String, Object?> get params => {
    'items': widget.items,
    'radius': widget.radius,
    'background': widget.background,
  };

  @override
  void didUpdateWidget(covariant _NativeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldItems = oldWidget.items;
    final items = widget.items;
    if (oldWidget.radius != widget.radius ||
        oldItems.length != items.length ||
        items.indexed.any(
          (entry) => !mapEquals(entry.$2, oldItems[entry.$1]),
        )) {
      if (channel == null) {
        _needsUpdate = true;
      } else {
        unawaited(_update());
      }
    }
  }

  Future<void> _update() async {
    try {
      await channel?.invokeMethod<void>('update', params);
    } on MissingPluginException {
      // A view removed during navigation has no native peer any longer.
    } on PlatformException catch (error, stack) {
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'comicnotes native controls',
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    channel?.setMethodCallHandler(null);
    channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppKitView(
    viewType: 'comicnotes/native-glass',
    creationParams: params,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      if (!mounted) return;
      channel = MethodChannel('comicnotes/native-glass/$id');
      channel!.setMethodCallHandler((call) async {
        if (!mounted || call.method != 'action' || call.arguments is! Map)
          return;
        final args = call.arguments as Map;
        final id = args['id'];
        if (id is String) widget.callbacks[id]?.call(args['value']);
      });
      if (_needsUpdate) {
        _needsUpdate = false;
        unawaited(_update());
      }
    },
  );
}
