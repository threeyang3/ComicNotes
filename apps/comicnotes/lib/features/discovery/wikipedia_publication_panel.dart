import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'comic_discovery.dart';
import 'moegirl_publication_link.dart';
import 'publication_search_candidate.dart';
import 'series_metadata.dart';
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
    return CNDialog(
      maxWidth: 560,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(CupertinoIcons.book, size: 20, color: palette.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('日版发行'),
                const SizedBox(height: 4),
                Text(
                  '正篇普通单行本 · 出版参考',
                  style: type.bodySmall?.copyWith(color: palette.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      content: SizedBox(
        width: 512,
        child: ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final bangumiData = model.store.metadata(seriesId);
            final hasMoegirl =
                service != null &&
                (service.reference(seriesId)?.page.source !=
                        PublicationSource.moegirl ||
                    service.moegirlLink(seriesId) != null);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (service != null)
                  _PublicationSourcePanel(
                    service: service,
                    seriesId: seriesId,
                    searchNames: _publicationSearchNames(
                      model.catalog.findSeries(SeriesId(seriesId)),
                      bangumiData == null ? null : SeriesMetadata(bangumiData),
                    ),
                    onChanged: model.changed,
                  )
                else
                  const _PublicationEmptyState(),
                if (bangumiData != null || hasMoegirl) ...[
                  const SizedBox(height: 12),
                  if (bangumiData != null)
                    SeriesPublicationReferenceDetails(
                      model: model,
                      seriesId: seriesId,
                    ),
                  if (hasMoegirl)
                    _PublicationDisclosure(
                      title: '补充链接',
                      subtitle: '仅供查看原文，不计入已确认卷数',
                      child: _MoegirlPublicationLink(
                        model: model,
                        service: service,
                        seriesId: seriesId,
                      ),
                    ),
                ],
              ],
            );
          },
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

List<String> _publicationSearchNames(Series? series, SeriesMetadata? metadata) {
  final names = <String, String>{};
  for (final name in [
    ?series?.title,
    ?series?.originalTitle,
    if (metadata != null) ...metadata.names,
  ]) {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) {
      names.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
    }
  }
  return names.values.toList();
}

class _PublicationEmptyState extends StatelessWidget {
  const _PublicationEmptyState({this.onAssociate});

  final VoidCallback? onAssociate;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return _PublicationCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '尚未关联出版来源',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            '关联维基百科或萌娘百科，确认日版普通单行本的发行范围。',
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          if (onAssociate != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: onAssociate,
              icon: const Icon(CupertinoIcons.link, size: 15),
              label: const Text('关联出版来源…'),
            ),
          ],
        ],
      ),
    );
  }
}

class _PublicationCard extends StatelessWidget {
  const _PublicationCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        border: Border.all(color: palette.separator, width: .7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: child,
    );
  }
}

class _PublicationDisclosure extends StatelessWidget {
  const _PublicationDisclosure({
    required this.title,
    this.subtitle,
    required this.child,
  });
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    dense: true,
    minTileHeight: 60,
    tilePadding: const EdgeInsets.symmetric(horizontal: 2),
    childrenPadding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    shape: const Border(),
    collapsedShape: const Border(),
    title: Text(
      title,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle!,
            style: TextStyle(
              fontSize: 12,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
    children: [child],
  );
}

enum _PublicationSourceAction { reconfirm, changeSource, unlink }

class _PublicationSourcePanel extends StatefulWidget {
  const _PublicationSourcePanel({
    required this.service,
    required this.seriesId,
    required this.searchNames,
    required this.onChanged,
  });

