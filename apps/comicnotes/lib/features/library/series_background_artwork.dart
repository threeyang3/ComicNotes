import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../covers/cover_image.dart';
import 'series_background_selection.dart';

/// Shared artwork placement for the editor preview and the reading overview.
///
/// Saved backgrounds are bounded static PNGs. An unsaved candidate is decoded
/// once, to one bounded frame, and disposed when it leaves the editor. Changing
/// placement only repaints that frame; it never opens the image again.
class SeriesBackgroundArtwork extends StatefulWidget {
  const SeriesBackgroundArtwork({
    super.key,
    this.uri,
    this.bytes,
    this.settings = const SeriesBackgroundSettings(),
    this.fallback,
  }) : assert(uri == null || bytes == null);

  final Uri? uri;
  final Uint8List? bytes;
  final SeriesBackgroundSettings settings;
  final Widget? fallback;

  @override
  State<SeriesBackgroundArtwork> createState() =>
      _SeriesBackgroundArtworkState();
}

class _SeriesBackgroundArtworkState extends State<SeriesBackgroundArtwork> {
  ui.Image? _preview;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void didUpdateWidget(SeriesBackgroundArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) _loadPreview();
  }

  Future<void> _loadPreview() async {
    final generation = ++_generation;
    final previous = _preview;
    _preview = null;
    previous?.dispose();
    final bytes = widget.bytes;
    if (bytes == null) return;
    ui.Image? decoded;
    try {
      decoded = await _decodePreview(bytes);
      if (!mounted || generation != _generation) {
        decoded.dispose();
        return;
      }
      setState(() => _preview = decoded);
    } catch (_) {
      // Image import reports a useful error when the user applies it. A bad
      // candidate must not crash or replace the overview while being previewed.
      decoded?.dispose();
    }
  }

  @override
  void dispose() {
    _generation++;
    _preview?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fit = widget.settings.fit == SeriesBackgroundFit.contain
        ? BoxFit.contain
        : BoxFit.cover;
    final alignment = Alignment(
      _focal(widget.settings.focalX, 0),
      _focal(widget.settings.focalY, -.5),
    );
    final fallback = widget.fallback ?? const SizedBox.expand();
    final uri = widget.uri;
    final image = widget.bytes != null
        ? _preview == null
              ? fallback
              : RawImage(
                  image: _preview,
                  fit: fit,
                  alignment: alignment,
                  filterQuality: FilterQuality.low,
                )
        : uri != null && uri.scheme == 'file' && uri.host.isEmpty
        ? Image(
            key: ValueKey(('series-custom-background', uri)),
            image: coverImageProvider(
              File.fromUri(uri),
              width: 1024,
              height: 768,
            ),
            fit: fit,
            alignment: alignment,
            filterQuality: FilterQuality.low,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          )
        : fallback;
    return ClipRect(child: ExcludeSemantics(child: image));
  }
}

double _focal(double value, double fallback) =>
    value.isFinite ? value.clamp(-1.0, 1.0) : fallback;

Future<ui.Image> _decodePreview(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > 40 * 1024 * 1024) {
    throw const FormatException('背景图片大小无效');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 ||
        height <= 0 ||
        width > 32768 ||
        height > 32768 ||
        width * height > 64 * 1024 * 1024) {
      throw const FormatException('背景图片尺寸过大');
    }
    final scale = math.min(1.0, math.min(1024 / width, 768 / height));
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// Static theme-derived fallback and legibility layers, shared with the editor.
/// No backdrop filter, color extraction or animation runs when a series opens.
class SeriesBackgroundSurface extends StatelessWidget {
  const SeriesBackgroundSurface({
    super.key,
    this.artwork,
    this.protectedEnd = .65,
  });

  final Widget? artwork;
  final double protectedEnd;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final end = protectedEnd.isFinite ? protectedEnd.clamp(.45, .9) : .65;
    final accent = Theme.of(context).colorScheme.primary;
    return ClipRect(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                key: const ValueKey('series-background-gradient'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Color.alphaBlend(
                        accent.withValues(alpha: dark ? .24 : .14),
                        palette.canvas,
                      ),
                      palette.canvas,
                    ],
                  ),
                ),
              ),
              ?artwork,
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      palette.canvas.withValues(alpha: dark ? .97 : .98),
                      palette.canvas.withValues(alpha: dark ? .90 : .94),
                      palette.canvas.withValues(alpha: dark ? .35 : .45),
                      palette.canvas.withValues(alpha: dark ? .12 : .22),
                    ],
                    stops: [0, end, end + (1 - end) * .5, 1],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      palette.canvas.withValues(alpha: 0),
                      palette.canvas.withValues(alpha: .08),
                      palette.canvas,
                    ],
                    stops: const [0, .6, 1],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
