import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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
    this.blendExposedEdges = false,
  }) : assert(uri == null || bytes == null);

  final Uri? uri;
  final Uint8List? bytes;
  final SeriesBackgroundSettings settings;
  final Widget? fallback;

  /// Blend the exposed edges of complete artwork into the surrounding canvas.
  final bool blendExposedEdges;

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
    final blend = widget.blendExposedEdges && fit == BoxFit.contain;
    final fallback = widget.fallback ?? const SizedBox.expand();
    final uri = widget.uri;
    final image = widget.bytes != null
        ? _preview == null
              ? fallback
              : _blendArtworkEdges(
                  RawImage(
                    image: _preview,
                    fit: fit,
                    alignment: alignment,
                    filterQuality: FilterQuality.low,
                  ),
                  alignment: alignment,
                  enabled: blend,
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
            frameBuilder: blend
                ? (_, child, _, _) => child is RawImage
                      ? _blendArtworkEdges(
                          child,
                          alignment: alignment,
                          enabled: true,
                        )
                      : child
                : null,
            errorBuilder: (_, _, _) => fallback,
          )
        : fallback;
    return ClipRect(child: ExcludeSemantics(child: image));
  }
}

Widget _blendArtworkEdges(
  RawImage artwork, {
  required Alignment alignment,
  required bool enabled,
}) {
  final decoded = artwork.image;
  if (!enabled || decoded == null) return artwork;
  final source = Size(decoded.width.toDouble(), decoded.height.toDouble());
  return ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (viewport) {
      final size = applyBoxFit(BoxFit.contain, source, viewport.size);
      final destination = alignment.inscribe(size.destination, viewport);
      // Contain leaves space along at most one axis. An edge that touches
      // the viewport needs no transition, even when the opposite edge does.
      final horizontal = viewport.width - destination.width > .01;
      final start = horizontal ? destination.left : destination.top;
      final end = horizontal ? destination.right : destination.bottom;
      final span = end - start;
      final fadeStart =
          start - (horizontal ? viewport.left : viewport.top) > .01;
      final fadeEnd =
          (horizontal ? viewport.right : viewport.bottom) - end > .01;
      if (span <= 0 || (!fadeStart && !fadeEnd)) {
        return const LinearGradient(
          colors: [Colors.white, Colors.white],
        ).createShader(viewport);
      }
      final feather = math.min(36.0 / span, .24);
      return ui.Gradient.linear(
        horizontal ? Offset(start, 0) : Offset(0, start),
        horizontal ? Offset(end, 0) : Offset(0, end),
        [
          fadeStart ? Colors.transparent : Colors.white,
          Colors.white,
          Colors.white,
          fadeEnd ? Colors.transparent : Colors.white,
        ],
        [0, feather, 1 - feather, 1],
      );
    },
    child: artwork,
  );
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
