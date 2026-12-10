import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'cover_crop.dart';
import 'cover_crop_preview.dart';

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
    saveCrop: (image, crop) => saveCoverCrop(image, crop, applicationSupport),
    scopeNotice: scopeNotice,
  ),
);

Future<Uri?> showCoverBackgroundCropDialog(
  BuildContext context, {
  required String title,
  required Future<Uint8List> Function() loadOriginal,
  required Future<Uri> Function(Uint8List) saveBackground,
  required int maxEdge,
}) => showDialog<Uri>(
  context: context,
  barrierDismissible: false,
  builder: (_) => CoverCropDialog(
    title: title,
    loadOriginal: loadOriginal,
    background: true,
    saveCrop: (image, crop) async => saveBackground(
      await encodeCoverCrop(image, crop, maxWidth: maxEdge, maxHeight: maxEdge),
    ),
  ),
);

class CoverCropDialog extends StatefulWidget {
  const CoverCropDialog({
    super.key,
    required this.title,
    required this.loadOriginal,
    required this.saveCrop,
    this.background = false,
    this.loadComicOriginal,
    this.scopeNotice,
  });

  final String title;
  final Future<Uint8List> Function() loadOriginal;
  final Future<Uint8List> Function()? loadComicOriginal;
  final Future<Uri> Function(ui.Image, Rect) saveCrop;
  final bool background;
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

  void _resetSelection(ui.Image image) {
    _preset = widget.background
        ? CoverCropPreset.landscape
        : CoverCropPreset.free;
    _crop = coverCropForPreset(
      _preset,
      Size(image.width.toDouble(), image.height.toDouble()),
    );
    _showOriginal = false;
  }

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
        _resetSelection(image);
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
        _loadError = tr('无法读取封面，请确认漫画或封面图片仍可访问。');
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
      final uri = await widget.saveCrop(image, _crop);
      if (!mounted) return;
      Navigator.of(context).pop(uri);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = widget.background
            ? tr('背景保存失败，请检查可用空间后重试。')
            : tr('封面保存失败，请检查可用空间后重试。');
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
        title: Text(
          trf('{tr} · {title}', {
            'tr': widget.background ? tr('裁剪封面作为背景') : tr('裁剪封面'),
            'title': widget.title,
          }),
          maxLines: 2,
        ),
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
                  segments: [
                    ButtonSegment(value: false, label: Text(tr('当前封面'))),
                    ButtonSegment(value: true, label: Text(tr('原漫画封面'))),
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
                      ? const Center(
                          child: CNSystemSymbol(
                            'photo',
                            fallback: CupertinoIcons.photo,
                            size: 24,
                          ),
                        )
                      : CoverCropPreview(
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
                    child: Text(tr('重新载入')),
                  ),
              ],
              const SizedBox(height: 10),
              CNPopupMenuButton<CoverCropPreset>(
                key: const ValueKey('cover-crop-preset-menu'),
                tooltip: tr('裁剪比例'),
                enabled: ready,
                initialValue: _preset,
                itemBuilder: (_) => [
                  for (final preset
                      in widget.background
                          ? const [
                              CoverCropPreset.landscape,
                              CoverCropPreset.free,
                            ]
                          : CoverCropPreset.values.where(
                              (preset) => preset != CoverCropPreset.landscape,
                            ))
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
                      Text(trf('比例：{label}', {'label': _presetLabel(_preset)})),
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
                    icon: CNSystemSymbol(
                      _showOriginal ? 'crop' : 'photo',
                      fallback: _showOriginal
                          ? CupertinoIcons.crop
                          : CupertinoIcons.photo,
                      size: 16,
                    ),
                    label: Text(_showOriginal ? tr('返回选区') : tr('查看原图')),
                  ),
                  TextButton.icon(
                    key: const ValueKey('cover-crop-reset'),
                    onPressed: !ready
                        ? null
                        : () => setState(() => _resetSelection(image)),
                    icon: const CNSystemSymbol(
                      'arrow.counterclockwise',
                      fallback: CupertinoIcons.refresh,
                      size: 16,
                    ),
                    label: Text(tr('重置选区')),
                  ),
                ],
              ),
              Text(
                widget.background
                    ? tr('拖动选区移动，拖动四角调整大小。保存后可在作品首页看到背景。')
                    : _preset == CoverCropPreset.standardCoverFrame
                    ? tr('把 2:3 选框拖到正封上，再拖动四角缩放，让书脊和封皮边缘留在框外。')
                    : tr('拖动选区移动，拖动四角调整大小。仅保存封面副本，原漫画保持完整。'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(tr('取消')),
          ),
          FilledButton.icon(
            key: const ValueKey('cover-crop-save'),
            onPressed: ready ? _save : null,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const CNSystemSymbol(
                    'checkmark',
                    fallback: CupertinoIcons.checkmark,
                    size: 16,
                  ),
            label: Text(
              _saving
                  ? tr('正在保存…')
                  : widget.background
                  ? tr('保存背景')
                  : tr('保存封面'),
            ),
          ),
        ],
      ),
    );
  }
}

String _presetLabel(CoverCropPreset preset) => switch (preset) {
  CoverCropPreset.free => tr('自由'),
  CoverCropPreset.standardCoverFrame => tr('标准封面框（2:3）'),
  CoverCropPreset.portrait => '2:3',
  CoverCropPreset.book => '3:4',
  CoverCropPreset.square => '1:1',
  CoverCropPreset.landscape => '16:9',
  CoverCropPreset.leftHalf => tr('左半页'),
  CoverCropPreset.rightHalf => tr('右半页'),
};
