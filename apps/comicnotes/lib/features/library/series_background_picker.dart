import 'dart:io' show FileSystemException;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../covers/cover_crop_dialog.dart';
import 'series_backdrop.dart';
import 'series_background_store.dart';

typedef SeriesBackgroundChoice = ({Uri? uri});

/// A null result means dismissal. A non-null result has already been saved;
/// its null URI restores the normal cover-backed artwork.
Future<SeriesBackgroundChoice?> chooseSeriesBackground(
  BuildContext context, {
  required SeriesId seriesId,
  required String title,
  required SeriesBackgroundStore store,
  required Uri? currentBackground,
  Widget? previewCover,
  Future<Uint8List> Function()? loadCover,
  Future<XFile?> Function()? pickImage,
}) => showDialog<SeriesBackgroundChoice>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SeriesBackgroundDialog(
    seriesId: seriesId,
    title: title,
    store: store,
    currentBackground: currentBackground,
    previewCover: previewCover,
    loadCover: loadCover,
    pickImage: pickImage ?? _pickImage,
  ),
);

Future<XFile?> _pickImage() => openFile(
  confirmButtonText: '选取背景',
  acceptedTypeGroups: const [
    XTypeGroup(
      label: '图片',
      uniformTypeIdentifiers: [
        'public.png',
        'public.jpeg',
        'org.webmproject.webp',
      ],
      extensions: ['png', 'jpg', 'jpeg', 'webp'],
    ),
  ],
);

class _SeriesBackgroundDialog extends StatefulWidget {
  const _SeriesBackgroundDialog({
    required this.seriesId,
    required this.title,
    required this.store,
    required this.currentBackground,
    required this.previewCover,
    required this.loadCover,
    required this.pickImage,
  });

  final SeriesId seriesId;
  final String title;
  final SeriesBackgroundStore store;
  final Uri? currentBackground;
  final Widget? previewCover;
  final Future<Uint8List> Function()? loadCover;
  final Future<XFile?> Function() pickImage;

  @override
  State<_SeriesBackgroundDialog> createState() =>
      _SeriesBackgroundDialogState();
}

class _SeriesBackgroundDialogState extends State<_SeriesBackgroundDialog> {
  var _busy = false;
  String? _error;

  Future<void> _choose() => _save(() async {
    final file = await widget.pickImage();
    if (file == null || !mounted) return null;
    if (await file.length() > SeriesBackgroundStore.maxInputBytes) {
      throw const FormatException('请选取不超过 40 MB 的背景图片');
    }
    final bytes = await file.readAsBytes();
    final uri = await widget.store.importBytes(widget.seriesId, bytes);
    return (uri: uri);
  });

  Future<void> _cropCover() => _save(() async {
    final uri = await showCoverBackgroundCropDialog(
      context,
      title: widget.title,
      loadOriginal: widget.loadCover!,
      maxEdge: SeriesBackgroundStore.maxImageEdge,
      saveBackground: (bytes) =>
          widget.store.importBytes(widget.seriesId, bytes),
    );
    return uri == null ? null : (uri: uri);
  });

  Future<void> _reset() => _save(() async {
    await widget.store.reset(widget.seriesId);
    return (uri: null);
  });

  Future<void> _save(
    Future<SeriesBackgroundChoice?> Function() operation,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final choice = await operation();
      if (mounted && choice != null) Navigator.of(context).pop(choice);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message.toString());
    } on FileSystemException {
      if (mounted) {
        setState(() => _error = '无法保存背景图片，请确认文件可访问且有可用空间。');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = '无法读取这张图片，请选取有效的 PNG、JPEG 或 WebP 图片。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final current = widget.currentBackground;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 660,
        title: Text('作品背景 · ${widget.title}', maxLines: 2),
        content: SizedBox(
          width: 580,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ColoredBox(
                  color: palette.canvas,
                  child: current == null && widget.previewCover == null
                      ? const _BackgroundPlaceholder(label: '自动使用作品封面作为背景')
                      : AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              SeriesBackdrop(
                                key: const ValueKey(
                                  'series-background-preview',
                                ),
                                textEdge: .56,
                                backgroundUri: current,
                                cover: widget.previewCover,
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: FractionallySizedBox(
                                  widthFactor: .56,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: ExcludeSemantics(
                                      child: Text(
                                        widget.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: CNTypography.headline,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              const Text('背景会铺满阅读首页。可裁剪作品封面，也可选取一张横图。'),
              const SizedBox(height: 4),
              Text(
                '本机外观设置 · PNG、JPEG、WebP · 不超过 40 MB',
                style: TextStyle(color: palette.textSecondary, fontSize: 12),
              ),
              if (_busy) ...[
                const SizedBox(height: 12),
                const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text('正在处理背景…'),
                  ],
                ),
              ],
              if (_error case final message?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (current != null)
            TextButton(
              onPressed: _busy ? null : _reset,
              child: const Text('恢复自动'),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          if (widget.loadCover != null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _cropCover,
              icon: const Icon(Icons.crop, size: 17),
              label: const Text('裁剪封面…'),
            ),
          FilledButton.icon(
            onPressed: _busy ? null : _choose,
            icon: const Icon(Icons.image_outlined, size: 17),
            label: const Text('选取图片…'),
          ),
        ],
      ),
    );
  }
}

class _BackgroundPlaceholder extends StatelessWidget {
  const _BackgroundPlaceholder({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.panorama_outlined,
            size: 32,
            color: CNPalette.of(context).textSecondary,
          ),
          const SizedBox(height: 8),
          Text(label, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}
