import 'dart:async';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chapter_text_parser.dart';

typedef PastedChapter = ({String title, int filePage});
typedef ChapterPasteResult = ({List<PastedChapter> chapters, bool save});

Future<ChapterPasteResult?> showChapterPasteDialog(
  BuildContext context, {
  required ComicDocument document,
  required bool canReadImages,
  int quarterTurns = 0,
}) => showDialog<ChapterPasteResult>(
  context: context,
  builder: (_) => _ChapterPasteDialog(
    document: document,
    canReadImages: canReadImages,
    quarterTurns: quarterTurns,
  ),
);

class _ChapterPasteDialog extends StatefulWidget {
  const _ChapterPasteDialog({
    required this.document,
    required this.canReadImages,
    required this.quarterTurns,
  });

  final ComicDocument document;
  final bool canReadImages;
  final int quarterTurns;

  @override
  State<_ChapterPasteDialog> createState() => _ChapterPasteDialogState();
}

class _ChapterPasteDialogState extends State<_ChapterPasteDialog> {
  final _offsetText = TextEditingController(text: '0');
  final _entered = <int, int?>{};
  List<ChapterTextEntry> _entries = const [];
  var _textVersion = 0;
  int _selected = 0;

  int? get _offset => int.tryParse(_offsetText.text.trim());
  int get _pageCount => widget.document.pageCount;

  int? _pageFor(int index) {
    final entry = _entries[index];
    final offset = _offset;
    return entry.printedPage == null
        ? _entered[index]
        : offset == null
        ? null
        : entry.filePage(offset);
  }

  bool _validPage(int? page) => page != null && page >= 1 && page <= _pageCount;

  List<PastedChapter>? _chapters() {
    if (_entries.isEmpty || _entries.length > maximumEditorialChapters) {
      return null;
    }
    final chapters = <PastedChapter>[];
    for (final (index, entry) in _entries.indexed) {
      final page = _pageFor(index);
      if (!_validPage(page) ||
          entry.title.length > 4096 ||
          entry.title.contains('\u0000')) {
        return null;
      }
      chapters.add((title: entry.title, filePage: page!));
    }
    return chapters;
  }

  void _editText(String value) {
    setState(() {
      final next = parseChapterText(value);
      _entered.removeWhere(
        (index, _) =>
            index >= next.length ||
            _entries[index].title != next[index].title ||
            next[index].printedPage != null,
      );
      _entries = next;
      _textVersion++;
      if (_selected >= next.length) _selected = 0;
    });
  }

  void _stepOffset(int delta) {
    setState(() {
      _offsetText.text = ((_offset ?? 0) + delta).toString();
    });
  }

