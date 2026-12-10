import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../platform/artwork_file_picker.dart';
import '../../platform/series_web_link.dart';
import '../covers/cover_crop_dialog.dart';
import 'series_artwork_catalog.dart';
import 'series_artwork_search.dart';
import 'series_backdrop.dart';
import 'series_background_crop_dialog.dart';
import 'series_background_selection.dart';
import 'series_background_store.dart';

/// A non-null choice has already been committed. Dismissal never writes a draft.
class SeriesBackgroundChoice {
  const SeriesBackgroundChoice(this.selection);
  final SeriesBackgroundSelection selection;
  Uri? get uri => selection.uri;
}

/// Builds the reading preview at the viewport's actual dimensions.
/// The dialog scales it down while preserving the artwork's framing.
typedef SeriesBackgroundPreviewBuilder =
    Widget Function(
      BuildContext context,
      SeriesBackgroundSelection selection,
      Uint8List? bytes,
    );

Future<SeriesBackgroundChoice?> chooseSeriesBackground(
  BuildContext context, {
  required SeriesId seriesId,
  required String title,
  required SeriesBackgroundStore store,
  required Uri? currentBackground,
  List<String> searchAliases = const [],
  SeriesBackgroundSelection? currentSelection,
  SeriesBackgroundPreviewBuilder? previewBuilder,
  Size? previewViewport,
  Size? artworkViewport,
  Future<Uint8List> Function()? loadCover,
  Future<XFile?> Function()? pickImage,
  SeriesArtworkCatalog Function()? catalogFactory,
}) => showDialog<SeriesBackgroundChoice>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SeriesBackgroundDialog(
    seriesId: seriesId,
    title: title,
    searchAliases: searchAliases,
    store: store,
    current:
        currentSelection ??
        SeriesBackgroundSelection(
          mode: currentBackground == null
              ? SeriesBackgroundMode.automatic
              : SeriesBackgroundMode.image,
          uri: currentBackground,
          settings: currentBackground == null
              ? const SeriesBackgroundSettings()
              : SeriesBackgroundSettings.legacy,
        ),
    loadCover: loadCover,
    pickImage: pickImage ?? _pickImage,
    previewBuilder: previewBuilder,
    previewViewport: previewViewport ?? MediaQuery.sizeOf(context),
    artworkViewport: artworkViewport,
    catalogFactory: catalogFactory,
  ),
);

Future<XFile?> _pickImage() => pickArtworkFile(tr('预览背景'));

class _SeriesBackgroundDialog extends StatefulWidget {
  const _SeriesBackgroundDialog({
    required this.seriesId,
    required this.title,
    required this.searchAliases,
    required this.store,
    required this.current,
    required this.pickImage,
    required this.previewViewport,
    this.artworkViewport,
    this.previewBuilder,
    this.loadCover,
    this.catalogFactory,
  });
  final SeriesId seriesId;
  final String title;
  final List<String> searchAliases;
  final SeriesBackgroundStore store;
  final SeriesBackgroundSelection current;
  final Future<XFile?> Function() pickImage;
  final Future<Uint8List> Function()? loadCover;
  final SeriesBackgroundPreviewBuilder? previewBuilder;
  final Size previewViewport;
  final Size? artworkViewport;
  final SeriesArtworkCatalog Function()? catalogFactory;

  @override
  State<_SeriesBackgroundDialog> createState() =>
      _SeriesBackgroundDialogState();
}

class _SeriesBackgroundDialogState extends State<_SeriesBackgroundDialog> {
  late SeriesBackgroundSelection _draft = widget.current;
  Uint8List? _bytes;
  var _busy = false;
  var _search = false;
  var _selectionRevision = 0;
  String? _error;
  String? _dimensions;

  bool get _hasImage => _bytes != null || _draft.uri != null;
  bool get _canApply =>
      !_busy &&
      (_draft.mode != SeriesBackgroundMode.image || _hasImage) &&
      (_bytes != null || _draft != widget.current);

