import 'package:comicnotes_core/comicnotes_core.dart'
    show normalizeDocumentEdition;
import 'package:comicnotes_application/comicnotes_application.dart'
    show remoteDocumentFormat;
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import '../library/import_title.dart';
import 'bangumi_match_dialog.dart';
import 'comic_discovery.dart';
import 'discovery_store.dart';

class DiscoveryScreen extends StatefulWidget {
  const DiscoveryScreen({
    super.key,
    required this.controller,
    this.initialRoot,
  });
  final ComicDiscovery controller;
  final String? initialRoot;
  @override
  State<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends State<DiscoveryScreen> {
  ComicDiscovery get model => widget.controller;
  String? selected;
  bool pendingOnly = true;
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
                        ? DropdownButtonFormField<String>(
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
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, values),
            child: const Text('保存'),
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
    final targets = model.catalog.seriesSummaries;
    final target = targets.any((s) => s.series.id.value == first.target)
        ? first.target
        : '';
    final result = await form(single ? '编辑文件分组' : '编辑系列分组', [
      {'id': 'name', 'label': '分组名称', 'value': first.series, 'required': true},
      {
        'id': 'target',
        'label': '加入系列',
        'value': target ?? '',
        'options': [
          {'value': '', 'label': '新建系列'},
          for (final s in targets)
            {'value': s.series.id.value, 'label': s.series.title},
        ],
      },
      if (single)
        {
          'id': 'title',
          'label': '卷册标题',
          'value': first.title,
          'required': true,
        },
      if (single)
        {
          'id': 'edition',
          'label': '文件版本（台版 / 日版 / 彩版 / 自定义组合）',
          'value': first.edition ?? '',
        },
      if (single)
        {
          'id': 'number',
          'label': '卷号（可空）',
          'value': first.number?.toString() ?? '',
        },
    ]);
    if (result == null ||
        !mounted ||
        model.busy ||
        (result['name'] as String).trim().isEmpty) {
      return;
    }
    if (single) {
      final rawNumber = (result['number'] as String).trim();
      final number = int.tryParse(rawNumber);
      if (rawNumber.isNotEmpty && (number == null || number < 0)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('卷号应为非负整数，也可留空。')));
        return;
      }
      result['number'] = number;
      try {
        result['edition'] = normalizeDocumentEdition(
          result['edition'] as String?,
        );
      } on ArgumentError catch (e) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message.toString())));
        return;
      }
    }
    for (final item in items.where((i) => i.pending)) {
      item.data['series'] = (result['name'] as String).trim();
      item.data['target'] = result['target'] == '' ? null : result['target'];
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
      confirmLabel: '使用此候选',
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

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      final roots = model.store.roots;
      final root = roots.where((r) => r.id == selected).firstOrNull;
      final files = root == null ? <ScanItem>[] : model.items(root.id);
      final groups = <String, List<ScanItem>>{};
      for (final file in files.where((f) => !pendingOnly || f.pending)) {
        groups.putIfAbsent(file.series, () => []).add(file);
      }
      return Scaffold(
        appBar: AppBar(
          title: const Text('漫画目录'),
          actions: [
            if (model.busy)
              TextButton(onPressed: model.cancel, child: const Text('取消扫描')),
          ],
        ),
        body: Row(
          children: [
            SizedBox(
              width: 250,
              child: ListView(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('保存的目录 · 手动更新'),
                  ),
                  for (final r in roots)
                    ListTile(
                      selected: r.id == selected,
                      leading: const Icon(CupertinoIcons.folder),
                      title: Text(r.name),
                      subtitle: Text(r.status),
                      onTap: () => setState(() => selected = r.id),
                    ),
                  if (roots.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('在网盘目录菜单中选择「添加为漫画目录」。'),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: root == null
                  ? const Center(child: Text('选择一个漫画目录'))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      root.name,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.headlineSmall,
                                    ),
                                  ),
                                  FilledButton.icon(
                                    onPressed: model.busy
                                        ? null
                                        : () => model.scan(root),
                                    icon: const Icon(
                                      CupertinoIcons.arrow_clockwise,
                                    ),
                                    label: const Text('扫描更新'),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: model.busy
                                        ? null
                                        : () {
                                            model.remove(root.id);
                                            setState(() => selected = null);
                                          },
                                    child: const Text('移除目录'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${root.status} · ${files.length} 个文件 · ${files.where((f) => f.pending).length} 项待确认',
                              ),
                              const Text(
                                '移除目录不会删除书库内容。在线查询仅发送作品名。',
                                style: TextStyle(fontSize: 12),
                              ),
                              if (model.busy) ...[
                                const SizedBox(height: 8),
                                const LinearProgressIndicator(),
                                Text(model.progress),
                              ],
                              if (model.error != null)
                                Text(
                                  model.error!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              Row(
                                children: [
                                  Switch(
                                    value: pendingOnly,
                                    onChanged: (v) =>
                                        setState(() => pendingOnly = v),
                                  ),
                                  const Text('只显示待确认'),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            children: [
                              if (groups.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(32),
                                  child: Text('暂无待处理内容。可扫描目录或关闭筛选查看全部文件。'),
                                ),
                              for (final entry in groups.entries)
                                _group(root, entry.key, entry.value),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
  Widget _group(ComicRoot root, String title, List<ScanItem> items) {
    final key = model.groupKey(root.id, title);
    final candidates = model.candidates[key] ?? [];
    final selected = model.selectedMetadata[key];
    final pending = items.any((i) => i.pending);
    final seriesTitles = {
      for (final summary in model.catalog.seriesSummaries)
        summary.series.id.value: summary.series.title,
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: ExpansionTile(
        initiallyExpanded: pending,
        title: Text(title),
        subtitle: Text(
          '${items.length} 个文件${selected == null ? '' : ' · ${selected.title}'}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (pending)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: model.busy ? null : () => edit(root, items),
                  child: const Text('修改分组 / 选择已有系列'),
                ),
                TextButton(
                  onPressed: model.busy ? null : () => search(root, title),
                  child: const Text('查找 Bangumi 作品'),
                ),
              ],
            ),
          if (pending) ...[
            if (model.matchingErrors[key] != null)
              Text(model.matchingErrors[key]!),
            for (final candidate in candidates)
              BangumiCandidateRow(
                candidate: candidate,
                selected: selected?.id == candidate.id,
                onSelected: model.busy
                    ? null
                    : () {
                        model.selectedMetadata[key] = candidate;
                        model.changed();
                      },
              ),
            ListTile(
              title: const Text('暂不匹配，直接入库'),
              trailing: selected == null
                  ? const Icon(CupertinoIcons.checkmark_circle_fill)
                  : const Icon(CupertinoIcons.circle),
              onTap: model.busy
                  ? null
                  : () {
                      model.selectedMetadata.remove(key);
                      model.changed();
                    },
            ),
          ],
          for (final item in items)
            ListTile(
              dense: true,
              title: Text(
                ImportTitle.displayName(
                  seriesTitles[item.target] ?? item.series,
                  ImportTitle.fileStem(item.title),
                  item.number,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      item.edition ?? '版本未指定',
                      if (remoteDocumentFormat(item.name) case final format?)
                        format.name.toUpperCase(),
                      if (item.pending && item.number == null) '卷号待确认',
                      _state(item.state),
                    ].join(' · '),
                  ),
                  Text(item.name),
                  if (item.data['message'] case final String message)
                    Text(message),
                ],
              ),
              trailing: Wrap(
                children: [
                  if (item.pending)
                    IconButton(
                      tooltip: '编辑 / 拆分分组',
                      onPressed: model.busy
                          ? null
                          : () => edit(root, [item], single: true),
                      icon: const Icon(CupertinoIcons.pencil, size: 18),
                    ),
                  if (item.pending || item.state == 'excluded')
                    TextButton(
                      onPressed: model.busy
                          ? null
                          : () {
                              item.data['state'] = item.pending
                                  ? 'excluded'
                                  : 'pending';
                              model.save(root.id, item);
                            },
                      child: Text(item.pending ? '排除' : '恢复'),
                    ),
                ],
              ),
            ),
          if (pending)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: model.busy ? null : () => model.confirm(root, title),
                child: const Text('确认本组并加入书库'),
              ),
            ),
        ],
      ),
    );
  }

  String _state(String state) => switch (state) {
    'imported' => '已入库',
    'excluded' => '已排除',
    'missing' => '本次未找到',
    'changed' => '文件已变化',
    'conflict' => '卷号冲突，请确认',
    _ => '待确认',
  };
}
