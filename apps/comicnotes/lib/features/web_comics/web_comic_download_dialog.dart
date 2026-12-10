import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';

import 'web_comic_download.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final _volumeLabel = RegExp(
  r'(?:[0-9０-９一二三四五六七八九十百零]+\s*[卷巻]|\bvol(?:ume)?\.?\s*[0-9]+)', // l10n-ignore
  caseSensitive: false,
);

Future<void> chooseWebDownload(
  BuildContext context, {
  String? initialGroup,
  required String series,
  required List<WebDownloadChapter> chapters,
  required OpenDownloadChapter open,
  required ImportWebComic importFile,
}) async {
  if (chapters.isEmpty) {
    cnShowNotice(context, CNNotice(title: tr('当前目录没有可下载的章节。')));
    return;
  }
  final groups = <String, List<WebDownloadChapter>>{};
  for (final c in chapters) {
    (groups[c.group] ??= []).add(c);
  }
  final groupNames = groups.keys.toList();
  var group = groups.containsKey(initialGroup)
      ? initialGroup!
      : groupNames.first;
  var first = 0, last = 0;
  final selected = await showDialog<List<WebDownloadChapter>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final rows = groups[group]!;
        final count = (last - first).abs() + 1;
        Widget choice(
          String label,
          int count,
          int value,
          String Function(int) title,
          ValueChanged<int> select,
        ) => InkWell(
          key: ValueKey(label),
          onTap: () async {
            final result = await showDialog<int>(
              context: context,
              builder: (_) => WebChapterChoices(
                label: label,
                count: count,
                selected: value,
                title: title,
              ),
            );
            if (result != null && context.mounted) update(() => select(result));
          },
          child: InputDecorator(
            decoration: InputDecoration(labelText: label),
            child: Row(
              children: [
                Expanded(
                  child: Text(title(value), overflow: TextOverflow.ellipsis),
                ),
                const Icon(CupertinoIcons.chevron_up_chevron_down, size: 14),
              ],
            ),
          ),
        );
        Widget endpoint(String label, int value, ValueChanged<int> select) =>
            choice(label, rows.length, value, (i) => rows[i].title, select);
        return CNDialog(
          title: Text(tr('下载章节或整卷')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (groups.length > 1 || group.isNotEmpty)
                    choice(
                      tr('目录分组'),
                      groupNames.length,
                      groupNames.indexOf(group),
                      (i) => groupNames[i].isEmpty ? tr('未分组') : groupNames[i],
                      (i) {
                        group = groupNames[i];
                        first = last = 0;
                      },
                    ),
                  endpoint(tr('起始章节'), first, (v) {
                    if (first == last) last = v;
                    first = v;
                  }),
                  endpoint(tr('结束章节'), last, (v) => last = v),
                  if (rows.length > 1)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => update(() {
                          first = 0;
                          last = rows.length - 1;
                        }),
                        child: Text(
                          _volumeLabel.hasMatch(group)
                              ? trf('选择整卷（{rowsLength} 章）', {
                                  'rowsLength': rows.length,
                                })
                              : group.isEmpty
                              ? trf('选择全部 {rowsLength} 章', {
                                  'rowsLength': rows.length,
                                })
                              : trf('选择整组 {rowsLength} 章', {
                                  'rowsLength': rows.length,
                                }),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, [
                for (var i = 0; i < count; i++)
                  rows[first + (first <= last ? i : -i)],
              ]),
              child: Text(
                count == 1 && _volumeLabel.hasMatch(rows[first].title)
                    ? tr('下载本卷')
                    : trf('下载 {count} 章', {'count': count}),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (selected == null || !context.mounted) return;
  final wholeGroup =
      _volumeLabel.hasMatch(group) && selected.length == groups[group]!.length;
  final label = selected.length == 1
      ? selected.first.title
      : wholeGroup
      ? group
      : trf('{group}{title} 至 {title2}', {
          'group': group.isEmpty ? '' : '$group · ',
          'title': selected.first.title,
          'title2': selected.last.title,
        });
  await showWebDownload(
    context,
    series: series,
    title: label,
    chapters: selected,
    open: open,
    importFile: importFile,
  );
}

class WebChapterChoices extends StatefulWidget {
  const WebChapterChoices({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.title,
  });
  final String label;
  final int count, selected;
  final String Function(int) title;
  @override
  State<WebChapterChoices> createState() => _WebChapterChoicesState();
}

class _WebChapterChoicesState extends State<WebChapterChoices> {
  static const _extent = 52.0;
  late final _scroll = ScrollController(
    initialScrollOffset: widget.selected * _extent,
  );
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(widget.label),
    content: SizedBox(
      width: 420,
      height: (widget.count * _extent).clamp(_extent, 390.0),
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          controller: _scroll,
          itemExtent: _extent,
          itemCount: widget.count,
          itemBuilder: (context, i) => ListTile(
            title: Text(
              widget.title(i),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            selected: i == widget.selected,
            trailing: i == widget.selected
                ? const Icon(CupertinoIcons.check_mark)
                : null,
            onTap: () => Navigator.pop(context, i),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
    ],
  );
}

Future<void> showWebDownload(
  BuildContext context, {
  required String series,
  required String title,
  required List<WebDownloadChapter> chapters,
  required OpenDownloadChapter open,
  required ImportWebComic importFile,
  bool closeDocuments = true,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DownloadProgress(
      series: series,
      title: title,
      chapters: chapters,
      open: open,
      importFile: importFile,
      closeDocuments: closeDocuments,
    ),
  );
  if (saved == true && context.mounted) {
    cnShowNotice(
      context,
      CNNotice(
        title: trf('已下载到本机书库 · {title}', {'title': title}),
        detail: trf('在「漫画」中按作品名《{series}》查找。', {'series': series}),
        kind: CNNoticeKind.success,
      ),
    );
  }
}

class _DownloadProgress extends StatefulWidget {
  const _DownloadProgress({
    required this.series,
    required this.title,
    required this.chapters,
    required this.open,
    required this.importFile,
    required this.closeDocuments,
  });
  final String series, title;
  final List<WebDownloadChapter> chapters;
  final OpenDownloadChapter open;
  final ImportWebComic importFile;
  final bool closeDocuments;
  @override
  State<_DownloadProgress> createState() => _DownloadProgressState();
}

class _DownloadProgressState extends State<_DownloadProgress> {
  final _cancel = CancellationController();
  String _stage = '', _error = '';
  int _done = 0, _total = 0;
  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    try {
      await downloadWebComic(
        series: widget.series,
        title: widget.title,
        chapters: widget.chapters,
        open: widget.open,
        importFile: widget.importFile,
        token: _cancel.token,
        closeDocuments: widget.closeDocuments,
        onProgress: (stage, done, total) {
          if (mounted) {
            setState(() {
              _stage = stage;
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      if (_cancel.token.isCancelled) {
        Navigator.pop(context, false);
        return;
      }
      setState(
        () => _error = switch (e) {
          FormatException() => e.message,
          ComicDocumentException() => e.message,
          _ => tr('下载未完成，请检查网络和剩余空间后重试。'),
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _error.isNotEmpty,
    child: CNDialog(
      title: Text(_error.isEmpty ? tr('下载到本机书库') : tr('下载未完成')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.series),
            Text(_stage),
            if (_error.isEmpty) ...[
              const SizedBox(height: 12),
              if (_total > 0) ...[
                CNProgressBar(value: _done / _total, semanticLabel: tr('下载进度')),
                Text(
                  trf('{_done} / {_total} 页', {
                    '_done': _done,
                    '_total': _total,
                  }),
                ),
              ] else
                Text(tr('正在获取页数…')),
            ] else
              Text(_error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _error.isNotEmpty
              ? () => Navigator.pop(context, false)
              : _cancel.token.isCancelled
              ? null
              : () => setState(_cancel.cancel),
          child: Text(
            _error.isNotEmpty
                ? '关闭'
                : _cancel.token.isCancelled
                ? '正在取消…'
                : tr('取消下载'),
          ),
        ),
      ],
    ),
  );
}
