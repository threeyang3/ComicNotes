import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../platform/series_web_link.dart';
import '../covers/cover_crop_dialog.dart';
import 'series_artwork_catalog.dart';
import 'series_artwork_search.dart';
import 'series_backdrop.dart';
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
  SeriesBackgroundSelection? currentSelection,
  SeriesBackgroundPreviewBuilder? previewBuilder,
  Future<Uint8List> Function()? loadCover,
  Future<XFile?> Function()? pickImage,
  SeriesArtworkCatalog Function()? catalogFactory,
}) => showDialog<SeriesBackgroundChoice>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SeriesBackgroundDialog(
    seriesId: seriesId,
    title: title,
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
    catalogFactory: catalogFactory,
  ),
);

Future<XFile?> _pickImage() => openFile(
  confirmButtonText: '预览背景',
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
    required this.current,
    required this.pickImage,
    this.previewBuilder,
    this.loadCover,
    this.catalogFactory,
  });
  final SeriesId seriesId;
  final String title;
  final SeriesBackgroundStore store;
  final SeriesBackgroundSelection current;
  final Future<XFile?> Function() pickImage;
  final Future<Uint8List> Function()? loadCover;
  final SeriesBackgroundPreviewBuilder? previewBuilder;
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
        throw const FormatException('请选取不超过 40 MB 的背景图片');
      }
      await _preview(await file.readAsBytes());
    } catch (error) {
      _showError(error);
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
        FileSystemException() => '无法读写背景图片，请确认文件可访问且有可用空间。',
        _ => '无法读取这张图片，请选取有效的 PNG、JPEG 或 WebP 图片。',
      },
    );
  }

  void _mode(SeriesBackgroundMode mode) {
    if (_busy) return;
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
    if (!opened && mounted) setState(() => _error = '无法打开来源页面：$uri');
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final image = _draft.mode == SeriesBackgroundMode.image;
    final source = image ? _draft.source : null;
    final hintStyle = TextStyle(color: palette.textSecondary, fontSize: 12);
    final selectionRevision = _selectionRevision;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 900,
        title: Text('作品背景 · ${widget.title}', maxLines: 2),
        content: SizedBox(
          width: 840,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _previewWidget(context),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _modeChip('自动封面', SeriesBackgroundMode.automatic),
                  _modeChip('自选图片', SeriesBackgroundMode.image),
                  _modeChip('柔和渐变', SeriesBackgroundMode.gradient),
                ],
              ),
              const SizedBox(height: 8),
              Text(switch (_draft.mode) {
                SeriesBackgroundMode.automatic => '沿用作品封面背景，可随时切换为横图或渐变。',
                SeriesBackgroundMode.image => '仅调整详情页背景，保留完整封面与阅读内容。',
                SeriesBackgroundMode.gradient => '使用随主题变化的静态渐变，适合暂时没有合适横图的作品。',
              }, style: hintStyle),
              if (image && _hasImage) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('铺满裁切'),
                      selected:
                          _draft.settings.fit == SeriesBackgroundFit.cover,
                      onSelected: _busy
                          ? null
                          : (_) => _settings(
                              _draft.settings.copyWith(
                                fit: SeriesBackgroundFit.cover,
                              ),
                            ),
                    ),
                    ChoiceChip(
                      label: const Text('完整横幅'),
                      selected:
                          _draft.settings.fit == SeriesBackgroundFit.contain,
                      onSelected: _busy
                          ? null
                          : (_) => _settings(
                              _draft.settings.copyWith(
                                fit: SeriesBackgroundFit.contain,
                                focalY: -1,
                              ),
                            ),
                    ),
                    if (_dimensions != null)
                      Text(_dimensions!, style: hintStyle),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _draft.settings.fit == SeriesBackgroundFit.contain
                      ? '完整显示图片，空白处由渐变衔接。超宽横图推荐此方式。'
                      : '保留图片比例并填满背景，使用位置调整避开重要画面。',
                  style: hintStyle,
                ),
                ExpansionTile(
                  key: const ValueKey('background-position-controls'),
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: const Text('调整画面位置'),
                  children: [
                    _positionSlider(
                      '水平位置',
                      _draft.settings.focalX,
                      (value) =>
                          _settings(_draft.settings.copyWith(focalX: value)),
                    ),
                    _positionSlider(
                      '垂直位置',
                      _draft.settings.focalY,
                      (value) =>
                          _settings(_draft.settings.copyWith(focalY: value)),
                    ),
                  ],
                ),
                if (source != null)
                  TextButton.icon(
                    onPressed: _busy || source.pageUri == null
                        ? null
                        : () => _openSource(source.pageUri!),
                    icon: const Icon(Icons.open_in_new, size: 14),
                    label: Text(
                      '来源：${source.provider} · ${source.title}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _choose,
                    icon: const Icon(Icons.photo_library_outlined, size: 17),
                    label: const Text('选取图片…'),
                  ),
                  if (widget.loadCover != null)
                    TextButton.icon(
                      onPressed: _busy ? null : _cropCover,
                      icon: const Icon(Icons.crop, size: 17),
                      label: const Text('裁剪封面…'),
                    ),
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _search = !_search),
                    icon: Icon(
                      _search ? Icons.expand_less : Icons.search,
                      size: 17,
                    ),
                    label: Text(_search ? '收起在线检索' : '查找漫画横图'),
                  ),
                ],
              ),
              if (_search) ...[
                const SizedBox(height: 12),
                SeriesArtworkSearch(
                  initialQuery: widget.title,
                  enabled: !_busy,
                  selectionRevision: selectionRevision,
                  catalogFactory: widget.catalogFactory,
                  onSelected: (candidate, bytes) {
                    // Respect a mode/local-image change even before the next
                    // frame delivers the new revision to the search widget.
                    if (selectionRevision == _selectionRevision) {
                      _selectCandidate(candidate, bytes);
                    }
                  },
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '先预览，点击“应用背景”后保存到本机。PNG、JPEG、WebP，不超过 40 MB。',
                style: hintStyle,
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
                    Flexible(child: Text('正在处理背景…')),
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
          if (widget.current.mode != SeriesBackgroundMode.automatic)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _mode(SeriesBackgroundMode.automatic),
              child: const Text('恢复自动'),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: _canApply ? _apply : null,
            child: const Text('应用背景'),
          ),
        ],
      ),
    );
  }

  Widget _modeChip(String label, SeriesBackgroundMode mode) => ChoiceChip(
    label: Text(label),
    selected: _draft.mode == mode,
    onSelected: _busy ? null : (_) => _mode(mode),
  );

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
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            key: const ValueKey('series-background-preview'),
            borderRadius: BorderRadius.circular(12),
            child: IgnorePointer(
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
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
          const SizedBox(height: 6),
          Text(
            '阅读首页效果预览 · 按比例缩小',
            style: TextStyle(color: palette.textSecondary, fontSize: 12),
          ),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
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
                          ? '选取一张图片，预览详情页效果'
                          : _draft.mode == SeriesBackgroundMode.automatic
                          ? '自动使用作品封面作为背景'
                          : '详情页背景预览',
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
    throw const FormatException('请选取不超过 40 MB 的背景图片');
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
      throw const FormatException('图片尺寸过大，请选择较小的横图');
    }
    return (width: width, height: height);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}
