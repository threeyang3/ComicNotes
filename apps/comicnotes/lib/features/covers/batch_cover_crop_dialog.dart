import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'batch_cover_crop.dart';
import 'cover_cache.dart';
import 'cover_crop.dart';
import 'cover_crop_preview.dart';

export 'batch_cover_crop.dart' show BatchCoverCropResult;

Future<BatchCoverCropResult?> showBatchCoverCropDialog(
  BuildContext context, {
  required LibraryCatalog catalog,
  required CoverCache covers,
  required List<LibraryEntry> entries,
  required Directory applicationSupport,
  Set<DocumentId> availableLocalDocuments = const {},
  String? scopeNotice,
}) async {
  final selected = batchCoverEntries(
    entries,
    availableLocalDocuments: availableLocalDocuments,
  );
  if (selected.isEmpty) return null;
  BatchCoverCropResult? completed;
  final result = await showDialog<BatchCoverCropResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BatchCoverCropDialog(
      catalog: catalog,
      covers: covers,
      entries: selected,
      applicationSupport: applicationSupport,
      availableLocalDocuments: availableLocalDocuments,
      onCompleted: (result) => completed = result,
      scopeNotice: scopeNotice,
    ),
  );
  return result ?? completed;
}

class _BatchCoverCropDialog extends StatefulWidget {
  const _BatchCoverCropDialog({
    required this.catalog,
    required this.covers,
    required this.entries,
    required this.applicationSupport,
    required this.availableLocalDocuments,
    required this.onCompleted,
    this.scopeNotice,
  });

  final LibraryCatalog catalog;
  final CoverCache covers;
  final List<LibraryEntry> entries;
  final Directory applicationSupport;
  final Set<DocumentId> availableLocalDocuments;
  final ValueChanged<BatchCoverCropResult> onCompleted;
  final String? scopeNotice;

  @override
  State<_BatchCoverCropDialog> createState() => _BatchCoverCropDialogState();
}

class _BatchCoverCropDialogState extends State<_BatchCoverCropDialog> {
  CoverCropPreset _preset = CoverCropPreset.rightHalf;
  StandardCoverFrame? _standardFrame;
  bool _currentCover = false;
  int _index = 0;
  int _previewRequest = 0;
  bool _readingPreview = false;
  bool _loading = true;
  bool _running = false;
  bool _stop = false;
  int _processed = 0;
  String? _error;
  ui.Image? _image;
  BatchCoverCropResult? _result;

  bool get _usesStandardFrame => _preset == CoverCropPreset.standardCoverFrame;
  bool get _canApply =>
      !_loading && (!_usesStandardFrame || _standardFrame != null);

  @override
  void initState() {
    super.initState();
    _requestPreview();
  }

  void _requestPreview() {
    ++_previewRequest;
    setState(() {
      _loading = true;
      _error = null;
    });
    if (!_readingPreview) unawaited(_loadPreview());
  }