  final WikipediaPublicationService service;
  final String seriesId;
  final List<String> searchNames;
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
        searchNames: widget.searchNames,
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
      builder: (context) => CNDialog(
        title: const Text('核对刷新差异'),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (current.revision == candidate.revision)
                const Text('正文修订相同，发行依据有变化。'),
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
                    if (reference.range?.reportedCount case final evidence?)
                      Text('${evidence.field} · ${evidence.value}'),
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
    final confirmed = await cnConfirm(
      context,
      title: '解除出版关联？',
      message: '将移除这部作品当前的出版来源和已保存的出版参考。',
      confirm: '解除关联',
      destructive: true,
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
        if (reference == null)
          _PublicationEmptyState(
            onAssociate: _dialogOpen ? null : () => _associate(null),
          )
        else ...[
          _PublicationCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  count == null ? '发行卷数' : '已确认发行',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
                const SizedBox(height: 5),
                if (count != null)
                  Text.rich(
                    key: const ValueKey('publication-confirmed-count'),
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$count',
                          style: const TextStyle(
                            fontSize: 38,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const TextSpan(
                          text: ' 卷',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Text(
                    '待确认',
                    style: type.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '已关联原文，发行记录尚不足以确认日版普通单行本卷数。',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Divider(height: 1, color: palette.separator),
                const SizedBox(height: 14),
                Text(
                  '当前来源：${reference.page.source.label}',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
                const SizedBox(height: 4),
                Text(
                  reference.page.title,
                  style: type.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _dialogOpen ? null : refresh,
                      icon: Icon(
                        _refresh == null
                            ? CupertinoIcons.arrow_clockwise
                            : CupertinoIcons.xmark,
                        size: 14,
                      ),
                      label: Text(_refresh == null ? '手动刷新' : '取消刷新'),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _openPublicationSource(context, reference.sourceUri),
                      icon: const Icon(CupertinoIcons.arrow_up_right, size: 14),
                      label: Text(
                        '查看${_shortSourceName(reference.page.source)}原文',
                      ),
                    ),
                    CNPopupMenuButton<_PublicationSourceAction>(
                      tooltip: '来源管理',
                      enabled: !_dialogOpen && _refresh == null,
                      onSelected: (action) async {
                        switch (action) {
                          case _PublicationSourceAction.reconfirm:
                            await _associate(reference);
                          case _PublicationSourceAction.changeSource:
                            await _associate(reference, chooseSource: true);
                          case _PublicationSourceAction.unlink:
                            await _unlink();
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: _PublicationSourceAction.reconfirm,
                          child: Text('重新确认…'),
                        ),
                        PopupMenuItem(
                          value: _PublicationSourceAction.changeSource,
                          child: Text('改选来源…'),
                        ),
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: _PublicationSourceAction.unlink,
                          child: Text('解除关联…'),
                        ),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('来源管理', style: TextStyle(fontSize: 13)),
                            SizedBox(width: 5),
                            Icon(CupertinoIcons.chevron_down, size: 11),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (_refresh != null) ...[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(minHeight: 2),
                ],
                if (correction != null) ...[
                  const SizedBox(height: 10),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                    ),
                    onPressed: _dialogOpen || _refresh != null
                        ? null
                        : () => _reviewCorrection(reference, correction),
                    icon: const Icon(
                      CupertinoIcons.exclamationmark_circle,
                      size: 15,
                    ),
                    label: Text(
                      '核对待确认差异：${_volumeLabel(reference)} → ${_volumeLabel(correction)}',
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          _SavedPublicationEvidence(reference: reference),
        ],
        if (_message case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (legacy != null)
          _PublicationDisclosure(
            title: '历史出版资料',
            subtitle: '保留的旧记录，不计入当前日版卷数',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(legacy.page.title),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        _openPublicationSource(context, legacy.sourceUri),
                    child: Text('查看${_shortSourceName(legacy.page.source)}原文'),
                  ),
                ),
                _SavedPublicationEvidence(reference: legacy),
              ],
            ),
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (range != null && range.records.isNotEmpty)
          _PublicationDisclosure(
            title: '逐卷发行记录',
            subtitle: '${range.records.length} 条保存记录',
            child: Column(
              children: [
                for (final record in range.records)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 66,
                          child: Text(
                            '第 ${record.volume} 卷',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            record.date ?? '日期未记录',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          switch (record.status) {
                            WikipediaVolumeStatus.released => '已发行',
                            WikipediaVolumeStatus.scheduled => '预定，待核对',
                            WikipediaVolumeStatus.unknown => '待核对',
                          },
                          style: TextStyle(
                            fontSize: 12,
                            color: CNPalette.of(context).textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        _PublicationDisclosure(
          title: '资料详情',
          subtitle: '发行范围、更新时间与备注',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (range != null) ...[
                _PublicationMetaRow(
                  '发行范围',
                  '${range.section.join(' → ')} · ${range.label}',
                ),
                if (range.japanesePublisher case final publisher?)
                  _PublicationMetaRow('日文出版社', publisher),
                if (range.reportedCount case final evidence?)
                  _PublicationMetaRow(
                    '卷数依据',
                    '${evidence.field} · ${evidence.value}',
                  ),
                if (!range.isJapaneseOriginal)
                  const _PublicationMetaRow('核对结果', '该范围不用于日版卷数。')
                else if (range.japaneseVolumeCount == null)
                  const _PublicationMetaRow('核对结果', '记录尚不足以确认日版发行卷数。'),
              ] else
                _PublicationMetaRow(
                  '核对结果',
                  reference.unsupportedReason ?? '暂不支持自动提取。',
                ),
              if (reference.serialization case final evidence?) ...[
                _PublicationMetaRow('来源连载状态', evidence.label),
                _PublicationMetaRow(
                  '状态依据',
                  '${evidence.field} · ${evidence.value}',
                ),
              ],
              if (reference.userLabel case final label?)
                _PublicationMetaRow('备注', label),
              _PublicationMetaRow(
                '上次成功获取',
                _timestamp(reference.fetchedAt.toLocal()),
              ),
              if (reference.adoptedAt case final adopted?
                  when adopted != reference.fetchedAt)
                _PublicationMetaRow('采纳时间', _timestamp(adopted.toLocal())),
              _PublicationMetaRow('正文修订', '${reference.revision}'),
            ],
          ),
        ),
      ],
    );
  }
}

class _PublicationMetaRow extends StatelessWidget {
  const _PublicationMetaRow(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(fontSize: 12, height: 1.5),
          ),
        ),
      ],
    ),
  );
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

  static const _title = '萌娘百科原文链接';
  static const _fieldLabel = '萌娘百科条目链接';
  static const _invalidLink = '请输入萌娘百科的官方条目链接。';

  Future<void> _edit(BuildContext context, Uri? previous) async {
    final link = await _promptForLink(context, previous?.toString() ?? '');
    if (!context.mounted || link == null) return;
    service.setMoegirlLink(seriesId, link);
    model.changed();
  }

  Future<Uri?> _promptForLink(BuildContext context, String draft) async {
    if (CNNativeForms.available) {
      var message = '';
      try {
        while (context.mounted) {
          final result = await CNNativeForms.show(
            title: _title,
            message: message,
            fields: [
              {
                'id': 'link',
                'label': _fieldLabel,
                'placeholder': 'https://zh.moegirl.org.cn/…',
                'value': draft,
                'required': true,
              },
            ],
          );
          if (result == null) return null;
          draft = result['link'] as String? ?? '';
          final link = parseMoegirlPublicationLink(draft);
          if (link != null) return link;
          message = _invalidLink;
        }
        return null;
      } on MissingPluginException {
        // Previews can use the same Flutter editor as other platforms.
      } on PlatformException catch (error) {
        if (context.mounted) {
          cnShowNotice(
            context,
            CNNotice(
              title: error.message ?? '无法打开链接编辑窗口。',
              kind: CNNoticeKind.error,
            ),
          );
        }
        return null;
      }
    }
    if (!context.mounted) return null;
    final form = GlobalKey<FormState>();
    Uri? entered;
    return showDialog<Uri>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text(_title),
        content: SizedBox(
          width: 440,
          child: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              initialValue: draft,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: _fieldLabel),
              validator: (value) =>
                  parseMoegirlPublicationLink(value ?? '') == null
                  ? _invalidLink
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
    required this.searchNames,
  });

  final WikipediaPublicationService service;
  final WikipediaPublicationReference? previous;
  final bool chooseSource;
  final Uri? moegirlLink;
  final List<String> searchNames;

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
  CancellationController? _searchRequest;
  PublicationSearchResult? _searchResult;
  bool _searchComplete = false;
  bool _manual = false;
  CancellationController? _request;
  WikipediaPublicationPreview? _preview;
  WikipediaPublicationRange? _range;
  String? _error;
  Uri? _original;

  bool get _canSearch => widget.chooseSource && widget.searchNames.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_canSearch) _search();
  }

