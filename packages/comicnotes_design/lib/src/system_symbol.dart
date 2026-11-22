import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Draws an Apple SF Symbol as a template while Flutter owns hit testing and tint.
class CNSystemSymbol extends StatelessWidget {
  const CNSystemSymbol(
    this.name, {
    super.key,
    required this.fallback,
    this.size,
    this.color,
  });

  final String name;
  final IconData fallback;
  final double? size;
  final Color? color;

  static const _channel = MethodChannel('comicnotes/native-glass');
  static final _glyphs = <(TargetPlatform, String), Future<Uint8List?>>{};

  static Future<Uint8List?> _load(String name) async {
    try {
      return await _channel.invokeMethod<Uint8List>('systemSymbol', name);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(fallback, size: size, color: color);
    final platform = Theme.of(context).platform;
    if (kIsWeb ||
        (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)) {
      return icon;
    }
    final theme = IconTheme.of(context);
    final extent = size ?? theme.size ?? 24;
    final tint =
        color ?? theme.color ?? Theme.of(context).colorScheme.onSurface;
    final glyph = (platform, name);
    return FutureBuilder<Uint8List?>(
      key: ValueKey(glyph),
      future: _glyphs.putIfAbsent(glyph, () => _load(name)),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return icon;
        return Image.memory(
          bytes,
          width: extent,
          height: extent,
          color: tint.withValues(alpha: tint.a * (theme.opacity ?? 1)),
          colorBlendMode: BlendMode.srcIn,
          excludeFromSemantics: true,
          filterQuality: FilterQuality.medium,
        );
      },
    );
  }
}