  @override
  void dispose() {
    _offsetText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chapters = _chapters();
    final viewport = MediaQuery.sizeOf(context);
    final previewHeight = (viewport.height * .34).clamp(156.0, 290.0);
    return CNDialog(
      title: Text(tr('粘贴章节目录')),
      maxWidth: 760,
      content: SizedBox(
        width: 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            TextField(
              key: const ValueKey('chapter-paste-text'),
              autofocus: true,
              minLines: 3,
              maxLines: 5,
              maxLength: 131072,
              onChanged: _editText,
              decoration: InputDecoration(
                labelText: tr('目录文本（每行一章）'),
                hintText: tr('第1话 标题 5\n第2话 另一章 … 23'),
                counterText: '',
                border: const OutlineInputBorder(),
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(tr('印刷页 ＋ 偏移量 ＝ 文件页')),
                IconButton(
                  tooltip: tr('减少偏移量'),
                  onPressed: () => _stepOffset(-1),
                  icon: const Icon(Icons.remove),
                ),
                SizedBox(
                  width: 80,
                  child: TextField(
                    key: const ValueKey('chapter-paste-offset'),
                    controller: _offsetText,
                    textAlign: TextAlign.center,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+-]')),
                      LengthLimitingTextInputFormatter(9),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: tr('偏移量'),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('增加偏移量'),
                  onPressed: () => _stepOffset(1),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            if (_entries.isNotEmpty) ...[
              if (viewport.width < 608)
                Column(
                  spacing: 8,
                  children: [
                    SizedBox(height: 160, child: _preview()),
                    SizedBox(height: previewHeight, child: _rows()),
                  ],
                )
              else
                SizedBox(
                  height: previewHeight,
                  child: Row(
                    spacing: 12,
                    children: [
                      Expanded(child: _rows()),
                      SizedBox(width: 200, child: _preview()),
                    ],
                  ),
                ),
              Text(
                _entries.length > maximumEditorialChapters
                    ? trf('一次最多添加 {max} 个章节。', {
                        'max': maximumEditorialChapters,
                      })
                    : chapters == null
                    ? trf('请为待填章节指定文件页，并检查页码是否在 1–{count} 内。', {
                        'count': _pageCount,
                      })
                    : trf('已确认 {count} 个起始页，可加入草稿后继续修改。', {
                        'count': chapters.length,
                      }),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        OutlinedButton(
          onPressed: chapters == null
              ? null
              : () => Navigator.pop(context, (chapters: chapters, save: false)),
          child: Text(tr('加入草稿')),
        ),
        FilledButton(
          onPressed: chapters == null
              ? null
              : () => Navigator.pop(context, (chapters: chapters, save: true)),
          child: Text(tr('加入并保存')),
        ),
      ],
    );
  }

  Widget _rows() => ListView.builder(
    primary: false,
    itemCount: _entries.length,
    itemBuilder: (context, index) {
      final chapter = _entries[index];
      final printed = chapter.printedPage;
      final page = _pageFor(index);
      final valid = _validPage(page);
      return ListTile(
        key: ValueKey('chapter-paste-row-$_textVersion-$index'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        dense: true,
        selected: index == _selected,
        onTap: () => setState(() => _selected = index),
        title: Text(
          chapter.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(switch ((printed, page, valid)) {
          (null, null, _) => tr('待填文件页'),
          (null, final page?, true) => trf('文件第 {page} 页', {'page': page}),
          (final printed?, final page?, true) => trf(
            '印刷第 {printed} 页 → 文件第 {page} 页',
            {'printed': printed, 'page': page},
          ),
          (_, null, _) => tr('请输入偏移量'),
          (_, final page?, false) => trf('文件第 {page} 页超出范围', {'page': page}),
        }),
        trailing: printed != null
            ? null
            : SizedBox(
                width: 88,
                child: TextFormField(
                  key: ValueKey('chapter-paste-file-page-$index'),
                  initialValue: _entered[index]?.toString(),
                  decoration: InputDecoration(
                    labelText: tr('文件页'),
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onTap: () => setState(() => _selected = index),
                  onChanged: (value) => setState(() {
                    _entered[index] = int.tryParse(value);
                    _selected = index;
                  }),
                ),
              ),
      );
    },
  );

  Widget _preview() {
    final page = _pageFor(_selected);
    return _PastedChapterPreview(
      document: widget.document,
      page: widget.canReadImages && _validPage(page) ? page : null,
      canReadImages: widget.canReadImages,
      quarterTurns: widget.quarterTurns,
    );
  }
}

class _PastedChapterPreview extends StatefulWidget {
  const _PastedChapterPreview({
    required this.document,
    required this.page,
    required this.canReadImages,
    required this.quarterTurns,
  });

  final ComicDocument document;
  final int? page;
  final bool canReadImages;
  final int quarterTurns;

  @override
  State<_PastedChapterPreview> createState() => _PastedChapterPreviewState();
}

class _PastedChapterPreviewState extends State<_PastedChapterPreview> {
  Timer? _loadTimer;
  Future<Uint8List?>? _bytes;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  @override
  void didUpdateWidget(covariant _PastedChapterPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page ||
        oldWidget.document != widget.document) {
      _loadPage();
    }
  }

  void _loadPage() {
    _loadTimer?.cancel();
    _bytes = null;
    final page = widget.page;
    if (page == null) return;
    _loadTimer = Timer(const Duration(milliseconds: 100), () {
      setState(() {
        _bytes = Future<Uint8List?>.sync(
          () => widget.document.readPage(page - 1),
        ).onError((_, _) => null);
      });
    });
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: CNPalette.of(context).surfaceElevated,
        borderRadius: CNRadius.card,
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 6,
          children: [
            if (page != null) Text(trf('原页预览 · 文件第 {page} 页', {'page': page})),
            Expanded(
              child: FutureBuilder<Uint8List?>(
                key: ValueKey(page),
                future: _bytes,
                builder: (context, snapshot) => switch (snapshot) {
                  AsyncSnapshot(:final data?) => RotatedBox(
                    quarterTurns: widget.quarterTurns,
                    child: Image.memory(
                      data,
                      key: ValueKey('chapter-paste-preview-page-$page'),
                      fit: BoxFit.contain,
                      cacheHeight: 560,
                      errorBuilder: (_, _, _) =>
                          Center(child: Text(tr('暂时无法预览该页'))),
                    ),
                  ),
                  AsyncSnapshot(connectionState: ConnectionState.done) =>
                    Center(child: Text(tr('暂时无法预览该页'))),
                  _ => Center(
                    child: Text(
                      !widget.canReadImages
                          ? tr('打开原文件后可预览')
                          : page == null
                          ? tr('选择有有效页码的章节预览')
                          : tr('正在读取原页…'),
                    ),
                  ),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
