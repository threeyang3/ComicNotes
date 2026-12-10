import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import '../covers/cover_crop_preview.dart';
import 'series_background_store.dart';

/// Edits a crop at the reading viewport's aspect ratio. The caller previews
/// the returned selection and decides whether to apply it.
Future<Rect?> showSeriesBackgroundCropDialog(
  BuildContext context, {
  required String title,
  required Future<Uint8List> Function() loadOriginal,
  required double aspectRatio,
  Rect? initialCrop,
}) => showDialog<Rect>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SeriesBackgroundCropDialog(
    title: title,
    loadOriginal: loadOriginal,
    aspectRatio: aspectRatio,
    initialCrop: initialCrop,
  ),
);

class _SeriesBackgroundCropDialog extends StatefulWidget {
  const _SeriesBackgroundCropDialog({
    required this.title,
    required this.loadOriginal,
    required this.aspectRatio,
    this.initialCrop,
  }) : assert(aspectRatio > 0 && aspectRatio < double.infinity);

  final String title;
  final Future<Uint8List> Function() loadOriginal;
  final double aspectRatio;
  final Rect? initialCrop;

  @override
  State<_SeriesBackgroundCropDialog> createState() =>
      _SeriesBackgroundCropDialogState();
}

class _SeriesBackgroundCropDialogState
    extends State<_SeriesBackgroundCropDialog> {
  static const _imageBounds = Rect.fromLTWH(0, 0, 1, 1);

  ({ui.Image image, Size size})? _source;
  Rect? _crop;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.loadOriginal();
      if (!mounted) return;
      final source = await _decodeSource(bytes);
      if (!mounted) {
        source.image.dispose();
        return;
      }
      setState(() {
        _source = source;
        _crop = _viewportCrop(
          source.size,
          widget.aspectRatio,
          widget.initialCrop,
        );
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  @override
  void dispose() {
    _source?.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final crop = _crop;
    final palette = CNPalette.of(context);
    final frameHeight = (MediaQuery.sizeOf(context).height * .45).clamp(
      180.0,
      440.0,
    );
    return CNDialog(
      maxWidth: 800,
      title: Text(
        trf('裁剪作品背景 · {title}', {'title': widget.title}),
        maxLines: 2,
      ),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: frameHeight,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.canvas,
                  borderRadius: CNRadius.control,
                ),
                child: source != null && crop != null
                    ? CoverCropPreview(
                        key: const ValueKey('series-background-crop-frame'),
                        image: source.image,
                        sourceSize: source.size,
                        crop: crop,
                        aspectRatio: widget.aspectRatio,
                        editable: true,
                        onChanged: (crop) => setState(() => _crop = crop),
                      )
                    : Center(
                        child: _loadFailed
                            ? const Icon(CupertinoIcons.photo)
                            : const CircularProgressIndicator(),
                      ),
              ),
            ),
            if (_loadFailed) ...[
              const SizedBox(height: CNSpace.sm),
              Text(
                tr('无法载入背景图片。'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: () {
                  setState(() => _loadFailed = false);
                  _load();
                },
                child: Text(tr('重新载入')),
              ),
            ] else if (source != null) ...[
              const SizedBox(height: CNSpace.sm),
              Text(
                tr('拖动选区调整位置，拖动四角缩放。选区比例与阅读首页一致。'),
                style: CNTypography.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              TextButton.icon(
                onPressed: () => setState(
                  () => _crop = _viewportCrop(source.size, widget.aspectRatio),
                ),
                icon: const Icon(
                  CupertinoIcons.arrow_counterclockwise,
                  size: 16,
                ),
                label: Text(tr('重置选区')),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('取消')),
        ),
        FilledButton(
          key: const ValueKey('series-background-crop-preview'),
          onPressed: crop == null
              ? null
              : () => Navigator.of(context).pop(crop.intersect(_imageBounds)),
          child: Text(tr('查看预览')),
        ),
      ],
    );
  }
}

Rect _viewportCrop(Size image, double aspectRatio, [Rect? initialCrop]) {
  final ratio = aspectRatio / image.aspectRatio;
  final maxWidth = math.min(1.0, ratio);
  final maxHeight = math.min(1.0, 1 / ratio);
  if (initialCrop == null ||
      !initialCrop.isFinite ||
      initialCrop.isEmpty ||
      initialCrop.left < 0 ||
      initialCrop.top < 0 ||
      initialCrop.right > 1 ||
      initialCrop.bottom > 1) {
    return Rect.fromCenter(
      center: const Offset(.5, .5),
      width: maxWidth,
      height: maxHeight,
    );
  }
  if ((initialCrop.width / initialCrop.height / ratio - 1).abs() < 1e-8) {
    return initialCrop;
  }

  // Match the reading page's centered trim when its viewport has resized.
  final width = math.min(initialCrop.width, initialCrop.height * ratio);
  final height = math.min(initialCrop.height, width / ratio);
  return Rect.fromCenter(
    center: initialCrop.center,
    width: width,
    height: height,
  ).intersect(initialCrop);
}

Future<({ui.Image image, Size size})> _decodeSource(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > SeriesBackgroundStore.maxInputBytes) {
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
        width > SeriesBackgroundStore.maxSourceEdge ||
        height > SeriesBackgroundStore.maxSourceEdge ||
        width * height > SeriesBackgroundStore.maxSourcePixels) {
      throw FormatException(tr('背景图片尺寸过大'));
    }
    final scale = math.min(
      1.0,
      SeriesBackgroundStore.maxImageEdge / math.max(width, height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    return (
      image: (await codec.getNextFrame()).image,
      size: Size(width.toDouble(), height.toDouble()),
    );
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