  Future<void> _search() async {
    if (_searchRequest != null || _request != null) return;
    final request = CancellationController();
    setState(() {
      _searchRequest = request;
      _searchResult = null;
      _searchComplete = false;
    });
    PublicationSearchResult result;
    try {
      result = await widget.service.searchCandidates(
        widget.searchNames,
        cancellation: request.token,
        onProgress: (snapshot) {
          if (!mounted || _searchRequest != request) return;
          setState(() => _searchResult = snapshot);
        },
      );
    } catch (_) {
      result = PublicationSearchResult(
        candidates: const [],
        unavailableSources: PublicationSource.values.toSet(),
      );
    }
    if (!mounted || _searchRequest != request) return;
    setState(() {
      _searchRequest = null;
      _searchResult = result;
      _searchComplete = true;
    });
  }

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
    _searchRequest?.cancel();
    _request?.cancel();
    _link.dispose();
    _userLabel.dispose();
    super.dispose();
  }

  Future<void> _fetch({PublicationSearchCandidate? candidate}) async {
    final link = candidate?.uri.toString() ?? _link.text.trim();
    if (link.isEmpty || _request != null) return;
    final source = candidate?.source ?? _source;
    final article = _articleUri(link, source);
    if (article == null) {
      setState(() => _error = '请输入${source.label}的官方条目链接。');
      return;
    }
    _searchRequest?.cancel();
    final request = CancellationController();
    setState(() {
      _searchRequest = null;
      _request = request;
      if (candidate != null) {
        _source = source;
        _link.text = link;
      } else {
        _manual = true;
      }
      _clearPreview();
    });
    WikipediaPublicationPreview? preview;
    String? error;
    Uri? original;
    try {
      final previous = widget.previous;
      preview =
          previous != null &&
              previous.page.source == source &&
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
      error = _failureMessage(failure, '无法获取${source.label}条目，请稍后重试。');
      original = article;
    }
    if (!mounted || _request != request) return;
    setState(() {
      _request = null;
      _preview = preview;
      _error = error;
      _original = original;
      if (preview != null) {
        final previous = widget.previous;
        final ranges = preview.result.ranges;
        final sameArticle =
            previous != null && preview.page.sameArticle(previous.page);
        final savedRange = sameArticle
            ? ranges
                  .where((range) => range.key == previous.range?.key)
                  .singleOrNull
            : null;
        final confirmed = ranges.where(
          (range) => range.japaneseVolumeCount != null,
        );
        _range = savedRange?.japaneseVolumeCount != null
            ? savedRange
            : confirmed.singleOrNull ?? savedRange ?? ranges.singleOrNull;
        if (sameArticle && _range?.key == previous.range?.key) {
          _userLabel.text = previous.userLabel ?? '';
        }
      }
    });
  }