  Future<void> _loadPreview() async {
    _readingPreview = true;
    try {
      // Rapid navigation replaces the queued target instead of opening every
      // intermediate comic. At most one original read/decode is in flight.
      while (mounted && !_running) {
        final request = _previewRequest;
        final entry = widget.entries[_index];
        final preset = _preset;
        try {
          final bytes = await readBatchCoverCropSource(
            widget.covers,
            entry,
            availableLocalDocuments: widget.availableLocalDocuments,
            useCurrentCover: _currentCover,
            preferCachedThumbnail: preset != CoverCropPreset.standardCoverFrame,
          );
          if (!mounted || _running) return;
          if (request != _previewRequest) continue;
          final image = await decodeCoverCropPreview(
            bytes,
            maxEdge: batchCoverCropMaxEdge(preset),
          );
          if (!mounted || _running || request != _previewRequest) {
            image.dispose();
            if (!mounted || _running) return;
            continue;
          }
          final previous = _image;
          setState(() {
            _image = image;
            _loading = false;
            if (_usesStandardFrame && _standardFrame == null) {
              final size = _coverSize(image);
              _standardFrame = StandardCoverFrame.fromCrop(
                coverCropForPreset(_preset, size),
                size,
              );
            }
          });
          if (previous != null) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => previous.dispose(),
            );
          }
          return;
        } catch (error) {
          if (!mounted || _running) return;
          if (request != _previewRequest) continue;
          setState(() {
            _loading = false;
            _error = error is FormatException
                ? error.message
                : tr('无法读取此卷封面，请检查原文件或当前封面图片。');
          });
          return;
        }
      }
    } finally {
      _readingPreview = false;
    }
  }

  void _choosePreset(CoverCropPreset preset) {
    if (_preset == preset) return;
    final wasStandardFrame = _usesStandardFrame;
    setState(() => _preset = preset);
    if (_usesStandardFrame != wasStandardFrame) _requestPreview();
  }

  Size _coverSize(ui.Image image) =>
      Size(image.width.toDouble(), image.height.toDouble());

  Widget _buildPreview(ui.Image image, Color accent) {
    if (!_usesStandardFrame) {
      return CustomPaint(painter: _CoverPreviewPainter(image, _preset, accent));
    }
    final size = _coverSize(image);
    return CoverCropPreview(
      image: image,
      crop: _standardFrame!.cropFor(size),
      aspectRatio: standardCoverAspectRatio,
      editable: true,
      showOriginal: false,
      onChanged: (crop) => setState(
        () => _standardFrame = StandardCoverFrame.fromCrop(crop, size),
      ),
    );
  }

  Future<void> _run() async {
    if (_running || !_canApply) return;
    final preset = _preset;
    final standardFrame = _standardFrame;
    final currentCover = _currentCover;
    final previous = _image;
    setState(() {
      _running = true;
      _stop = false;
      _image = null;
      _error = null;
    });
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
    final result = await cropPublicationCovers(
      catalog: widget.catalog,
      entries: widget.entries,
      preset: preset,
      standardFrame: standardFrame,
      applicationSupport: widget.applicationSupport,
      loadOriginal: (entry) => readBatchCoverCropSource(
        widget.covers,
        entry,
        availableLocalDocuments: widget.availableLocalDocuments,
        useCurrentCover: currentCover,
        preferCachedThumbnail: preset != CoverCropPreset.standardCoverFrame,
      ),
      isCancelled: () => _stop || !mounted,
      onProgress: (processed, _) {
        if (mounted) setState(() => _processed = processed);
      },
    );
    widget.onCompleted(result);
    if (!mounted) return;
    if (result.failed == 0 && !result.stopped) {
      Navigator.pop(context, result);
      return;
    }
    setState(() {
      _running = false;
      _result = result;
    });
  }

  @override
  void dispose() {
    _stop = true;
    ++_previewRequest;
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final palette = CNPalette.of(context);
    final editing = !_running && result == null;
    return PopScope(
      canPop: !_running,
      child: CNDialog(
        maxWidth: 680,
        title: Text(tr('批量裁剪封面')),
        content: SizedBox(
          width: 580,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.scopeNotice == null
                    ? trf('{count} 卷 · 同卷的不同版本共用封面', {
                        'count': widget.entries.length,
                      })
                    : trf('{count} 卷', {'count': widget.entries.length}),
              ),
              if (widget.scopeNotice case final notice?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(notice),
                ),
              const SizedBox(height: 12),
              if (editing) ...[
                CNSegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: false, label: Text(tr('原漫画封面'))),
                    ButtonSegment(value: true, label: Text(tr('当前封面'))),
                  ],
                  selected: {_currentCover},
                  onSelectionChanged: (selection) {
                    if (_currentCover == selection.single) return;
                    _currentCover = selection.single;
                    _requestPreview();
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in _presets)
                      Tooltip(
                        message: _presetLabel(preset),
                        child: OutlinedButton(
                          key: ValueKey('batch-cover-${preset.name}'),
                          onPressed: () => _choosePreset(preset),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _preset == preset
                                ? palette.accent
                                : palette.textSecondary,
                            backgroundColor: _preset == preset
                                ? palette.selected
                                : null,
                            minimumSize: const Size(72, 54),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CustomPaint(
                                size: const Size(36, 22),
                                painter: _RulePainter(preset, palette),
                              ),
                              const SizedBox(height: 4),
                              Text(_presetLabel(preset)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_usesStandardFrame) ...[
                  Text(
                    tr('拖动选框调整位置，拖动四角调整大小。所有选中的卷册共用同一套 2:3 构图，可切换预览核对。'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                ],
                SizedBox(
                  height: (MediaQuery.sizeOf(context).height * .3).clamp(
                    120.0,
                    240.0,
                  ),
                  width: double.infinity,
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null || _image == null
                      ? Center(
                          child: Text(
                            _error ?? tr('无法读取封面'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        )
                      : _buildPreview(_image!, palette.accent),
                ),
                Row(
                  children: [
                    IconButton(
                      tooltip: tr('上一卷预览'),
                      onPressed: _index == 0
                          ? null
                          : () {
                              _index--;
                              _requestPreview();
                            },
                      icon: const CNSystemSymbol(
                        'chevron.left',
                        fallback: CupertinoIcons.chevron_left,
                        size: 16,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${_index + 1} / ${widget.entries.length} · '
                        '${volumeDisplayName(widget.entries[_index], includeSeries: true, includeVolumeTitle: true)}',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: tr('下一卷预览'),
                      onPressed: _index == widget.entries.length - 1
                          ? null
                          : () {
                              _index++;
                              _requestPreview();
                            },
                      icon: const CNSystemSymbol(
                        'chevron.right',
                        fallback: CupertinoIcons.chevron_right,
                        size: 16,
                      ),
                    ),
                  ],
                ),
              ] else if (_running) ...[
                LinearProgressIndicator(
                  value: _processed / widget.entries.length,
                ),
                const SizedBox(height: 10),
                Text(
                  _stop
                      ? tr('正在停止…')
                      : trf('正在处理 {current} / {total}', {
                          'current': _processed + 1,
                          'total': widget.entries.length,
                        }),
                ),
              ] else if (result != null) ...[
                Text(
                  [
                    trf('已保存 {saved} 卷', {'saved': result.saved}),
                    if (result.failed > 0)
                      trf('失败 {failed} 卷', {'failed': result.failed}),
                    if (result.stopped)
                      trf('未处理 {remaining} 卷', {'remaining': result.remaining}),
                  ].join(' · '),
                ),
                if (result.failures.isNotEmpty)
                  SizedBox(
                    height: math.min(result.failed * 64.0, 240),
                    child: ListView.builder(
                      itemCount: result.failed,
                      itemBuilder: (context, index) {
                        final failure = result.failures[index];
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${volumeDisplayName(failure.entry, includeSeries: true)}：${failure.message}',
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          if (_running)
            TextButton(
              onPressed: _stop ? null : () => setState(() => _stop = true),
              child: Text(tr('停止剩余')),
            )
          else if (result != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, result),
              child: Text(tr('完成')),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              key: const ValueKey('batch-cover-apply'),
              onPressed: _canApply ? _run : null,
              child: Text(
                trf('应用到 {count} 卷', {'count': widget.entries.length}),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

const _presets = [
  CoverCropPreset.leftHalf,
  CoverCropPreset.rightHalf,
  CoverCropPreset.portrait,
  CoverCropPreset.book,
  CoverCropPreset.square,
  CoverCropPreset.standardCoverFrame,
];

String _presetLabel(CoverCropPreset preset) => switch (preset) {
  CoverCropPreset.leftHalf => tr('左半边'),
  CoverCropPreset.rightHalf => tr('右半边'),
  CoverCropPreset.portrait => tr('居中 2:3'),
  CoverCropPreset.book => tr('居中 3:4'),
  CoverCropPreset.square => tr('居中 1:1'),
  CoverCropPreset.landscape => tr('居中 16:9'),
  CoverCropPreset.standardCoverFrame => tr('标准封面框'),
  CoverCropPreset.free => tr('完整'),
};

class _RulePainter extends CustomPainter {
  const _RulePainter(this.preset, this.palette);

  final CoverCropPreset preset;
  final CNPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final crop = coverCropForPreset(preset, size);
    canvas.drawRect(
      bounds,
      Paint()..color = palette.textSecondary.withValues(alpha: .15),
    );
    canvas.drawRect(
      Rect.fromLTWH(
        crop.left * size.width,
        crop.top * size.height,
        crop.width * size.width,
        crop.height * size.height,
      ),
      Paint()..color = palette.textSecondary,
    );
  }

  @override
  bool shouldRepaint(_RulePainter oldDelegate) =>
      preset != oldDelegate.preset || palette.dark != oldDelegate.palette.dark;
}

class _CoverPreviewPainter extends CustomPainter {
  const _CoverPreviewPainter(this.image, this.preset, this.color);

  final ui.Image image;
  final CoverCropPreset preset;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final scale = math.min(
      size.width / imageSize.width,
      size.height / imageSize.height,
    );
    final bounds = Rect.fromLTWH(
      (size.width - imageSize.width * scale) / 2,
      (size.height - imageSize.height * scale) / 2,
      imageSize.width * scale,
      imageSize.height * scale,
    );
    canvas.drawImageRect(
      image,
      Offset.zero & imageSize,
      bounds,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final crop = coverCropForPreset(preset, imageSize);
    final selection = Rect.fromLTWH(
      bounds.left + crop.left * bounds.width,
      bounds.top + crop.top * bounds.height,
      crop.width * bounds.width,
      crop.height * bounds.height,
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds)
        ..addRect(selection),
      Paint()..color = Colors.black.withValues(alpha: .58),
    );
    canvas.drawRect(
      selection,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CoverPreviewPainter oldDelegate) =>
      image != oldDelegate.image ||
      preset != oldDelegate.preset ||
      color != oldDelegate.color;
}