  Future<void> _choose() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _selectionRevision++;
      _error = null;
    });
    try {
      final file = await widget.pickImage();
      if (file == null || !mounted) return;
      if (await file.length() > SeriesBackgroundStore.maxInputBytes) {
        throw FormatException(tr('请选取不超过 40 MB 的背景图片'));
      }
      await _preview(await file.readAsBytes());
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cropBackground() async {
    final bytes = _bytes;
    final uri = _draft.uri;
    if (_busy || (bytes == null && uri?.scheme != 'file')) return;
    final ratio =
        (widget.artworkViewport ?? widget.previewViewport).aspectRatio;
    if (!ratio.isFinite || ratio <= 0) return;
    setState(() {
      _busy = true;
      _selectionRevision++;
      _error = null;
    });
    try {
      final crop = await showSeriesBackgroundCropDialog(
        context,
        title: widget.title,
        aspectRatio: ratio,
        initialCrop: _draft.settings.cropRect,
        loadOriginal: () => bytes != null
            ? Future.value(bytes)
            : File.fromUri(uri!).readAsBytes(),
      );
      if (!mounted || crop == null) return;
      setState(() {
        _draft = _draft.copyWith(
          settings: _draft.settings.copyWith(cropRect: crop),
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cropCover() async {
    final loadCover = widget.loadCover;
    if (_busy || loadCover == null) return;
    setState(() {
      _busy = true;
      _selectionRevision++;
      _error = null;
    });
    const settings = SeriesBackgroundSettings.legacy;
    try {
      final uri = await showCoverBackgroundCropDialog(
        context,
        title: widget.title,
        loadOriginal: loadCover,
        maxEdge: SeriesBackgroundStore.maxImageEdge,
        saveBackground: (bytes) => widget.store.importBytes(
          widget.seriesId,
          bytes,
          settings: settings,
        ),
      );
      if (!mounted || uri == null) return;
      Navigator.of(context).pop(
        SeriesBackgroundChoice(
          SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.image,
            settings: settings,
            uri: uri,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview(
    Uint8List bytes, {
    SeriesArtworkCandidate? candidate,
  }) async {
    final dimensions = await _imageDimensions(bytes);
    if (!mounted) return;
    final ratio = dimensions.width / dimensions.height;
    setState(() {
      _bytes = bytes;
      _dimensions = '${dimensions.width} × ${dimensions.height}';
      _draft = SeriesBackgroundSelection(
        mode: SeriesBackgroundMode.image,
        settings: SeriesBackgroundSettings(
          fit: ratio >= 2.6
              ? SeriesBackgroundFit.contain
              : SeriesBackgroundFit.cover,
          focalY: ratio >= 2.6 ? -1 : -.5,
        ),
        source: candidate == null
            ? null
            : SeriesBackgroundSource(
                provider: candidate.provider,
                title: candidate.title,
                itemId: candidate.id,
                pageUri: candidate.pageUri,
                imageUri: candidate.imageUri,
              ),
      );
      _error = null;
    });
  }

  Future<void> _selectCandidate(
    SeriesArtworkCandidate candidate,
    Uint8List bytes,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _preview(bytes, candidate: candidate);
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    if (!_canApply) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final SeriesBackgroundSelection saved;
      switch (_draft.mode) {
        case SeriesBackgroundMode.automatic:
          await widget.store.reset(widget.seriesId);
          saved = const SeriesBackgroundSelection();
        case SeriesBackgroundMode.gradient:
          saved = await widget.store.useGradient(widget.seriesId);
        case SeriesBackgroundMode.blurredCover:
          saved = await widget.store.useBlurredCover(widget.seriesId);
        case SeriesBackgroundMode.image:
          if (_bytes case final bytes?) {
            final uri = await widget.store.importBytes(
              widget.seriesId,
              bytes,
              settings: _draft.settings,
              source: _draft.source,
            );
            saved = _draft.copyWith(uri: uri);
          } else {
            saved = await widget.store.updateSettings(
              widget.seriesId,
              _draft.settings,
            );
          }
      }
      if (mounted) Navigator.of(context).pop(SeriesBackgroundChoice(saved));
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    setState(
      () => _error = switch (error) {
        FormatException() => error.message.toString(),
        FileSystemException() => tr('无法读写背景图片，请确认文件可访问且有可用空间。'),
        _ => tr('无法读取这张图片，请选取有效的 PNG、JPEG 或 WebP 图片。'),
      },
    );
  }

  void _mode(SeriesBackgroundMode mode) {
    if (_busy || mode == _draft.mode) return;
    setState(() {
      _selectionRevision++;
      _draft = _draft.copyWith(mode: mode);
      _error = null;
    });
  }

  void _settings(SeriesBackgroundSettings settings) {
    if (!_busy) setState(() => _draft = _draft.copyWith(settings: settings));
  }

  Future<void> _openSource(Uri uri) async {
    final opened = await openSeriesWebLink(uri.toString());
    if (!opened && mounted) {
      setState(() => _error = trf('无法打开来源页面：{uri}', {'uri': uri}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectionRevision = _selectionRevision;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 1050,
        title: Text(
          trf('作品背景 · {title}', {'title': widget.title}),
          maxLines: 2,
        ),
        content: SizedBox(
          width: 1010,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final width = bounds.maxWidth;
              final sideBySide =
                  width >= 740 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 18;
              final previewWidth = sideBySide
                  ? ((width - CNSpace.xl) * .61).floorToDouble()
                  : width;
              final controlsWidth = sideBySide
                  ? width - previewWidth - CNSpace.xl
                  : width;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Keep both panes mounted when resizing or changing text
                  // scale so an expanded section and selector retain focus.
                  Wrap(
                    spacing: CNSpace.xl,
                    runSpacing: CNSpace.md,
                    children: [
                      SizedBox(
                        width: previewWidth,
                        child: _previewWidget(context),
                      ),
                      SizedBox(
                        width: controlsWidth,
                        child: _backgroundControls(context),
                      ),
                    ],
                  ),
                  if (_search) ...[
                    const Divider(height: CNSpace.xxl),
                    SeriesArtworkSearch(
                      initialQuery: widget.title,
                      searchAliases: widget.searchAliases,
                      enabled: !_busy,
                      selectionRevision: selectionRevision,
                      catalogFactory: widget.catalogFactory,
                      onSelected: (candidate, bytes) {
                        // Respect another choice even before the next frame
                        // delivers its revision to the search widget.
                        if (selectionRevision == _selectionRevision) {
                          _selectCandidate(candidate, bytes);
                        }
                      },
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        actions: [
          if (widget.current.mode != SeriesBackgroundMode.automatic)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _mode(SeriesBackgroundMode.automatic),
              child: Text(tr('恢复自动')),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(tr('关闭')),
          ),
          FilledButton(
            onPressed: _canApply ? _apply : null,
            child: Text(tr('应用背景')),
          ),
        ],
      ),
    );
  }

  Widget _backgroundControls(BuildContext context) {
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: palette.textSecondary,
    );
    final image = _draft.mode == SeriesBackgroundMode.image;
    final source = image ? _draft.source : null;
    final crop = _draft.settings.cropRect;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        CNSegmentedButton<SeriesBackgroundMode>(
          segments: [
            ButtonSegment(
              value: SeriesBackgroundMode.automatic,
              label: Text(tr('自动封面')),
            ),
            ButtonSegment(
              value: SeriesBackgroundMode.image,
              label: Text(tr('自选图片')),
            ),
            ButtonSegment(
              value: SeriesBackgroundMode.blurredCover,
              label: Text(tr('模糊底图')),
            ),
            ButtonSegment(
              value: SeriesBackgroundMode.gradient,
              label: Text(tr('柔和渐变')),
            ),
          ],
          selected: {_draft.mode},
          showSelectedIcon: false,
          onSelectionChanged: _busy ? null : (values) => _mode(values.single),
        ),
        const SizedBox(height: CNSpace.xs),
        Text(switch (_draft.mode) {
          SeriesBackgroundMode.automatic => tr('使用作品封面作为阅读首页背景。'),
          SeriesBackgroundMode.image => tr('选取图片或搜索漫画横图。'),
          SeriesBackgroundMode.blurredCover => tr('用现有封面的色彩铺满阅读首页。'),
          SeriesBackgroundMode.gradient => tr('背景随应用主题显示柔和渐变。'),
        }, style: hint),
        if (image && _hasImage) ...[
          const SizedBox(height: CNSpace.md),
          if (crop == null) ...[
            Wrap(
              spacing: CNSpace.xs,
              runSpacing: CNSpace.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CNSegmentedButton<SeriesBackgroundFit>(
                  segments: [
                    ButtonSegment(
                      value: SeriesBackgroundFit.cover,
                      label: Text(tr('铺满裁切')),
                    ),
                    ButtonSegment(
                      value: SeriesBackgroundFit.contain,
                      label: Text(tr('完整横幅')),
                    ),
                  ],
                  selected: {_draft.settings.fit},
                  showSelectedIcon: false,
                  onSelectionChanged: _busy
                      ? null
                      : (values) => _settings(
                          _draft.settings.copyWith(fit: values.single),
                        ),
                ),
                if (_dimensions != null) Text(_dimensions!, style: hint),
              ],
            ),
            const SizedBox(height: CNSpace.xxs),
            Text(
              _draft.settings.fit == SeriesBackgroundFit.contain
                  ? tr('100% 显示整张图片，用渐变衔接边缘。放大后可调整构图。')
                  : tr('填满阅读首页。可调整位置，让主体留在画面中。'),
              style: hint,
            ),
            _zoomSlider(),
            ExpansionTile(
              key: const ValueKey('background-position-controls'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(tr('调整画面位置')),
              children: [
                _positionSlider(
                  tr('水平位置'),
                  _draft.settings.focalX,
                  (value) => _settings(_draft.settings.copyWith(focalX: value)),
                ),
                _positionSlider(
                  tr('垂直位置'),
                  _draft.settings.focalY,
                  (value) => _settings(_draft.settings.copyWith(focalY: value)),
                ),
              ],
            ),
          ] else
            Text(tr('使用框选区域填满阅读首页。'), style: hint),
          Wrap(
            spacing: CNSpace.xs,
            children: [
              TextButton.icon(
                onPressed: _busy ? null : _cropBackground,
                icon: const Icon(CupertinoIcons.crop, size: 17),
                label: Text(crop == null ? tr('框选背景…') : tr('重新框选…')),
              ),
              if (crop != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _settings(
                          _draft.settings.copyWith(clearCrop: true),
                        ),
                  child: Text(tr('清除选框')),
                ),
            ],
          ),
          if (source != null)
            TextButton.icon(
              onPressed: _busy || source.pageUri == null
                  ? null
                  : () => _openSource(source.pageUri!),
              icon: const Icon(CupertinoIcons.arrow_up_right, size: 14),
              label: Text(
                '${source.provider} · ${source.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        const SizedBox(height: CNSpace.sm),
        Wrap(
          spacing: CNSpace.xs,
          runSpacing: CNSpace.xxs,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : _choose,
              icon: const Icon(CupertinoIcons.photo_on_rectangle, size: 17),
              label: Text(tr('选取图片…')),
            ),
            if (widget.loadCover != null)
              TextButton.icon(
                onPressed: _busy ? null : _cropCover,
                icon: const Icon(CupertinoIcons.crop, size: 17),
                label: Text(tr('裁剪封面…')),
              ),
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => setState(() => _search = !_search),
              icon: Icon(
                _search ? CupertinoIcons.chevron_up : CupertinoIcons.search,
                size: 17,
              ),
              label: Text(_search ? tr('收起在线检索') : tr('查找漫画横图')),
            ),
          ],
        ),
        const SizedBox(height: CNSpace.xs),
        Text(tr('支持 PNG、JPEG、WebP，最大 40 MB。'), style: hint),
        if (_busy && ModalRoute.isCurrentOf(context) == true) ...[
          const SizedBox(height: CNSpace.sm),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: CNSpace.xs),
              Flexible(child: Text(tr('正在处理背景…'))),
            ],
          ),
        ],
        if (_error case final message?) ...[
          const SizedBox(height: CNSpace.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _zoomSlider() {
    final zoom = _draft.settings.zoomPercent;
    const min = SeriesBackgroundSettings.minZoomPercent;
    const max = SeriesBackgroundSettings.maxZoomPercent;
    return Row(
      children: [
        Text(tr('背景缩放')),
        Expanded(
          child: Slider(
            key: const ValueKey('series-background-zoom'),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            value: zoom.toDouble(),
            label: '$zoom%',
            onChanged: _busy
                ? null
                : (value) => _settings(
                    _draft.settings.copyWith(zoomPercent: value.round()),
                  ),
            semanticFormatterCallback: (value) =>
                trf('背景缩放 {percent}%', {'percent': value.round()}),
          ),
        ),
        Text('$zoom%'),
      ],
    );
  }

  Widget _positionSlider(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) => Row(
    children: [
      Text(label),
      Expanded(
        child: Slider(
          key: ValueKey(label),
          min: -1,
          max: 1,
          value: value,
          label: '${((value + 1) * 50).round()}%',
          onChanged: _busy ? null : onChanged,
          semanticFormatterCallback: (value) =>
              '$label ${((value + 1) * 50).round()}%',
        ),
      ),
    ],
  );

  Widget _previewWidget(BuildContext context) {
    final image = _draft.mode == SeriesBackgroundMode.image;
    final palette = CNPalette.of(context);
    if (widget.previewBuilder case final builder?) {
      final maxHeight = (MediaQuery.sizeOf(context).height * .52).clamp(
        140.0,
        460.0,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            key: const ValueKey('series-background-preview'),
            borderRadius: CNRadius.control,
            child: IgnorePointer(
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topLeft,
                      child: builder(context, _draft, image ? _bytes : null),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: CNSpace.xs),
          Text(
            tr('阅读首页效果预览 · 按比例缩小'),
            style: TextStyle(color: palette.textSecondary, fontSize: 12),
          ),
        ],
      );
    }
    return ClipRRect(
      borderRadius: CNRadius.control,
      child: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height:
              (constraints.maxWidth * .43).clamp(150.0, 300.0) +
              (MediaQuery.textScalerOf(context).scale(70) - 70).clamp(
                0.0,
                double.infinity,
              ),
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SeriesBackdrop(
                key: const ValueKey('series-background-preview'),
                textEdge: .65,
                selection: _draft,
                bytes: image ? _bytes : null,
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      image && !_hasImage
                          ? tr('选取一张图片，预览详情页效果')
                          : _draft.mode == SeriesBackgroundMode.automatic
                          ? tr('自动使用作品封面作为背景')
                          : tr('详情页背景预览'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<({int width, int height})> _imageDimensions(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > SeriesBackgroundStore.maxInputBytes) {
    throw FormatException(tr('请选取不超过 40 MB 的背景图片'));
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width, height = descriptor.height;
    if (width <= 0 ||
        height <= 0 ||
        width > SeriesBackgroundStore.maxSourceEdge ||
        height > SeriesBackgroundStore.maxSourceEdge ||
        width * height > SeriesBackgroundStore.maxSourcePixels) {
      throw FormatException(tr('图片尺寸过大，请选择较小的横图'));
    }
    return (width: width, height: height);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}
