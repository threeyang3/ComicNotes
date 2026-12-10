import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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
    this.fadeLowerEdge = false,
  }) : assert(uri == null || bytes == null);

  final Uri? uri;
  final Uint8List? bytes;
  final SeriesBackgroundSettings settings;
  final Widget? fallback;

  /// Blend the exposed edges of complete artwork into the surrounding canvas.
  final bool blendExposedEdges;

  /// Fade the bottom of the visible artwork into a desktop banner surface.
  final bool fadeLowerEdge;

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
    final zoom = widget.settings.zoomPercent / 100;
    final crop = widget.settings.cropRect;
    final blend = widget.blendExposedEdges && fit == BoxFit.contain;
    final fallback = widget.fallback ?? const SizedBox.expand();
    final uri = widget.uri;
    Widget frame(RawImage artwork) => _frameArtwork(
      artwork,
      alignment: alignment,
      zoom: zoom,
      blend: blend,
      fadeLowerEdge: widget.fadeLowerEdge,
      crop: crop,
    );
    final image = widget.bytes != null
        ? _preview == null
              ? fallback
              : frame(
                  RawImage(
                    image: _preview,
                    fit: fit,
                    alignment: alignment,
                    filterQuality: FilterQuality.low,
                  ),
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
            frameBuilder:
                crop != null || zoom != 1 || blend || widget.fadeLowerEdge
                ? (_, child, _, _) => child is RawImage ? frame(child) : child
                : null,
            errorBuilder: (_, _, _) => fallback,
          )
        : fallback;
    return ClipRect(child: ExcludeSemantics(child: image));
  }
}

Widget _frameArtwork(
  RawImage artwork, {
  required Alignment alignment,
  required double zoom,
  required bool blend,
  required bool fadeLowerEdge,
  required Rect? crop,
}) {
  final decoded = artwork.image;
  if (decoded == null) return artwork;
  final source = Size(decoded.width.toDouble(), decoded.height.toDouble());
  final framed = crop != null
      ? CustomPaint(
          painter: _CroppedArtworkPainter(decoded, crop),
          size: source,
        )
      : zoom == 1
      ? artwork
      : Transform.scale(scale: zoom, alignment: alignment, child: artwork);
  if (!fadeLowerEdge && (!blend || crop != null)) return framed;
  return ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (viewport) {
      // Zoom about the same alignment used by the fitted image. Compute the
      // mask in viewport coordinates so an edge clipped by zoom does not fade.
      final destination = crop == null && artwork.fit == BoxFit.contain
          ? alignment.inscribe(
              applyBoxFit(BoxFit.contain, source, viewport.size).destination *
                  zoom,
              viewport,
            )
          : viewport;
      if (fadeLowerEdge) {
        // A complete banner may end before its surface. Finish at the image
        // edge so the surrounding footer has no horizontal seam.
        final visible = destination.intersect(viewport);
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white,
            Colors.white,
            Color(0xE6FFFFFF),
            Color(0xA1FFFFFF),
            Color(0x2EFFFFFF),
            Colors.transparent,
          ],
          stops: [0, .48, .64, .79, .92, 1],
        ).createShader(visible.isEmpty ? viewport : visible);
      }
      // At most one axis has exposed edges. An edge touching the viewport
      // needs no transition, even when there is space at its opposite edge.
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
    child: framed,
  );
}

class _CroppedArtworkPainter extends CustomPainter {
  const _CroppedArtworkPainter(this.image, this.crop);

  final ui.Image image;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final source = Rect.fromLTRB(
      image.width * crop.left,
      image.height * crop.top,
      image.width * crop.right,
      image.height * crop.bottom,
    );
    // The selected area is already framed for the original viewport. Fill a
    // resized viewport by trimming that area further, without exposing any
    // part of the image outside the user's selection.
    final fit = applyBoxFit(BoxFit.cover, source.size, size);
    canvas.drawImageRect(
      image,
      Alignment.center.inscribe(fit.source, source),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_CroppedArtworkPainter oldDelegate) =>
      image != oldDelegate.image || crop != oldDelegate.crop;
}

double _focal(double value, double fallback) =>
    value.isFinite ? value.clamp(-1.0, 1.0) : fallback;

Future<ui.Image> _decodePreview(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > 40 * 1024 * 1024) {
    throw FormatException(tr('背景图片大小无效'));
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
      throw FormatException(tr('背景图片尺寸过大'));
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
