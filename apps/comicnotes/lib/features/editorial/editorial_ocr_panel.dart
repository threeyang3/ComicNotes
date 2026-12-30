import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chapter_alignment.dart';
import 'chapter_candidates.dart';
import 'editorial_session.dart';
import '../translation/japanese_text_selection.dart';
import '../translation/reading_study_dialog.dart';
import '../translation/translation_settings.dart';
import '../translation/translation_geometry.dart';
import '../translation/vocabulary_dialog.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';

class EditorialOcrPanel extends StatefulWidget {
  const EditorialOcrPanel({
    super.key,
    required this.session,
    required this.pageIndex,
    required this.quarterTurns,
    required this.onCandidates,
    required this.onUseText,
    this.translationSettings,
  });
  final EditorialSession session;
  final int pageIndex, quarterTurns;
  final ValueChanged<List<ChapterCandidate>> onCandidates;
  final void Function(String text, int pageIndex) onUseText;
  final TranslationSettingsStore? translationSettings;

  @override
  State<EditorialOcrPanel> createState() => _EditorialOcrPanelState();
}

class _EditorialOcrPanelState extends State<EditorialOcrPanel> {
  NativeEditorialCapabilities? _capabilities;
  Uint8List? _bytes;
  String? _pageDigest;
  ui.Image? _preview;
  OcrResult? _result;
  String? _language, _error;
  bool _loading = false, _recognizing = false;
  int _generation = 0;
  late int _page = widget.pageIndex;
  late int _turns = widget.quarterTurns;
  Rect _region = const Rect.fromLTWH(0, 0, 1, 1);
  Offset? _selectionStart;
  String? _ownedRequest;
  late final _translationSettings =
      widget.translationSettings ?? TranslationSettingsStore();

  Future<void> _study(String text, {bool addOnly = false}) async {
    final result = _result;
    final bytes = _bytes;
    if (result == null || bytes == null || _recognizing || _loading) return;
    final page = _page;
    final region = rotateTranslationRegion(
      NormalizedRect(_region.left, _region.top, _region.right, _region.bottom),
      (4 - _turns % 4) % 4,
    );
    await showReadingStudyDialog(
      context,
      text: text,
      contextText: result.text,
      settings: _translationSettings,
      vocabulary: widget.session.catalog.vocabulary,
      documentId: widget.session.document.id.value,
      pageId: widget.session.document.pageAt(page).id.value,
      pageIndex: page,
      pageDigest: _pageDigest ??= sha256.convert(bytes).toString(),
      region: region,
      addOnly: addOnly,
      isCurrent: () =>
          mounted && page == _page && widget.session.documentIsCurrent,
    );
  }