  Future<void> _openOriginal(Uri uri) async {
    try {
      await _openPublicationSource(context, uri);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开原文链接。');
    }
  }

  Widget _candidateList(BuildContext context) {
    final result = _searchResult;
    final searching = _searchRequest != null;
    if (result == null && !searching) {
      return TextButton(
        onPressed: _request == null ? _search : null,
        child: const Text('搜索出版条目'),
      );
    }
    final candidates =
        result?.candidates ?? const <PublicationSearchCandidate>[];
    final unavailable =
        result?.unavailableSources ?? const <PublicationSource>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (searching) ...[
          Text(candidates.isEmpty ? '正在搜索中文维基百科与萌娘百科…' : '仍在搜索其他出版条目…'),
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 12),
        ],
        if (candidates.isNotEmpty) ...[
          Text('选择出版条目', style: Theme.of(context).textTheme.titleSmall),
          for (final candidate in candidates)
            ListTile(
              key: ValueKey((candidate.source, candidate.uri)),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                candidate.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  candidate.source.label,
                  if (candidate.description case final description?
                      when description.trim().isNotEmpty)
                    description,
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(CupertinoIcons.chevron_forward, size: 16),
              onTap: _request == null
                  ? () => _fetch(candidate: candidate)
                  : null,
            ),
        ] else if (_searchComplete &&
            unavailable.length < PublicationSource.values.length)
          const Text('未找到候选条目。'),
        if (unavailable.isNotEmpty)
          Text('${unavailable.map((source) => source.label).join('、')}搜索暂不可用。'),
        if (!searching && (!_searchComplete || unavailable.isNotEmpty))
          TextButton(
            onPressed: _request == null ? _search : null,
            child: Text(_searchComplete ? '重新搜索' : '搜索其他条目'),
          ),
      ],
    );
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
    final candidates = _searchResult?.candidates;
    final showManual = !_canSearch || _manual || candidates?.isEmpty != false;
    return CNDialog(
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
            if (_canSearch && preview == null && !showManual)
              TextButton(
                onPressed: _request != null
                    ? null
                    : () => setState(() => _manual = true),
                child: const Text('手动粘贴条目链接'),
              ),
            if (_canSearch && preview != null)
              TextButton(
                onPressed: () => setState(_clearPreview),
                child: const Text('改选条目'),
              ),
            if (showManual && widget.chooseSource)
              CNDropdownButtonFormField<PublicationSource>(
                key: ValueKey(_source),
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
                          _manual = true;
                          _source = source;
                          _link.text = _initialLink(source) ?? '';
                          _clearPreview();
                        });
                      },
              ),
            if (showManual)
              TextField(
                controller: _link,
                readOnly: _request != null,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: '${_source.label}条目链接'),
                onSubmitted: (_) => _fetch(),
                onTap: () => _manual = true,
                onChanged: (_) => setState(() {
                  _manual = true;
                  _clearPreview();
                }),
              ),
            if (previous != null) const Text('确认保存后才会替换当前出版参考。'),
            if (showManual)
              TextButton(
                onPressed: _request != null || _link.text.trim().isEmpty
                    ? null
                    : _fetch,
                child: const Text('获取条目'),
              ),
            if (_canSearch && preview == null) ...[
              const SizedBox(height: 8),
              _candidateList(context),
            ],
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
                        CNRadioListTile<WikipediaPublicationRange>(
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
                  if (range.reportedCount case final evidence?)
                    Text('卷数依据：${evidence.field} · ${evidence.value}'),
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
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    const SnackBar(
      content: CNNotice(title: '已复制原文链接。', kind: CNNoticeKind.success),
    ),
  );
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
