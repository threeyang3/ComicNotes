import 'package:comicnotes_design/comicnotes_design.dart';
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
    final palette = CNPalette.of(context);
    final type = Theme.of(context).textTheme;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: CNSpace.lg,
        vertical: CNSpace.md,
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        CNSpace.lg,
        CNSpace.lg,
        CNSpace.lg,
        CNSpace.sm,
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('出版参考'),
          const SizedBox(height: CNSpace.xxs),
          Text(
            '日文原版漫画正篇普通单行本',
            style: type.bodyMedium?.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
      scrollable: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: CNSpace.lg),
      content: SizedBox(
        width: 410,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (service != null)
              _PublicationSourcePanel(
                service: service,
                seriesId: seriesId,
                onChanged: model.changed,
              ),
            ListenableBuilder(
              listenable: model,
              builder: (context, _) {
                final hasBangumi = model.store.metadataRecord(seriesId) != null;
                final hasMoegirl =
                    service != null &&
                    (service.reference(seriesId)?.page.source !=
                            PublicationSource.moegirl ||
                        service.moegirlLink(seriesId) != null);
                if (!hasBangumi && !hasMoegirl) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: CNSpace.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '补充资料',
                        style: type.labelLarge?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                      if (hasMoegirl)
                        _MoegirlPublicationLink(
                          model: model,
                          service: service,
                          seriesId: seriesId,
                        ),
                      if (hasBangumi)
                        Padding(
                          padding: EdgeInsets.only(
                            top: hasMoegirl ? CNSpace.xxs : CNSpace.xs,
                          ),
                          child: SeriesPublicationReferenceDetails(
                            model: model,
                            seriesId: seriesId,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        CNSpace.lg,
        CNSpace.xxs,
        CNSpace.lg,
        CNSpace.sm,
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

class _PublicationSourcePanel extends StatefulWidget {
  const _PublicationSourcePanel({
    required this.service,
    required this.seriesId,
    required this.onChanged,
  });

  final WikipediaPublicationService service;
  final String seriesId;
  final VoidCallback onChanged;

  @override
  State<_PublicationSourcePanel> createState() =>
      _PublicationSourcePanelState();
}

class _PublicationSourcePanelState extends State<_PublicationSourcePanel> {
  CancellationController? _refresh;
  bool _dialogOpen = false;
  String? _message;

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _associate(
    WikipediaPublicationReference? previous, {
    bool chooseSource = false,
  }) async {
    if (_dialogOpen) return;
    _refresh?.cancel();
    setState(() {
      _refresh = null;
      _dialogOpen = true;
    });
    final selection = await showDialog<_Selection>(
      context: context,
      builder: (_) => _PublicationAssociationDialog(
        service: widget.service,
        previous: previous,
        chooseSource: chooseSource || previous == null,
        moegirlLink: widget.service.moegirlLink(widget.seriesId),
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
        message = _failureMessage(error, '出版参考未能保存。');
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
    if (message == null) widget.onChanged();
    setState(() {
      _refresh = null;
      _message = message;
    });
  }

  void _cancelRefresh() {
    _refresh?.cancel();
    setState(() => _refresh = null);
  }

  Future<void> _reviewCorrection(
    WikipediaPublicationReference current,
    WikipediaPublicationReference candidate,
  ) async {
    if (_dialogOpen || _refresh != null) return;
    setState(() => _dialogOpen = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('核对刷新差异'),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (current.revision == candidate.revision)
                const Text('正文修订相同，逐卷发行记录有变化。'),
              for (final (label, reference) in [
                ('当前', current),
                ('新结果', candidate),
              ])
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text('$label：${_volumeLabel(reference)}'),
                  subtitle: Text('正文修订：${reference.revision}'),
                  children: [
                    for (final record in reference.range?.records ?? const [])
                      Text(_recordLabel(record)),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留原值'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('采用新结果'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    String? message;
    try {
      if (confirmed == true) {
        widget.service.acceptCorrection(widget.seriesId, candidate);
        widget.onChanged();
      } else if (confirmed == false) {
        widget.service.discardCorrection(widget.seriesId, candidate);
      }
    } catch (error) {
      message = _failureMessage(error, '无法采用待确认的结果。');
    }
    setState(() {
      _dialogOpen = false;
      _message = message;
    });
  }

  Future<void> _unlink() async {
    if (_dialogOpen) return;
    setState(() => _dialogOpen = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解除出版关联？'),
        content: const Text('将移除这部作品当前的出版来源和已保存的出版参考。'),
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
        message = '未能解除出版关联。';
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
    final correction = widget.service.pendingCorrection(widget.seriesId);
    final count = widget.service.publicationVolumeCount(widget.seriesId);
    final palette = CNPalette.of(context);
    final type = Theme.of(context).textTheme;
    final refresh = _refresh == null ? _refreshReference : _cancelRefresh;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: palette.surfaceElevated,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: palette.separator),
            borderRadius: CNRadius.control,
          ),
          child: Padding(
            padding: const EdgeInsets.all(CNSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reference == null)
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: CNSpace.sm,
                      runSpacing: CNSpace.xs,
                      children: [
                        Text('尚未关联出版来源', style: type.titleMedium),
                        FilledButton.icon(
                          onPressed: _dialogOpen
                              ? null
                              : () => _associate(null),
                          icon: const Icon(Icons.add_link_rounded, size: 17),
                          label: const Text('关联出版来源…'),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Text(
                    '当前来源：${reference.page.source.label}',
                    style: type.labelLarge?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: CNSpace.xxs),
                  Text(reference.page.title, style: type.titleMedium),
                  if (reference.serialization case final evidence?) ...[
                    Text('来源连载状态：${evidence.label}'),
                    Text(
                      '依据：${evidence.field} · ${evidence.value}',
                      style: type.bodySmall?.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                  if (count != null) Text('已发行记录：$count 卷'),
                  const SizedBox(height: CNSpace.xs),
                  Wrap(
                    spacing: CNSpace.xxs,
                    runSpacing: CNSpace.xxs,
                    children: [
                      FilledButton(
                        onPressed: _dialogOpen ? null : refresh,
                        child: Text(_refresh == null ? '手动刷新' : '取消刷新'),
                      ),
                      TextButton(
                        onPressed: _dialogOpen || _refresh != null
                            ? null
                            : () => _associate(reference),
                        child: const Text('重新确认…'),
                      ),
                      TextButton(
                        onPressed: _dialogOpen
                            ? null
                            : () => _associate(reference, chooseSource: true),
                        child: const Text('改选来源…'),
                      ),
                      TextButton(
                        onPressed: _dialogOpen ? null : _unlink,
                        child: const Text('解除关联…'),
                      ),
                    ],
                  ),
                  if (_refresh != null) ...[
                    const SizedBox(height: CNSpace.xs),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                  if (correction != null)
                    TextButton(
                      onPressed: _dialogOpen || _refresh != null
                          ? null
                          : () => _reviewCorrection(reference, correction),
                      child: Text(
                        '核对待确认差异：${_volumeLabel(reference)} → ${_volumeLabel(correction)}',
                      ),
                    ),
                  const SizedBox(height: CNSpace.xs),
                  _SavedPublicationEvidence(reference: reference),
                ],
              ],
            ),
          ),
        ),
        if (_message case final message?)
          Padding(
            padding: const EdgeInsets.only(top: CNSpace.xs),
            child: Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (legacy != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: const Text('历史出版资料'),
            children: [
              Text(legacy.page.title),
              _SavedPublicationEvidence(reference: legacy),
            ],
          ),
      ],
    );
  }
}

class _SavedPublicationEvidence extends StatelessWidget {
  const _SavedPublicationEvidence({required this.reference});

  final WikipediaPublicationReference reference;

  @override
  Widget build(BuildContext context) {
    final range = reference.range;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (range != null) ...[
          Text('范围：${range.section.join(' → ')} · ${range.label}'),
          if (range.japanesePublisher case final publisher?)
            Text('日文原作出版社：$publisher'),
          if (!range.isJapaneseOriginal)
            const Text('该范围不用于日版卷数。')
          else if (range.japaneseVolumeCount == null)
            const Text('记录尚不足以确认日版发行卷数。'),
        ] else
          Text(reference.unsupportedReason ?? '暂不支持自动提取。'),
        if (reference.userLabel case final label?) Text('备注：$label'),
        Text('上次成功获取：${_timestamp(reference.fetchedAt.toLocal())}'),
        if (reference.adoptedAt case final adopted?
            when adopted != reference.fetchedAt)
          Text('采纳时间：${_timestamp(adopted.toLocal())}'),
        Text('正文修订：${reference.revision}'),
        TextButton(
          onPressed: () => _openPublicationSource(context, reference.sourceUri),
          child: Text('查看${_shortSourceName(reference.page.source)}原文'),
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
                  ? '请输入萌娘百科的官方条目链接。'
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
  Widget build(BuildContext context) {
    final link = service.moegirlLink(seriesId);
    final moegirlSelected =
        service.reference(seriesId)?.page.source == PublicationSource.moegirl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (link != null)
          Padding(
            padding: const EdgeInsets.only(top: CNSpace.xs),
            child: Text(moegirlSelected ? '萌娘百科补充链接 · 仅原文' : '萌娘百科 · 仅原文'),
          ),
        Wrap(
          spacing: CNSpace.xxs,
          children: [
            if (link != null)
              TextButton(
                onPressed: () => _openPublicationSource(context, link),
                child: Text(moegirlSelected ? '查看补充链接' : '查看萌娘百科原文'),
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
  }
}

typedef _Selection = ({
  WikipediaPublicationPreview preview,
  WikipediaPublicationRange? range,
  String userLabel,
});

class _PublicationAssociationDialog extends StatefulWidget {
  const _PublicationAssociationDialog({
    required this.service,
    required this.previous,
    required this.chooseSource,
    required this.moegirlLink,
  });

  final WikipediaPublicationService service;
  final WikipediaPublicationReference? previous;
  final bool chooseSource;
  final Uri? moegirlLink;

  @override
  State<_PublicationAssociationDialog> createState() =>
      _PublicationAssociationDialogState();
}

class _PublicationAssociationDialogState
    extends State<_PublicationAssociationDialog> {
  late PublicationSource _source = switch (widget.previous?.page.source) {
    PublicationSource.wikipedia when widget.chooseSource =>
      PublicationSource.moegirl,
    PublicationSource.moegirl when widget.chooseSource =>
      PublicationSource.wikipedia,
    final source? => source,
    null => PublicationSource.wikipedia,
  };
  late final _link = TextEditingController(text: _initialLink(_source));
  final _userLabel = TextEditingController();
  CancellationController? _request;
  WikipediaPublicationPreview? _preview;
  WikipediaPublicationRange? _range;
  String? _error;
  Uri? _original;

  String? _initialLink(PublicationSource source) {
    final previous = widget.previous;
    if (previous != null && previous.page.source == source) {
      return previous.page.uri.toString();
    }
    return source == PublicationSource.moegirl
        ? widget.moegirlLink?.toString()
        : null;
  }

  void _clearPreview() {
    _preview = null;
    _range = null;
    _error = null;
    _original = null;
    _userLabel.clear();
  }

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
    final article = _articleUri(link, _source);
    if (article == null) {
      setState(() => _error = '请输入${_source.label}的官方条目链接。');
      return;
    }
    final request = CancellationController();
    setState(() {
      _request = request;
      _clearPreview();
    });
    WikipediaPublicationPreview? preview;
    String? error;
    Uri? original;
    try {
      final previous = widget.previous;
      preview =
          previous != null &&
              previous.page.source == _source &&
              link == previous.page.uri.toString()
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
      error = _failureMessage(failure, '无法获取${_source.label}条目，请稍后重试。');
      original = article;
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
      if (mounted) setState(() => _error = '无法打开原文链接。');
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
      title: Text(
        previous == null
            ? '关联出版来源'
            : widget.chooseSource
            ? '改选出版来源'
            : '重新确认出版来源',
      ),
      scrollable: true,
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.chooseSource)
              DropdownButtonFormField<PublicationSource>(
                initialValue: _source,
                decoration: const InputDecoration(labelText: '出版来源'),
                items: [
                  for (final source in PublicationSource.values)
                    DropdownMenuItem(value: source, child: Text(source.label)),
                ],
                onChanged: _request != null
                    ? null
                    : (source) {
                        if (source == null || source == _source) return;
                        setState(() {
                          _source = source;
                          _link.text = _initialLink(source) ?? '';
                          _clearPreview();
                        });
                      },
              ),
            TextField(
              controller: _link,
              autofocus: previous == null,
              readOnly: _request != null,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: '${_source.label}条目链接'),
              onSubmitted: (_) => _fetch(),
              onChanged: (_) => setState(_clearPreview),
            ),
            if (previous != null) const Text('确认保存后才会替换当前出版参考。'),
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
                child: Text('查看${_shortSourceName(_source)}原文'),
              ),
            if (preview != null) ...[
              const SizedBox(height: 8),
              Text(
                '${_source == PublicationSource.wikipedia ? '维基' : _source.label}条目：${preview.page.title}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text('确认这是要关联的漫画。'),
              if (preview.result.serialization case final evidence?) ...[
                Text('连载状态：${evidence.label}'),
                Text('依据：${evidence.field} · ${evidence.value}'),
                const Text('保存后用于作品状态；已手动设置的状态会保留。'),
              ],
              if (ranges.isEmpty) ...[
                const SizedBox(height: 8),
                const Text('暂不支持自动提取'),
                if (preview.result.reasons.firstOrNull case final reason?)
                  Text(reason),
                Text(keepPrevious ? '已保留上次结果。' : '可以只关联原文。'),
              ] else ...[
                const SizedBox(height: 8),
                const Text('确认日版普通单行本范围'),
                RadioGroup<WikipediaPublicationRange>(
                  groupValue: range,
                  onChanged: (value) => setState(() {
                    _range = value;
                    _userLabel.text =
                        previous != null &&
                            preview.page.sameArticle(previous.page) &&
                            value?.key == previous.range?.key
                        ? previous.userLabel ?? ''
                        : '';
                  }),
                  child: Column(
                    children: [
                      for (final choice in ranges)
                        RadioListTile<WikipediaPublicationRange>(
                          contentPadding: EdgeInsets.zero,
                          value: choice,
                          title: Text(choice.headers.join(' → ')),
                          subtitle: Text(
                            [
                              choice.section.join(' → '),
                              if (choice.japanesePublisher
                                  case final publisher?)
                                '日文原作出版社：$publisher',
                            ].join(' · '),
                          ),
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

Uri? _articleUri(String link, PublicationSource source) {
  if (source == PublicationSource.moegirl) {
    return parseMoegirlPublicationLink(link);
  }
  try {
    return WikipediaPublicationClient.articleUri(link);
  } on WikipediaPublicationException {
    return null;
  }
}

String _volumeLabel(WikipediaPublicationReference reference) =>
    switch (reference.range?.japaneseVolumeCount) {
      final count? => '$count 卷',
      null => '卷数未确认',
    };

String _shortSourceName(PublicationSource source) =>
    source == PublicationSource.wikipedia ? '维基' : source.label;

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
