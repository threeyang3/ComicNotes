import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'series_metadata_panel.dart';
import 'wikipedia_publication.dart';
import 'wikipedia_publication_client.dart';
import 'wikipedia_publication_service.dart';

class WikipediaPublicationPanel extends StatefulWidget {
  const WikipediaPublicationPanel({
    super.key,
    required this.service,
    required this.seriesId,
  });

  final WikipediaPublicationService service;
  final String seriesId;

  @override
  State<WikipediaPublicationPanel> createState() =>
      _WikipediaPublicationPanelState();
}

class _WikipediaPublicationPanelState extends State<WikipediaPublicationPanel> {
  CancellationController? _refresh;
  bool _dialogOpen = false;
  String? _message;

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _associate(WikipediaPublicationReference? previous) async {
    if (_dialogOpen || _refresh != null) return;
    setState(() => _dialogOpen = true);
    final selection = await showDialog<_Selection>(
      context: context,
      builder: (_) => _WikipediaAssociationDialog(
        service: widget.service,
        previous: previous,
      ),
    );
    if (!mounted) return;
    String? message;
    if (selection != null) {
      try {
        widget.service.save(
          widget.seriesId,
          selection.preview,
          range: selection.range,
          userLabel: selection.userLabel,
        );
      } catch (error) {
        message = _failureMessage(error, '维基出版参考未能保存。');
      }
    }
    setState(() {
      _dialogOpen = false;
      if (selection != null) _message = message;
    });
  }

  Future<void> _refreshReference() async {
    if (_refresh != null || _dialogOpen) return;
    final request = CancellationController();
    setState(() {
      _refresh = request;
      _message = null;
    });
    String? message;
    try {
      await widget.service.refresh(
        widget.seriesId,
        cancellation: request.token,
      );
    } catch (error) {
      message = _failureMessage(error, '刷新失败，已保留上次结果。');
    }
    if (!mounted || _refresh != request) return;
    setState(() {
      _refresh = null;
      _message = message;
    });
  }

  void _cancelRefresh() {
    _refresh?.cancel();
    setState(() => _refresh = null);
  }

