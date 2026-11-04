import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'comic_discovery.dart';
import 'moegirl_publication_link.dart';
import 'series_metadata_panel.dart';
import 'wikipedia_publication.dart';
import 'wikipedia_publication_client.dart';
import 'wikipedia_publication_service.dart';

Future<void> showSeriesPublicationReferenceDialog(
  BuildContext context, {
  required ComicDiscovery model,
  required String seriesId,
}) => showDialog<void>(
  context: context,
  builder: (context) {
    final service = model.wikipedia;
    return AlertDialog(
      title: const Text('出版参考'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('日文原版漫画正篇普通单行本'),
            if (service != null) ...[
              const SizedBox(height: 8),
              _WikipediaPublicationPanel(
                service: service,
                seriesId: seriesId,
                onChanged: model.changed,
              ),
              const Divider(),
              _MoegirlPublicationLink(
                model: model,
                service: service,
                seriesId: seriesId,
              ),
            ],
            if (model.store.metadataRecord(seriesId) != null) ...[
              const Divider(),
              SeriesPublicationReferenceDetails(
                model: model,
                seriesId: seriesId,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  },
);

class _WikipediaPublicationPanel extends StatefulWidget {
  const _WikipediaPublicationPanel({
    required this.service,
    required this.seriesId,
    required this.onChanged,
  });

  final WikipediaPublicationService service;
  final String seriesId;
  final VoidCallback onChanged;

  @override
  State<_WikipediaPublicationPanel> createState() =>
      _WikipediaPublicationPanelState();
}

class _WikipediaPublicationPanelState
    extends State<_WikipediaPublicationPanel> {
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
        widget.onChanged();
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
      widget.onChanged();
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
        widget.onChanged();
      } catch (_) {
        message = '未能解除维基关联。';
      }
    }
    setState(() {
      _dialogOpen = false;
      if (confirmed == true) _message = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reference = widget.service.reference(widget.seriesId);
    final legacy = widget.service.legacyReference(widget.seriesId);
    final count = widget.service.publicationVolumeCount(widget.seriesId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (reference == null)
          TextButton(
            onPressed: _dialogOpen ? null : () => _associate(null),
            child: const Text('关联维基资料…'),
          )
        else ...[
          Text(count == null ? '已保存的维基资料' : '当前来源：中文维基百科'),
          Text(reference.page.title),
          if (count != null) Text('已发行记录：$count 卷'),
          _WikipediaSavedEvidence(reference: reference),
          Wrap(
            spacing: 6,
            children: [
              TextButton(
                onPressed: _dialogOpen
                    ? null
                    : _refresh == null
                    ? _refreshReference
                    : _cancelRefresh,
                child: Text(_refresh == null ? '手动刷新' : '取消刷新'),
              ),
              TextButton(
                onPressed: _dialogOpen || _refresh != null
                    ? null
                    : () => _associate(reference),
                child: const Text('重新确认…'),
              ),
              TextButton(
                onPressed: _dialogOpen ? null : _unlink,
                child: const Text('解除关联…'),
              ),
            ],
          ),
          if (_refresh != null) const LinearProgressIndicator(minHeight: 2),
        ],
        if (_message case final message?)
          Text(
            message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (legacy != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: const Text('历史维基出版资料'),
            children: [
              Text(legacy.page.title),
              _WikipediaSavedEvidence(reference: legacy),
            ],
          ),
      ],
    );
  }
}

class _WikipediaSavedEvidence extends StatelessWidget {
  const _WikipediaSavedEvidence({required this.reference});

  final WikipediaPublicationReference reference;

  @override
  Widget build(BuildContext context) {
    final range = reference.range;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (range != null) ...[
          Text('范围：${range.section.join(' → ')} · ${range.label}'),
          if (!range.isJapaneseOriginal)
            const Text('该范围不用于日版卷数。')
          else if (range.japaneseVolumeCount == null)
            const Text('记录尚不足以确认日版发行卷数。'),
        ] else
          Text(reference.unsupportedReason ?? '暂不支持自动提取。'),
        if (reference.userLabel case final label?) Text('备注：$label'),
        Text('上次成功获取：${_timestamp(reference.fetchedAt.toLocal())}'),
        Text('维基修订：${reference.revision}'),
        TextButton(
          onPressed: () => _openPublicationSource(context, reference.sourceUri),
          child: const Text('查看维基原文'),
        ),
        if (range != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: const Text('逐卷发行记录'),
            children: [
              for (final record in range.records) Text(_recordLabel(record)),
            ],
          ),
      ],
    );
  }
}

class _MoegirlPublicationLink extends StatelessWidget {
  const _MoegirlPublicationLink({
    required this.model,
    required this.service,
    required this.seriesId,
  });

  final ComicDiscovery model;
  final WikipediaPublicationService service;
  final String seriesId;

  Future<void> _edit(BuildContext context, Uri? previous) async {
    final form = GlobalKey<FormState>();
    Uri? entered;
    final link = await showDialog<Uri>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('萌娘百科原文链接'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              initialValue: previous?.toString(),
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: '萌娘百科条目链接'),
              validator: (value) =>
                  parseMoegirlPublicationLink(value ?? '') == null
                  ? '请输入萌娘百科主站的条目链接。'
                  : null,
              onSaved: (value) =>
                  entered = parseMoegirlPublicationLink(value ?? ''),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() != true) return;
              form.currentState!.save();
              Navigator.pop(context, entered);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (!context.mounted || link == null) return;
    service.setMoegirlLink(seriesId, link);
    model.changed();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final link = service.moegirlLink(seriesId);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (link != null) const Text('萌娘百科 · 仅原文'),
          Wrap(
            spacing: 6,
            children: [
              if (link != null)
                TextButton(
                  onPressed: () => _openPublicationSource(context, link),
                  child: const Text('查看萌娘百科原文'),
                ),
              TextButton(
                onPressed: () => _edit(context, link),
                child: Text(link == null ? '添加萌娘百科原文链接…' : '编辑萌娘百科链接…'),
              ),
              if (link != null)
                TextButton(
                  onPressed: () {
                    service.setMoegirlLink(seriesId, null);
                    model.changed();
                  },
                  child: const Text('解除萌娘百科关联'),
                ),
            ],
          ),
        ],
      );
    },
  );
}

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
      await _openPublicationSource(context, uri);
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
                const Text('确认日版普通单行本范围'),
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
                  Text(switch (range.japaneseVolumeCount) {
                    final count? => '预览：$count 卷',
                    null => '预览：记录尚不足以确认日版发行卷数。',
                  }),
                  for (final record in range.records.take(2))
                    Text(
                      _recordLabel(record),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  TextField(
                    controller: _userLabel,
                    maxLength: 24,
                    decoration: const InputDecoration(labelText: '备注（可选）'),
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

Future<void> _openPublicationSource(BuildContext context, Uri uri) async {
  try {
    if (await openSeriesMetadataLink(uri)) return;
  } on MissingPluginException {
    // The link can still be opened manually on platforms without the bridge.
  } on PlatformException {
    // Keep the original link accessible if the opener rejects it.
  }
  await Clipboard.setData(ClipboardData(text: uri.toString()));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(const SnackBar(content: Text('已复制原文链接。')));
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