  Future<void> _cancelOwned() async {
    final request = _ownedRequest;
    if (request != null) {
      await widget.session.native.cancel(request).catchError((Object _) {});
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      final value = await widget.session.native.capabilities();
      if (!mounted) return;
      setState(() {
        _capabilities = value;
        _language = value.languages
            .where((s) => s == 'ja' || s.startsWith('ja-'))
            .firstOrNull;
      });
      if (value.available) await _loadPage();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _loadPage() async {
    final generation = ++_generation;
    await _cancelOwned();
    if (!mounted || generation != _generation) return;
    _preview?.dispose();
    _preview = null;
    _bytes = null;
    _pageDigest = null;
    setState(() {
      _loading = true;
      _result = null;
      _error = null;
      _region = const Rect.fromLTWH(0, 0, 1, 1);
    });
    ui.Codec? codec;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      final document = widget.session.document;
      final limit =
          _capabilities?.maximumInputBytes ?? NativeEditorial.maximumInputBytes;
      if (document.pageAt(_page).size > limit) {
        throw StateError(tr('这一页超过系统识别输入上限，请使用较小的页面副本。'));
      }
      final bytes = await document.readPage(_page);
      if (!mounted || generation != _generation) return;
      if (bytes.length > limit) throw StateError(tr('这一页超过系统识别输入上限。'));
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width, height = descriptor.height;
      if (width > 65536 ||
          height > 65536 ||
          width * height > 64 * 1024 * 1024) {
        throw StateError(tr('图片像素尺寸超过识别上限，未解码完整大图。'));
      }
      final scale = math.min(1.0, 1200 / math.max(width, height));
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      final frame = await codec.getNextFrame();
      if (!mounted || generation != _generation) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _bytes = bytes;
        _preview = frame.image;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = '$error');
      }
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
      codec?.dispose();
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _recognize() async {
    final bytes = _bytes, language = _language;
    if (bytes == null || language == null || _recognizing) return;
    final generation = _generation;
    final request = _ownedRequest = generateUuidV4();
    setState(() {
      _recognizing = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.session.native.recognize(
        bytes: bytes,
        language: language,
        quarterTurns: _turns,
        region: [_region.left, _region.top, _region.width, _region.height],
        requestId: request,
      );
      if (mounted && generation == _generation) {
        setState(() => _result = result);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = '$error');
      }
    } finally {
      if (_ownedRequest == request) _ownedRequest = null;
      if (mounted) setState(() => _recognizing = false);
    }
  }

  Future<void> _copyText(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('未能复制，请重试。'), kind: CNNoticeKind.error),
        );
      }
    }
  }

  Future<void> _reviewCandidates(OcrResult result) async {
    if (_recognizing || _language == null) return;
    final session = widget.session;
    final document = session.document;
    final toc = parseChapterTocBoxes(result.lines);
    if (toc.isEmpty) {
      widget.onCandidates(
        ocrChapterCandidates(
          result.lines.map((line) => line.text),
          document,
          _page,
        ),
      );
      return;
    }
    final tocPage = _page;
    final language = _language!;
    final generation = _generation;
    bool active() => mounted && generation == _generation;
    setState(() => _recognizing = true);
    late List<AlignedChapter> aligned;
    try {
      aligned = await probeAndAlignChapterToc(
        toc,
        pageCount: document.pageCount,
        tocIndex: tocPage,
        read: (index) async {
          if (!active()) throw StateError(tr('页码核对已取消。'));
          final bytes = await document.readPage(index);
          if (!active()) throw StateError(tr('页码核对已取消。'));
          final request = _ownedRequest = generateUuidV4();
          try {
            final probe = await session.native.recognize(
              bytes: bytes,
              language: language,
              requestId: request,
            );
            return probe.lines;
          } finally {
            if (_ownedRequest == request) _ownedRequest = null;
          }
        },
      );
    } catch (_) {
      if (!active()) return;
      aligned = toc.map(AlignedChapter.new).toList();
    } finally {
      if (mounted) setState(() => _recognizing = false);
    }
    if (!active()) return;
    if (!session.documentIsCurrent) {
      setState(() => _error = tr('本卷文件已变化，请重新打开整理器后核对目录。'));
      return;
    }
    widget.onCandidates(alignedTocCandidates(document, tocPage, aligned));
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_cancelOwned());
    _preview?.dispose();
    _bytes = null;
    super.dispose();
  }

  Widget _image() {
    final preview = _preview!;
    final rotated = _turns.isOdd;
    final ratio = rotated
        ? preview.height / preview.width
        : preview.width / preview.height;
    return Center(
      child: AspectRatio(
        aspectRatio: ratio,
        child: LayoutBuilder(
          builder: (context, constraints) {
            Offset point(Offset p) => Offset(
              (p.dx / constraints.maxWidth).clamp(0.0, 1.0),
              (p.dy / constraints.maxHeight).clamp(0.0, 1.0),
            );
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: _recognizing
                  ? null
                  : (details) {
                      _selectionStart = point(details.localPosition);
                    },
              onPanUpdate: _recognizing
                  ? null
                  : (details) {
                      final start = _selectionStart;
                      if (start == null) return;
                      final rect = Rect.fromPoints(
                        start,
                        point(details.localPosition),
                      );
                      if (rect.width >= .005 && rect.height >= .005) {
                        setState(() {
                          _region = rect;
                          _result = null;
                        });
                      }
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RotatedBox(
                    quarterTurns: _turns,
                    child: RawImage(image: preview, fit: BoxFit.fill),
                  ),
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _OcrRegionPainter(
                        region: _region,
                        lines:
                            _result?.lines.map((l) => l.box).toList() ??
                            const [],
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final capability = _capabilities;
    if (capability == null && _error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (capability?.available != true) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error ??
                (defaultTargetPlatform == TargetPlatform.windows
                    ? tr(
                        '当前设备没有可用的本机文字识别。请在 Windows「设置 → 时间和语言 → 语言和区域」中安装所需语言的光学字符识别组件。章节和资料仍可手动编辑。',
                      )
                    : tr('当前设备没有可用的本机文字识别。章节和资料仍可在其他标签中编辑。')),
          ),
        ),
      );
    }
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: tr('上一页'),
                onPressed: _page > 0 && !_loading && !_recognizing
                    ? () {
                        _page--;
                        unawaited(_loadPage());
                      }
                    : null,
                icon: const CNSystemSymbol(
                  'chevron.left',
                  fallback: CupertinoIcons.chevron_left,
                  size: 16,
                ),
              ),
              Text(
                trf('第 {page} / {total} 页', {
                  'page': _page + 1,
                  'total': widget.session.document.pageCount,
                }),
              ),
              IconButton(
                tooltip: tr('下一页'),
                onPressed:
                    _page + 1 < widget.session.document.pageCount &&
                        !_loading &&
                        !_recognizing
                    ? () {
                        _page++;
                        unawaited(_loadPage());
                      }
                    : null,
                icon: const CNSystemSymbol(
                  'chevron.right',
                  fallback: CupertinoIcons.chevron_right,
                  size: 16,
                ),
              ),
              CNDropdownButton<String>(
                value: _language,
                hint: Text(tr('请选择识别语言')),
                items: [
                  for (final language in capability!.languages)
                    DropdownMenuItem(value: language, child: Text(language)),
                ],
                onChanged: _recognizing
                    ? null
                    : (value) => setState(() {
                        _language = value;
                        _result = null;
                      }),
              ),
              IconButton(
                tooltip: tr('顺时针旋转'),
                icon: const CNSystemSymbol(
                  'rotate.right',
                  fallback: CupertinoIcons.rotate_right,
                  size: 17,
                ),
                onPressed: _recognizing
                    ? null
                    : () => setState(() {
                        _turns = (_turns + 1) % 4;
                        _result = null;
                        _region = const Rect.fromLTWH(0, 0, 1, 1);
                      }),
              ),
              TextButton(
                onPressed: _recognizing
                    ? null
                    : () => setState(() {
                        _region = const Rect.fromLTWH(0, 0, 1, 1);
                        _result = null;
                      }),
                child: Text(tr('选择整页')),
              ),
              FilledButton.icon(
                onPressed:
                    _bytes == null ||
                        _language == null ||
                        _loading ||
                        _recognizing
                    ? null
                    : _recognize,
                icon: const CNSystemSymbol(
                  'doc.text.viewfinder',
                  fallback: CupertinoIcons.viewfinder,
                  size: 16,
                ),
                label: Text(tr('识别选区')),
              ),
              if (_recognizing)
                TextButton(
                  onPressed: () {
                    _generation++;
                    unawaited(_cancelOwned());
                  },
                  child: Text(tr('取消识别')),
                ),
            ],
          ),
        ),
        if (_language == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              defaultTargetPlatform == TargetPlatform.windows
                  ? windowsJapaneseOcrHint
                  : tr('当前系统不支持日语，请明确选择本页的识别语言。'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            tr('拖动框选文字。双页与分半阅读使用当前实际页面的完整预览，按这里的选区识别。'),
            style: const TextStyle(fontSize: 12),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final image = _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _preview == null
                  ? const SizedBox.shrink()
                  : Padding(padding: const EdgeInsets.all(12), child: _image());
              final text = result == null
                  ? Center(child: Text(tr('识别在本机完成，结果不会自动写入章节。')))
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        if (result.text.isEmpty)
                          Text(tr('没有识别到文字。'))
                        else if (result.languages.any(
                          (language) => language.startsWith('ja'),
                        ))
                          JapaneseSelectableText(
                            key: ValueKey('editorial-ocr-text-$_page'),
                            text: result.text,
                            enabled: !_recognizing && !_loading,
                            onLookup: _study,
                            onAddVocabulary: (text) =>
                                _study(text, addOnly: true),
                          )
                        else
                          SelectableText(result.text),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            TextButton.icon(
                              onPressed: result.text.isEmpty
                                  ? null
                                  : () => _copyText(result.text),
                              icon: const CNSystemSymbol(
                                'doc.on.doc',
                                fallback: CupertinoIcons.doc_on_doc,
                                size: 16,
                              ),
                              label: Text(tr('复制文字')),
                            ),
                            TextButton(
                              onPressed: result.text.trim().isEmpty
                                  ? null
                                  : () => widget.onUseText(
                                      result.text.split('\n').first,
                                      _page,
                                    ),
                              child: Text(tr('创建章节')),
                            ),
                            TextButton(
                              onPressed: _recognizing
                                  ? null
                                  : () => _reviewCandidates(result),
                              child: Text(tr('审核章节候选')),
                            ),
                            if (result.languages.any(
                              (language) => language.startsWith('ja'),
                            ))
                              TextButton.icon(
                                onPressed: () => showVocabularyDialog(
                                  context,
                                  store: widget.session.catalog.vocabulary,
                                ),
                                icon: const CNSystemSymbol(
                                  'book',
                                  fallback: CupertinoIcons.book,
                                  size: 16,
                                ),
                                label: Text(tr('生词本')),
                              ),
                          ],
                        ),
                        const Divider(),
                        for (final line in result.lines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: SelectableText(switch (line.confidence) {
                              final confidence? =>
                                '${line.text}  · ${(confidence * 100).round()}%',
                              null => line.text,
                            }, style: Theme.of(context).textTheme.bodySmall),
                          ),
                      ],
                    );
              return constraints.maxWidth >= 700
                  ? Row(
                      children: [
                        Expanded(child: image),
                        const VerticalDivider(width: 1),
                        Expanded(child: text),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(child: image),
                        const Divider(height: 1),
                        Expanded(child: text),
                      ],
                    );
            },
          ),
        ),
      ],
    );
  }
}

class _OcrRegionPainter extends CustomPainter {
  const _OcrRegionPainter({
    required this.region,
    required this.lines,
    required this.color,
  });
  final Rect region;
  final List<List<double>> lines;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    Rect scale(Rect r) => Rect.fromLTWH(
      r.left * size.width,
      r.top * size.height,
      r.width * size.width,
      r.height * size.height,
    );
    canvas.drawRect(
      scale(region),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final box in lines) {
      canvas.drawRect(
        scale(Rect.fromLTWH(box[0], box[1], box[2], box[3])),
        Paint()..color = color.withValues(alpha: .22),
      );
    }
  }

  @override
  bool shouldRepaint(_OcrRegionPainter oldDelegate) =>
      oldDelegate.region != region ||
      oldDelegate.lines != lines ||
      oldDelegate.color != color;
}
