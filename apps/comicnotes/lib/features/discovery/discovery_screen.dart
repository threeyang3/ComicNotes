import 'package:comicnotes_core/comicnotes_core.dart'
    show SeriesId, normalizeDocumentEdition;
import 'package:comicnotes_application/comicnotes_application.dart'
    show remoteDocumentFormat;
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import '../library/edition_tags.dart';
import '../library/import_title.dart';
import '../library/library_macos_chrome.dart';
import '../privacy/privacy_space_controller.dart';
import 'bangumi_match_dialog.dart';
import 'comic_discovery.dart';
import 'discovery_store.dart';
import 'scan_report.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum _ScanView { pending, changes, all }

class DiscoveryScreen extends StatefulWidget {
  const DiscoveryScreen({
    super.key,
    required this.controller,
    this.initialRoot,
    this.onOpenSeries,
    this.onManageAccounts,
    this.privacy,
  });
  final ComicDiscovery controller;
  final String? initialRoot;
  final ValueChanged<String>? onOpenSeries;
  final VoidCallback? onManageAccounts;
  final PrivacySpaceController? privacy;
  @override
  State<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends State<DiscoveryScreen> {
  ComicDiscovery get model => widget.controller;
  bool _visibleSeries(String? id) =>
      id == null || widget.privacy?.isPrivate(SeriesId(id)) != true;

  String? selected;
  _ScanView _view = _ScanView.pending;
  @override
  void initState() {
    super.initState();
    selected = widget.initialRoot;
  }

  Future<Map<String, dynamic>?> form(
    String title,
    List<Map<String, dynamic>> fields,
  ) async {
    if (CNNativeForms.available) {
      return CNNativeForms.show(title: title, fields: fields);
    }
    final values = {
      for (final f in fields) f['id'] as String: f['value'] ?? '',
    };
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: f['options'] is List
                        ? CNDropdownButtonFormField<String>(
                            initialValue: values[f['id']] as String,
                            decoration: InputDecoration(
                              labelText: f['label'] as String,
                            ),
                            items: [
                              for (final o in f['options'] as List)
                                DropdownMenuItem(
                                  value: o['value'] as String,
                                  child: Text(o['label'] as String),
                                ),
                            ],
                            onChanged: (v) =>
                                values[f['id'] as String] = v ?? '',
                          )
                        : TextFormField(
                            initialValue: values[f['id']] as String,
                            decoration: InputDecoration(
                              labelText: f['label'] as String,
                            ),
                            onChanged: (v) => values[f['id'] as String] = v,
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
            onPressed: () => Navigator.pop(context, values),
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
  }

  Future<void> edit(
    ComicRoot root,
    List<ScanItem> items, {
    bool single = false,
  }) async {
    final first = items.first;
    if (!_visibleSeries(first.target)) return;
    final targets = model.catalog.seriesSummaries
        .where((summary) => _visibleSeries(summary.series.id.value))
        .toList();
    final target = targets.any((s) => s.series.id.value == first.target)
        ? first.target
        : '';
    final result = await form(single ? tr('编辑文件分组') : tr('编辑系列分组'), [
      {
        'id': 'name',
        'label': tr('分组名称'),
        'value': first.series,
        'required': true,
      },
      {
        'id': 'target',
        'label': tr('加入系列'),
        'value': target ?? '',
        'options': [
          {'value': '', 'label': tr('新建系列')},
          for (final s in targets)
            {'value': s.series.id.value, 'label': s.series.title},
        ],
      },
      if (single)
        {
          'id': 'title',
          'label': tr('卷册标题'),
          'value': first.title,
          'required': true,
        },
      if (single)
        {
          'id': 'edition',
          'label': tr('文件版本（台版 / 日版 / 彩版 / 自定义组合）'),
          'value': first.edition ?? '',
        },
      if (single)
        {
          'id': 'number',
          'label': tr('卷号（可空）'),
          'value': first.number?.toString() ?? '',
        },
    ]);
    if (result == null ||
        !mounted ||
        model.busy ||
        !_visibleSeries(
          result['target'] == '' ? null : result['target'] as String?,
        ) ||
        (result['name'] as String).trim().isEmpty) {
      return;
    }
    if (single) {
      final rawNumber = (result['number'] as String).trim();
      final number = int.tryParse(rawNumber);
      if (rawNumber.isNotEmpty && (number == null || number < 0)) {
        cnShowNotice(
          context,
          CNNotice(title: tr('卷号应为非负整数，也可留空。'), kind: CNNoticeKind.warning),
        );
        return;
      }
      result['number'] = number;
      try {
        result['edition'] = normalizeDocumentEdition(
          result['edition'] as String?,
        );
      } on ArgumentError catch (e) {
        cnShowNotice(
          context,
          CNNotice(title: e.message.toString(), kind: CNNoticeKind.warning),
        );
        return;
      }
    }
    for (final item in items.where(
      (i) => i.pending && _visibleSeries(i.target),
    )) {
      item.data['series'] = (result['name'] as String).trim();
      item.data['target'] = result['target'] == '' ? null : result['target'];
      item.data['assignmentManual'] = true;
      if (single) {
        item.data['edition'] = result['edition'];
        item.data['editionManual'] = true;
        item.data['title'] = result['title'];
        item.data['number'] = result['number'];
      }
      model.save(root.id, item);
    }
  }

  Future<void> search(ComicRoot root, String series) async {
    if (model.busy) return;
    final result = await showBangumiMatchDialog(
      context,
      title: series,
      search: (query) => model.searchMetadata(query, refresh: true),
      confirmLabel: tr('使用此候选'),
    );
    if (result == null || !mounted || model.busy) return;
    final key = model.groupKey(root.id, series);
    model.candidates[key] = [
      result,
      for (final candidate in model.candidates[key] ?? [])
        if (candidate.id != result.id) candidate,
    ];
    model.selectedMetadata[key] = result;
    model.matchingErrors.remove(key);
    model.changed();
  }

  void _selectRoot(String? id) {
    if (id == null) return;
    setState(() {
      selected = id;
      _view = _ScanView.pending;
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([model, widget.privacy]),
    builder: (context, _) {
      final roots = model.store.roots;
      final root = roots.where((r) => r.id == selected).firstOrNull;
      final actions = <Widget>[
        if (widget.onManageAccounts != null)
          IconButton(
            tooltip: tr('管理网盘账号'),
            onPressed: model.busy ? null : widget.onManageAccounts,
            icon: const CNSystemSymbol(
              'person.crop.circle',
              fallback: CupertinoIcons.person_crop_circle,
              size: 18,
            ),
          ),
        if (model.busy)
          TextButton(onPressed: model.cancel, child: Text(tr('取消扫描'))),
      ];
      return Scaffold(
        appBar: CNCompactWindowToolbar.usesCompactLayout(context)
            ? LibraryCompactWindowToolbar(
                onBack: () => Navigator.maybePop(context),
                title: Text(
                  tr('漫画目录'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                actions: actions,
              )
            : AppBar(title: Text(tr('漫画目录')), actions: actions),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 620;
            final createHint = tr('在网盘目录菜单中选择「添加为漫画目录」。');
            return Flex(
              direction: narrow ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (narrow)
                  Padding(
                    padding: const EdgeInsets.all(CNSpace.md),
                    child: roots.isEmpty
                        ? Text(createHint)
                        : CNDropdownButtonFormField<String>(
                            key: ValueKey(('discovery-root', root?.id)),
                            initialValue: root?.id,
                            hint: Text(tr('选择一个漫画目录')),
                            decoration: InputDecoration(labelText: tr('保存的目录')),
                            isExpanded: true,
                            items: [
                              for (final directory in roots)
                                DropdownMenuItem(
                                  value: directory.id,
                                  child: Text(
                                    '${directory.name} · ${directory.status}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _selectRoot,
                          ),
                  )
                else
                  SizedBox(
                    width: 250,
                    child: ListView(
                      children: [
                        Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(tr('保存的目录 · 手动更新')),
                        ),
                        for (final r in roots)
                          ListTile(
                            selected: r.id == selected,
                            leading: const Icon(CupertinoIcons.folder),
                            title: Text(r.name),
                            subtitle: Text(r.status),
                            onTap: () => _selectRoot(r.id),
                          ),
                        if (roots.isEmpty)
                          Padding(
                            padding: EdgeInsets.all(20),
                            child: Text(createHint),
                          ),
                      ],
                    ),
                  ),
                if (narrow)
                  const Divider(height: 1)
                else
                  const VerticalDivider(width: 1),
                Expanded(
                  child: root == null
                      ? Center(child: Text(tr('选择一个漫画目录')))
                      : _results(root),
                ),
              ],
            );
          },
        ),
      );
    },
  );

  Widget _results(ComicRoot root) {
    final List<ScanItem> files;
    final ScanReport? report;
    try {
      final hidden = widget.privacy?.unavailable == true;
      final items = hidden ? const <ScanItem>[] : model.items(root.id);
      files = items.where((item) => _visibleSeries(item.target)).toList();
      // Scan diagnostics keep original filenames without a series identity.
      report = hidden || files.length < items.length
          ? null
          : model.store.scanReport(root.id);
    } catch (_) {
      // An unreadable snapshot cannot establish which filenames are public.
      // Retry just the local read without starting a scan or changing history.
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(root.name, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text(tr('操作未完成，请重试；资料未被自动删除。')),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() {}),
              child: Text(tr('重试')),
            ),
          ),
        ],
      );
    }
    final candidates = <String, List<ScanItem>>{};
    final conflicts = <String, List<ScanItem>>{};
    final changed = <ScanItem>[];
    final missing = <ScanItem>[];
    final autoAdded = <ScanItem>[];
    final other = <ScanItem>[];
    var pendingCount = 0;
    var newPendingCount = 0;
    for (final item in files) {
      final newFile = report?.discovered.contains(item.locator) ?? false;
      final newChange = report?.changed.contains(item.locator) ?? false;
      final newMissing = report?.missing.contains(item.locator) ?? false;
      final added = report?.autoAdded.contains(item.locator) ?? false;
      if (item.pending || item.hasUnacknowledgedChange) pendingCount++;
      if (item.pending && newFile) newPendingCount++;

      if (item.isMissing &&
          item.state != 'excluded' &&
          (_view != _ScanView.changes || newMissing)) {
        missing.add(item);
      } else if (!item.isMissing &&
          (_view == _ScanView.changes
              ? newChange
              : item.hasUnacknowledgedChange)) {
        changed.add(item);
      } else if (added) {
        autoAdded.add(item);
      } else if (item.pending && (_view != _ScanView.changes || newFile)) {
        final groups = item.state == 'conflict' ? conflicts : candidates;
        groups.putIfAbsent(item.series, () => []).add(item);
      } else if (_view == _ScanView.all ||
          (_view == _ScanView.changes && newFile)) {
        other.add(item);
      }
    }
    final seriesTitles = {
      if (files.any((item) => item.target != null))
        for (final summary in model.catalog.seriesSummaries)
          if (_visibleSeries(summary.series.id.value))
            summary.series.id.value: summary.series.title,
    };
    final hasResults =
        candidates.isNotEmpty ||
        conflicts.isNotEmpty ||
        changed.isNotEmpty ||
        missing.isNotEmpty ||
        autoAdded.isNotEmpty ||
        other.isNotEmpty;
    return ListView(
      key: ValueKey(root.id),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Text(root.name, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.icon(
              onPressed: model.busy ? null : () => model.scan(root),
              icon: const Icon(CupertinoIcons.arrow_clockwise),
              label: Text(tr('扫描更新')),
            ),
            TextButton(
              onPressed: model.busy
                  ? null
                  : () {
                      model.remove(root.id);
                      setState(() => selected = null);
                    },
              child: Text(tr('移除目录')),
            ),
          ],
        ),
        Text(tr('移除目录不会删除书库内容。在线查询仅发送作品名。'), style: TextStyle(fontSize: 12)),
        if (model.busy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
          Text(model.progress),
        ],
        if (model.error case final error?
            when error != report?.issues.join('\n'))
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 16),
        _report(report, pendingCount, newPendingCount),
        const SizedBox(height: 12),
        CNSegmentedButton<_ScanView>(
          segments: [
            for (final (view, label) in [
              (_ScanView.pending, tr('待处理')),
              (_ScanView.changes, tr('本次变化')),
              (_ScanView.all, '查看全部'),
            ])
              ButtonSegment(value: view, label: Text(label)),
          ],
          selected: {_view},
          onSelectionChanged: (value) => setState(() => _view = value.single),
        ),
        if (!hasResults)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(switch (_view) {
              _ScanView.pending => tr('暂无待处理内容。'),
              _ScanView.changes => tr('暂无本次变化。'),
              _ScanView.all => tr('暂无文件记录。请扫描目录。'),
            }),
          ),
        if (candidates.isNotEmpty) ...[
          _heading(tr('新发现、待确认')),
          for (final entry in candidates.entries)
            _group(root, entry.key, entry.value, seriesTitles),
        ],
        if (conflicts.isNotEmpty) ...[
          _heading(tr('归属或同卷冲突')),
          for (final entry in conflicts.entries)
            _group(root, entry.key, entry.value, seriesTitles),
        ],
        if (changed.isNotEmpty) ...[
          _heading(tr('来源可能变化')),
          Text(tr('忽略当前变化只会停止提醒，原作身份校验保持有效。')),
          for (final item in changed)
            _item(root, item, seriesTitles, showChange: true),
        ],
        if (missing.isNotEmpty) ...[
          _heading(tr('完整扫描未找到')),
          Text(
            trf('扫描范围：{rootName}及其子目录。可重新扫描，书库记录仍保留。', {'rootName': root.name}),
          ),
          for (final item in missing) _item(root, item, seriesTitles),
        ],
        if (autoAdded.isNotEmpty) ...[
          _heading(tr('本次已自动加入')),
          for (final item in autoAdded)
            _item(root, item, seriesTitles, openSeries: true),
        ],
        if (other.isNotEmpty) ...[
          _heading(tr('其他文件')),
          for (final item in other)
            _item(
              root,
              item,
              seriesTitles,
              showChange: item.state == 'changed',
            ),
        ],
      ],
    );
  }

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _report(ScanReport? report, int pendingCount, int newPendingCount) {
    final theme = Theme.of(context);
    return CNSurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('最近扫描结果'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          if (report == null)
            Text(
              pendingCount == 0
                  ? tr('暂无扫描结果。')
                  : trf('暂无本次变化记录，仍有 {pendingCount} 项待处理。', {
                      'pendingCount': pendingCount,
                    }),
            )
          else ...[
            if (report.baseline) Text(tr('首次扫描 · 建立目录记录')),
            Text(_scanSummary(report, pendingCount, newPendingCount)),
            Text(
              trf('最近扫描：{startedAt} · {outcome}', {
                'startedAt': _date(report.startedAt),
                'outcome': _outcome(report.outcome),
              }),
            ),
            if (report.lastCompleteAt case final complete?)
              Text(trf('最近完整扫描：{complete}', {'complete': _date(complete)})),
            if (report.outcome != ScanOutcome.complete &&
                report.outcome != ScanOutcome.running)
              Text(tr('目录未完成扫描，本次未判定新增缺失。')),
            if (report.matchingFailures > 0)
              Text(
                trf('部分作品资料匹配未完成（{matchingFailures} 项）。', {
                  'matchingFailures': report.matchingFailures,
                }),
              ),
            if (report.followUpInterrupted) Text(tr('扫描后的资料匹配或登记已中断。')),
            if (report.issues.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text(
                  trf('查看扫描问题（{issuesLength}）', {
                    'issuesLength': report.issues.length,
                  }),
                ),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final issue in report.issues)
                    Align(alignment: Alignment.centerLeft, child: Text(issue)),
                ],
              ),
          ],
        ],
      ),
    );
  }

  String _scanSummary(
    ScanReport report,
    int pendingCount,
    int newPendingCount,
  ) {
    final found = report.discovered.length;
    final discovery = switch ((report.outcome, report.baseline, found)) {
      (ScanOutcome.running, _, 0) => tr('正在扫描目录'),
      (_, true, _) => trf('本次发现 {found} 个文件', {'found': found}),
      (_, false, 0) => tr('本次无新增'),
      (_, false, _) => trf('本次新发现 {found} 个文件', {'found': found}),
    };
    return [
      trf('{discovery}，仍有 {pendingCount} 项待处理。', {
        'discovery': discovery,
        'pendingCount': pendingCount,
      }),
      if (report.autoAdded.isNotEmpty)
        trf('{autoAddedLength} 个文件已按确认规则加入。', {
          'autoAddedLength': report.autoAdded.length,
        }),
      if (newPendingCount > 0)
        trf('本次发现的文件中有 {newPendingCount} 个待确认。', {
          'newPendingCount': newPendingCount,
        }),
      if (report.changed.isNotEmpty)
        trf('{changedLength} 个文件的来源元信息发生变化。', {
          'changedLength': report.changed.length,
        }),
      if (report.missing.isNotEmpty)
        trf('{missingLength} 个文件在本次完整扫描中未找到。', {
          'missingLength': report.missing.length,
        }),
    ].join(' ');
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    final l10n = MaterialLocalizations.of(context);
    return '${l10n.formatCompactDate(local)} '
        '${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String _outcome(ScanOutcome outcome) => switch (outcome) {
    ScanOutcome.running => tr('扫描中'),
    ScanOutcome.complete => tr('目录扫描完成'),
    ScanOutcome.partial => tr('部分目录扫描失败'),
    ScanOutcome.cancelled => '已取消',
    ScanOutcome.failed => tr('扫描失败'),
    ScanOutcome.interrupted => tr('扫描中断'),
  };

  Widget _group(
    ComicRoot root,
    String title,
    List<ScanItem> items,
    Map<String, String> seriesTitles,
  ) {
    final key = model.groupKey(root.id, title);
    final candidates = model.candidates[key] ?? [];
    final match = model.selectedMetadata[key];
    final palette = CNPalette.of(context);
    final divider = BorderSide(color: palette.separator, width: .5);
    final rule = Divider(height: 1, thickness: .5, color: palette.separator);
    final quietAction = TextButton.styleFrom(
      foregroundColor: palette.textSecondary,
    );
    return ExpansionTile(
      key: ValueKey((root.id, _view, items.first.state, title)),
      initiallyExpanded: true,
      tilePadding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
      shape: Border(bottom: divider),
      collapsedShape: Border(bottom: divider),
      iconColor: palette.textSecondary,
      collapsedIconColor: palette.textSecondary,
      leading: _groupCover(match?.thumbnail),
      title: Text(
        title,
        style: CNTypography.title.copyWith(color: palette.textPrimary),
      ),
      subtitle: Text(
        trf('{itemsLength} 个文件{title}', {
          'itemsLength': items.length,
          'title': match == null ? '' : ' · ${match.title}',
        }),
        style: CNTypography.bodySecondary.copyWith(
          color: palette.textSecondary,
        ),
      ),
      childrenPadding: const EdgeInsets.only(bottom: CNSpace.md),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              style: quietAction,
              onPressed: model.busy ? null : () => edit(root, items),
              child: Text(tr('修改分组 / 选择已有系列')),
            ),
            TextButton(
              style: quietAction,
              onPressed: model.busy ? null : () => search(root, title),
              child: Text(tr('查找 Bangumi 作品')),
            ),
            Builder(
              builder: (context) => TextButton(
                style: quietAction,
                onPressed: () => ExpansibleController.of(context).collapse(),
                child: Text(tr('暂不处理')),
              ),
            ),
          ],
        ),
        if (model.matchingErrors[key] case final message?)
          Text(
            message,
            style: CNTypography.bodySecondary.copyWith(
              color: palette.textSecondary,
            ),
          ),
        for (final candidate in candidates) ...[
          rule,
          BangumiCandidateRow(
            candidate: candidate,
            selected: match?.id == candidate.id,
            onSelected: model.busy
                ? null
                : () {
                    model.selectedMetadata[key] = candidate;
                    model.changed();
                  },
          ),
        ],
        rule,
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: CNSpace.xs),
          title: Text(tr('暂不匹配，直接入库')),
          trailing: match == null
              ? const Icon(CupertinoIcons.checkmark_circle_fill)
              : const Icon(CupertinoIcons.circle),
          onTap: model.busy
              ? null
              : () {
                  model.selectedMetadata.remove(key);
                  model.changed();
                },
        ),
        for (final item in items) ...[rule, _item(root, item, seriesTitles)],
        const SizedBox(height: CNSpace.xs),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: model.busy
                ? null
                : () => model.confirm(
                    root,
                    title,
                    locators: items.map((item) => item.locator).toSet(),
                  ),
            child: Text(tr('确认本组并加入书库')),
          ),
        ),
      ],
    );
  }

  Widget _groupCover(String? thumbnail) {
    final palette = CNPalette.of(context);
    final placeholder = ColoredBox(
      color: palette.hover,
      child: Center(
        child: Icon(CupertinoIcons.book, color: palette.textTertiary, size: 16),
      ),
    );
    return CNDetailArtwork(
      child: SizedBox(
        width: 40,
        height: 54,
        child: thumbnail == null
            ? placeholder
            : Image.network(
                thumbnail,
                fit: BoxFit.cover,
                cacheWidth: 92,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }

  Widget _item(
    ComicRoot root,
    ScanItem item,
    Map<String, String> seriesTitles, {
    bool showChange = false,
    bool openSeries = false,
  }) {
    final target = item.target;
    final series = seriesTitles[target] ?? item.series;
    final change = showChange ? item.sourceChange : null;
    final missing = item.isMissing && item.state != 'excluded';
    final editionTags = buildEditionLabels(
      item.edition,
      fileName: item.data['editionManual'] == true ? null : item.name,
    );
    final actions = [
      if (item.pending)
        IconButton(
          tooltip: tr('编辑 / 拆分分组'),
          onPressed: model.busy ? null : () => edit(root, [item], single: true),
          icon: const Icon(CupertinoIcons.pencil, size: 18),
        ),
      if (item.pending || item.state == 'excluded')
        TextButton(
          onPressed: model.busy
              ? null
              : () => model.setExcluded(root.id, item, item.pending),
          child: Text(item.pending ? '排除' : tr('恢复')),
        ),
      if (showChange && item.hasUnacknowledgedChange)
        TextButton(
          onPressed: model.busy
              ? null
              : () => model.acknowledgeChange(root.id, item),
          child: Text(tr('忽略当前变化')),
        ),
      if (openSeries &&
          target != null &&
          seriesTitles.containsKey(target) &&
          widget.onOpenSeries != null)
        TextButton(
          onPressed: () => widget.onOpenSeries!(target),
          child: Text(tr('查看作品')),
        ),
    ];
    return ListTile(
      dense: true,
      title: Text(
        ImportTitle.displayName(
          series,
          ImportTitle.fileStem(item.title),
          item.number,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (editionTags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3, bottom: 3),
              child: EditionTags.labels(editionTags),
            ),
          Text(
            [
              if (editionTags.isEmpty) tr('版本未指定'),
              if (remoteDocumentFormat(item.name) case final format?)
                format.name.toUpperCase(),
              if (item.pending && item.number == null) tr('卷号待确认'),
              if (missing) tr('未找到') else _state(item.state),
            ].join(' · '),
          ),
          Text(item.name),
          if (openSeries) Text(trf('已加入作品：{series}', {'series': series})),
          if (item.data['message'] case final String message) Text(message),
          if (missing) ...[
            if (item.lastSeenAt case final seen?)
              Text(trf('上次发现：{seen}', {'seen': _date(seen)})),
            if (item.missingAt case final missingAt?)
              Text(trf('判定未找到：{missingAt}', {'missingAt': _date(missingAt)})),
          ],
          if (change != null) ...[
            if (change['oldSize'] != null || change['newSize'] != null)
              Text(
                trf('大小：{oldSize} → {newSize}', {
                  'oldSize': _size(change['oldSize']),
                  'newSize': _size(change['newSize']),
                }),
              ),
            if (change['oldRevision'] != null || change['newRevision'] != null)
              Text(
                trf('修订：{oldRevision} → {newRevision}', {
                  'oldRevision': change['oldRevision'] ?? '未知',
                  'newRevision': change['newRevision'] ?? '未知',
                }),
              ),
            if (!item.hasUnacknowledgedChange) Text(tr('已忽略本次变化提醒')),
          ],
          if (actions.isNotEmpty) Wrap(spacing: 4, children: actions),
        ],
      ),
    );
  }

  String _size(Object? bytes) => bytes is int
      ? trf('{bytes} 字节', {
          'bytes': MaterialLocalizations.of(context).formatDecimal(bytes),
        })
      : '未知';

  String _state(String state) => switch (state) {
    'imported' => tr('已入库'),
    'excluded' => '已排除',
    'missing' => tr('未找到'),
    'changed' => tr('来源可能变化'),
    'conflict' => tr('卷号冲突，请确认'),
    _ => tr('待确认'),
  };
}
