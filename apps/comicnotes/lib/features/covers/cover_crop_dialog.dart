import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'cover_crop.dart';

/// Returns a durable file URI only after Save; cancel leaves the catalog and
/// source untouched. Supply [loadComicOriginal] when the selected cover is a
/// custom image so the user can return to the unedited comic cover.
Future<Uri?> showCoverCropDialog(
  BuildContext context, {
  required String title,
  required Future<Uint8List> Function() loadOriginal,
  required Directory applicationSupport,
  Future<Uint8List> Function()? loadComicOriginal,
  String? scopeNotice,
}) => showDialog<Uri>(
  context: context,
  barrierDismissible: false,
  builder: (_) => CoverCropDialog(
    title: title,
    loadOriginal: loadOriginal,
    loadComicOriginal: loadComicOriginal,
    applicationSupport: applicationSupport,
    scopeNotice: scopeNotice,
  ),
);

class CoverCropDialog extends StatefulWidget {
  const CoverCropDialog({
    super.key,
    required this.title,
    required this.loadOriginal,
    required this.applicationSupport,
    this.loadComicOriginal,
    this.scopeNotice,
  });

  final String title;
  final Future<Uint8List> Function() loadOriginal;
  final Future<Uint8List> Function()? loadComicOriginal;
  final Directory applicationSupport;
  final String? scopeNotice;

  @override
  State<CoverCropDialog> createState() => _CoverCropDialogState();
}

class _CoverCropDialogState extends State<CoverCropDialog> {
  ui.Image? _image;
  var _crop = const Rect.fromLTWH(0, 0, 1, 1);
  var _preset = CoverCropPreset.free;
  var _loading = true;
  var _saving = false;
  var _comicOriginal = false;
  var _showOriginal = false;
  String? _loadError;
  String? _saveError;
  var _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _loadError = null;
      _saveError = null;
      _showOriginal = false;
    });
    try {
      final load = _comicOriginal
          ? widget.loadComicOriginal!
          : widget.loadOriginal;
      final bytes = await load();
      if (!mounted || request != _request) return;
      final image = await decodeCoverCropPreview(bytes);
      if (!mounted || request != _request) {
        image.dispose();
        return;
      }
      final previous = _image;
      setState(() {
        _image = image;
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _preset = CoverCropPreset.free;
        _loading = false;
      });
      // The old RawImage can still be attached until this frame is rebuilt.
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _loadError = '无法读取封面，请确认漫画或封面图片仍可访问。';
      });
    }
  }

  Future<void> _save() async {
    final image = _image;
    if (image == null || _saving || _loading || _loadError != null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final uri = await saveCoverCrop(image, _crop, widget.applicationSupport);
      if (!mounted) return;
      Navigator.of(context).pop(uri);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = '封面保存失败，请检查可用空间后重试。';
      });
    }
  }

  @override
  void dispose() {
    _request++;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final ready = image != null && !_loading && !_saving && _loadError == null;
    final error = _loadError ?? _saveError;
    final height = (MediaQuery.sizeOf(context).height * .42).clamp(
      200.0,
      440.0,
    );
    return PopScope(
      canPop: !_saving,
      child: CNDialog(
        maxWidth: 840,
        title: Text('裁剪封面 · ${widget.title}', maxLines: 2),
        content: SizedBox(
          width: 740,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.scopeNotice case final notice?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(notice),
                ),
              if (widget.loadComicOriginal != null) ...[
                CNSegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('当前封面')),
                    ButtonSegment(value: true, label: Text('原漫画封面')),
                  ],
                  selected: {_comicOriginal},
                  onSelectionChanged: _saving
                      ? null
                      : (selection) {
                          if (selection.single == _comicOriginal) return;
                          _comicOriginal = selection.single;
                          _load();
                        },
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                height: height,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : image == null || _loadError != null
                      ? const Center(child: Icon(Icons.broken_image_outlined))
                      : _CropPreview(
                          image: image,
                          crop: _crop,
                          aspectRatio: coverCropAspectRatio(_preset),
                          editable: ready && !_showOriginal,
                          showOriginal: _showOriginal,
                          onChanged: (crop) => setState(() => _crop = crop),
                        ),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                if (_loadError != null)
                  TextButton(
                    onPressed: _loading || _saving ? null : _load,
                    child: const Text('重新载入'),
                  ),
              ],
              const SizedBox(height: 10),
              CNPopupMenuButton<CoverCropPreset>(
                key: const ValueKey('cover-crop-preset-menu'),
                tooltip: '裁剪比例',
                enabled: ready,
                initialValue: _preset,
                itemBuilder: (_) => [
                  for (final preset in CoverCropPreset.values)
                    CheckedPopupMenuItem(
                      key: ValueKey('cover-crop-${preset.name}'),
                      value: preset,
                      checked: _preset == preset,
                      child: Text(_presetLabel(preset)),
                    ),
                ],
                onSelected: (preset) => setState(() {
                  _preset = preset;
                  _showOriginal = false;
                  if (preset != CoverCropPreset.free) {
                    _crop = coverCropForPreset(
                      preset,
                      Size(image!.width.toDouble(), image.height.toDouble()),
                    );
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('比例：${_presetLabel(_preset)}'),
                      const SizedBox(width: 6),
                      const Icon(CupertinoIcons.chevron_down, size: 12),
                    ],
                  ),
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    key: const ValueKey('cover-crop-original'),
                    onPressed: !ready
                        ? null
                        : () => setState(() => _showOriginal = !_showOriginal),
                    icon: Icon(
                      _showOriginal ? Icons.crop : Icons.image_outlined,
                    ),
                    label: Text(_showOriginal ? '返回选区' : '查看原图'),
                  ),
                  TextButton.icon(
                    key: const ValueKey('cover-crop-reset'),
                    onPressed: !ready
                        ? null
                        : () => setState(() {
                            _crop = const Rect.fromLTWH(0, 0, 1, 1);
                            _preset = CoverCropPreset.free;
                            _showOriginal = false;
                          }),
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('重置选区'),
                  ),
                ],
              ),
              const Text('拖动选区移动，拖动四角调整大小。仅保存封面副本，原漫画保持完整。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            key: const ValueKey('cover-crop-save'),
            onPressed: ready ? _save : null,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(_saving ? '正在保存…' : '保存封面'),
          ),
        ],
      ),
    );
  }
}