  Future<void> _unlink() async {
    if (_dialogOpen) return;
    setState(() => _dialogOpen = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解除维基关联？'),
        content: const Text('将移除这部作品的维基条目和已保存的出版参考。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('解除关联'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    String? message;
    if (confirmed == true) {
      _refresh?.cancel();
      _refresh = null;
      try {
        widget.service.remove(widget.seriesId);
      } catch (_) {
        message = '未能解除维基关联。';
      }
    }
    setState(() {
      _dialogOpen = false;
      if (confirmed == true) _message = message;
    });
  }

  Future<void> _openSource(Uri uri) async {
    try {
      await _openWikipediaSource(context, uri);
    } catch (_) {
      if (mounted) setState(() => _message = '无法打开维基原文链接。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final reference = widget.service.reference(widget.seriesId);
    final range = reference?.range;
    final scheduled = [
      if (range != null)
        for (final record in range.records)
          if (record.status == WikipediaVolumeStatus.scheduled) record.volume,
    ];
    final palette = CNPalette.of(context);
    final secondary = TextStyle(fontSize: 12, color: palette.textSecondary);
    final linkStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final scope = range?.headers.take(range.headers.length - 1).join('／');
    final summary = switch (range?.highestReleasedVolume) {
      final highest? => '发行记录至第 $highest 卷（${range!.releasedCount} 个卷号）',
      null when reference == null => '维基出版参考',
      null when range == null => '暂不支持自动提取',
      null => '暂无发行记录',
    };
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.only(top: 5),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.separator)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: reference == null
                    ? Text(summary, style: secondary)
                    : Tooltip(
                        message:
                            '上次成功获取：${_timestamp(reference.fetchedAt.toLocal())}',
                        child: Text(
                          summary,
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
              ),
              if (reference == null)
                TextButton(
                  style: linkStyle,
                  onPressed: _dialogOpen ? null : () => _associate(null),
                  child: const Text('关联维基资料…'),
                )
              else ...[
                TextButton.icon(
                  style: linkStyle,
                  onPressed: () => _openSource(reference.sourceUri),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.open_in_new_rounded, size: 13),
                  label: const Text('维基百科'),
                ),
                PopupMenuButton<_WikipediaAction>(
                  tooltip: '维基资料操作',
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 19,
                    color: palette.textSecondary,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  enabled: !_dialogOpen,
                  onSelected: (action) {
                    switch (action) {
                      case _WikipediaAction.refresh:
                        if (_refresh == null) {
                          _refreshReference();
                        } else {
                          _cancelRefresh();
                        }
                      case _WikipediaAction.reconfirm:
                        _associate(reference);
                      case _WikipediaAction.unlink:
                        _unlink();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _WikipediaAction.refresh,
                      child: Text(_refresh == null ? '手动刷新' : '取消刷新'),
                    ),
                    PopupMenuItem(
                      value: _WikipediaAction.reconfirm,
                      enabled: _refresh == null,
                      child: const Text('重新确认…'),
                    ),
                    const PopupMenuItem(
                      value: _WikipediaAction.unlink,
                      child: Text('解除关联…'),
                    ),
                  ],
                ),
              ],
            ],
          ),
          if (scope != null || scheduled.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Wrap(
                spacing: 10,
                runSpacing: 3,
                children: [
                  if (scope case final label? when label.isNotEmpty)
                    Text(label, style: secondary),
                  if (reference?.userLabel case final label?)
                    Text('自定：$label', style: secondary),
                  if (scheduled.isNotEmpty)
                    Text(
                      scheduled.length == 1
                          ? '第 ${scheduled.single} 卷预定，待核对'
                          : '${scheduled.length} 个预定卷号待核对',
                      style: secondary,
                    ),
                ],
              ),
            ),
          if (_refresh != null) const LinearProgressIndicator(minHeight: 2),
          if (_message case final message?)
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}

enum _WikipediaAction { refresh, reconfirm, unlink }

typedef _Selection = ({
  WikipediaPublicationPreview preview,
  WikipediaPublicationRange? range,
  String userLabel,
});

class _WikipediaAssociationDialog extends StatefulWidget {
  const _WikipediaAssociationDialog({required this.service, this.previous});

  final WikipediaPublicationService service;
  final WikipediaPublicationReference? previous;

  @override
  State<_WikipediaAssociationDialog> createState() =>
      _WikipediaAssociationDialogState();
}

class _WikipediaAssociationDialogState
    extends State<_WikipediaAssociationDialog> {
  late final _link = TextEditingController(
    text: widget.previous?.page.uri.toString(),
  );
  final _userLabel = TextEditingController();
  CancellationController? _request;
  WikipediaPublicationPreview? _preview;
  WikipediaPublicationRange? _range;
  String? _error;
  Uri? _original;

  @override
  void dispose() {
    _request?.cancel();
    _link.dispose();
    _userLabel.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final link = _link.text.trim();
    if (link.isEmpty || _request != null) return;
    final request = CancellationController();
    setState(() {
      _request = request;
      _preview = null;
      _range = null;
      _error = null;
      _original = null;
      _userLabel.clear();
    });
    WikipediaPublicationPreview? preview;
    String? error;
    Uri? original;
    try {
      final previous = widget.previous;
      preview = previous != null && link == previous.page.uri.toString()
          ? await widget.service.reconfirm(
              previous,
              cancellation: request.token,
            )
          : await widget.service.preview(
              link,
              previous: previous,
              cancellation: request.token,
            );
    } catch (failure) {
      error = _failureMessage(failure, '无法获取维基条目，请稍后重试。');
      try {
        original = WikipediaPublicationClient.articleUri(link);
      } on WikipediaPublicationException {
        // Only validated article links can be opened manually.
      }
    }
    if (!mounted || _request != request) return;
    setState(() {
      _request = null;
      _preview = preview;
      _error = error;
      _original = original;
    });
  }

  Future<void> _openOriginal(Uri uri) async {
    try {
      await _openWikipediaSource(context, uri);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开维基原文链接。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final previous = widget.previous;
    final ranges =
        preview?.result.ranges ?? const <WikipediaPublicationRange>[];
    final keepPrevious =
        preview != null && ranges.isEmpty && previous?.range != null;
    final range = _range;
    return AlertDialog(
      title: Text(previous == null ? '关联维基资料' : '重新确认维基资料'),
      scrollable: true,
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _link,
              autofocus: previous == null,
              readOnly: _request != null,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: '中文维基百科条目链接'),
              onSubmitted: (_) => _fetch(),
              onChanged: (_) => setState(() {
                _preview = null;
                _range = null;
                _error = null;
                _original = null;
              }),
            ),
            if (previous != null) const Text('可保留当前条目，也可粘贴新的条目链接。'),
            TextButton(
              onPressed: _request != null || _link.text.trim().isEmpty
                  ? null
                  : _fetch,
              child: const Text('获取条目'),
            ),
            if (_request != null) const LinearProgressIndicator(minHeight: 2),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_original case final original?)
              TextButton(
                onPressed: () => _openOriginal(original),
                child: const Text('维基百科 · 查看原文'),
              ),
            if (preview != null) ...[
              const SizedBox(height: 8),
              Text(
                '维基条目：${preview.page.title}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text('确认这是要关联的漫画。'),
              if (ranges.isEmpty) ...[
                const SizedBox(height: 8),
                const Text('暂不支持自动提取'),
                if (preview.result.reasons.firstOrNull case final reason?)
                  Text(reason),
                Text(keepPrevious ? '已保留上次结果。' : '可以只关联维基原文。'),
              ] else ...[
                const SizedBox(height: 8),
                const Text('选择出版范围'),
                RadioGroup<WikipediaPublicationRange>(
                  groupValue: range,
                  onChanged: (value) => setState(() {
                    _range = value;
                    _userLabel.text =
                        preview.page.pageId == previous?.page.pageId &&
                            value?.key == previous?.range?.key
                        ? previous?.userLabel ?? ''
                        : '';
                  }),
                  child: Column(
                    children: [
                      for (final choice in ranges)
                        RadioListTile<WikipediaPublicationRange>(
                          contentPadding: EdgeInsets.zero,
                          value: choice,
                          title: Text(choice.headers.join(' → ')),
                          subtitle: Text(choice.section.join(' → ')),
                        ),
                    ],
                  ),
                ),
                if (range != null) ...[
                  Text(switch (range.highestReleasedVolume) {
                    final highest? =>
                      '预览：页面发行记录列至第 $highest 卷，记录了 ${range.releasedCount} 个不同卷号。',
                    null => '预览：暂无可计入的页面发行记录。',
                  }),
                  for (final record in range.records.take(2))
                    Text(
                      _recordLabel(record),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  TextField(
                    controller: _userLabel,
                    maxLength: 24,
                    decoration: const InputDecoration(
                      labelText: '自定显示标签（可选）',
                      hintText: '例如：台版',
                      helperText: '此标签由你填写，原表头单独保留。',
                    ),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed:
              preview == null ||
                  keepPrevious ||
                  (range == null && ranges.isNotEmpty)
              ? null
              : () => Navigator.pop(context, (
                  preview: preview,
                  range: range,
                  userLabel: _userLabel.text,
                )),
          child: Text(preview != null && ranges.isEmpty ? '仅保存原文关联' : '确认并保存'),
        ),
      ],
    );
  }
}

String _failureMessage(Object error, String fallback) =>
    error is WikipediaPublicationException ? error.message : fallback;

Future<void> _openWikipediaSource(BuildContext context, Uri uri) async {
  try {
    if (await openSeriesMetadataLink(uri)) return;
  } on MissingPluginException {
    // The link can still be opened manually on platforms without the bridge.
  }
  await Clipboard.setData(ClipboardData(text: uri.toString()));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(const SnackBar(content: Text('已复制维基原文链接。')));
}

String _recordLabel(WikipediaVolumeRecord record) {
  final status = switch (record.status) {
    WikipediaVolumeStatus.released => '页面发行记录',
    WikipediaVolumeStatus.scheduled => '预定，待核对',
    WikipediaVolumeStatus.unknown => '未记录或待核对',
  };
  return '第 ${record.volume} 卷 · ${record.date == null ? '' : '${record.date} · '}$status';
}

String _timestamp(DateTime time) =>
    time.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