String _presetLabel(CoverCropPreset preset) => switch (preset) {
  CoverCropPreset.free => '自由',
  CoverCropPreset.portrait => '2:3',
  CoverCropPreset.book => '3:4',
  CoverCropPreset.square => '1:1',
  CoverCropPreset.leftHalf => '左半页',
  CoverCropPreset.rightHalf => '右半页',
};

class _CropPreview extends StatefulWidget {
  const _CropPreview({
    required this.image,
    required this.crop,
    required this.aspectRatio,
    required this.editable,
    required this.showOriginal,
    required this.onChanged,
  });

  final ui.Image image;
  final Rect crop;
  final double? aspectRatio;
  final bool editable;
  final bool showOriginal;
  final ValueChanged<Rect> onChanged;

  @override
  State<_CropPreview> createState() => _CropPreviewState();
}

class _CropPreviewState extends State<_CropPreview> {
  Rect _dragCrop = Rect.zero;
  Offset _dragStart = Offset.zero;

  void _startDrag(DragStartDetails details) {
    _dragCrop = widget.crop;
    _dragStart = details.globalPosition;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final image = widget.image;
      final crop = widget.crop;
      final size = constraints.biggest;
      final imageSize = Size(image.width.toDouble(), image.height.toDouble());
      final fitted = applyBoxFit(
        BoxFit.contain,
        imageSize,
        Size(math.max(1, size.width - 48), math.max(1, size.height - 48)),
      ).destination;
      final imageRect = Alignment.center.inscribe(fitted, Offset.zero & size);
      final selection = Rect.fromLTWH(
        imageRect.left + crop.left * fitted.width,
        imageRect.top + crop.top * fitted.height,
        crop.width * fitted.width,
        crop.height * fitted.height,
      );
      Offset normalize(Offset delta) =>
          Offset(delta.dx / fitted.width, delta.dy / fitted.height);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: imageRect,
            child: RawImage(
              image: image,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            ),
          ),
          if (!widget.showOriginal) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _CropOverlay(
                    imageRect,
                    selection,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            if (widget.editable) ...[
              Positioned.fromRect(
                rect: selection,
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: GestureDetector(
                    key: const ValueKey('cover-crop-selection'),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onPanStart: _startDrag,
                    onPanUpdate: (event) => widget.onChanged(
                      moveCoverCrop(
                        _dragCrop,
                        normalize(event.globalPosition - _dragStart),
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              for (final (fromLeft, fromTop) in [
                (true, true),
                (false, true),
                (true, false),
                (false, false),
              ])
                Positioned(
                  left: (fromLeft ? selection.left : selection.right) - 20,
                  top: (fromTop ? selection.top : selection.bottom) - 20,
                  width: 40,
                  height: 40,
                  child: Semantics(
                    label: '调整${fromTop ? '上' : '下'}${fromLeft ? '左' : '右'}角',
                    child: MouseRegion(
                      cursor: fromLeft == fromTop
                          ? SystemMouseCursors.resizeUpLeftDownRight
                          : SystemMouseCursors.resizeUpRightDownLeft,
                      child: GestureDetector(
                        key: ValueKey('cover-crop-handle-$fromLeft-$fromTop'),
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        onPanStart: _startDrag,
                        onPanUpdate: (event) => widget.onChanged(
                          resizeCoverCrop(
                            _dragCrop,
                            normalize(event.globalPosition - _dragStart),
                            fromLeft: fromLeft,
                            fromTop: fromTop,
                            imageSize: imageSize,
                            aspectRatio: widget.aspectRatio,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ],
      );
    },
  );
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.image, this.crop, this.color);
  final Rect image;
  final Rect crop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(image)
      ..addRect(crop);
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawRect(
      crop,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final grid = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var step = 1; step < 3; step++) {
      final x = crop.left + crop.width * step / 3;
      final y = crop.top + crop.height * step / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), grid);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), grid);
    }
    for (final corner in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(corner, 6, Paint()..color = color);
      canvas.drawCircle(corner, 3, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_CropOverlay oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.crop != crop ||
      oldDelegate.color != color;
}
