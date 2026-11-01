import '../library/import_title.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'sources_controller.dart';
import 'source_errors.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({
    super.key,
    required this.controller,
    required this.onAccounts,
    required this.onShow,
  });
  final SourcesController controller;
  final VoidCallback? onAccounts;
  final ValueChanged<LibraryEntry> onShow;
  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  SourcesController get model => widget.controller;
  int _navigation = 0;
  @override
  void dispose() {
    ++_navigation;
    model.leave();
    super.dispose();
  }

  Future<void> _add(SourceEntry entry) async {
    final navigation = _navigation;
    final selection = model.selected;
    final draft = await showDialog<_AddDraft>(
      context: context,
      builder: (_) => _AddRemoteDialog(
        entry: entry,
        catalog: model.catalog,
        suggestedSeries: ImportTitle.parse(entry.name).number == null
            ? model.path.last.name
            : ImportTitle.parse(entry.name).series,
      ),
    );
    if (draft == null ||
        !mounted ||
        navigation != _navigation ||
        selection != model.selected) {
      return;
    }
    final result = await model.add(
      entry,
      title: draft.title,
      seriesId: draft.series,
      newSeriesTitle: draft.newSeries,
    );
    if (!mounted ||
        navigation != _navigation ||
        selection != model.selected ||
        result == null) {
      return;
    }
    widget.onShow(result.entry);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CNToolbar(
          title: '网盘来源',
          subtitle: '远程来源',
          actions: [
            IconButton(
              tooltip: '来源账号',
              onPressed: widget.onAccounts,
              icon: const Icon(Icons.manage_accounts),
            ),
            IconButton(
              tooltip: '刷新目录',
              onPressed: model.selected == null
                  ? null
                  : () {
                      ++_navigation;
                      model.refresh();
                    },
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 8,
            children: [
              for (final source in model.sources)
                ActionChip(
                  label: Text(
                    '${source.name} · ${model.available(source.id) ? '可浏览' : source.status}',
                  ),
                  onPressed: () {
                    ++_navigation;
                    model.select(source);
                  },
                ),
            ],
          ),
        ),
        if (model.sources.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(model.restoring ? '正在恢复来源，请稍候…' : '尚无来源，请打开账号管理连接。'),
          ),
        Wrap(
          children: [
            for (var i = 0; i < model.path.length; i++)
              TextButton(
                onPressed: () {
                  ++_navigation;
                  model.goTo(i);
                },
                child: Text(
                  model.path[i].name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
        if (model.adding)
          Row(
            children: [
              const SizedBox(width: 20),
              const Text('正在检查 CBZ，尚未完成入库…'),
              TextButton(onPressed: model.cancelAdd, child: const Text('取消添加')),
            ],
          ),
        if (model.error != null)
          Padding(padding: const EdgeInsets.all(20), child: Text(model.error!)),
        Expanded(
          child: switch (model.state) {
            DirectoryState.loading => const Center(
              child: CircularProgressIndicator(),
            ),
            DirectoryState.empty => const CNEmptyState(
              title: '空目录',
              description: '此目录中没有文件。',
            ),
            DirectoryState.idle => const CNEmptyState(
              title: '选择一个来源',
              description: '浏览目录不会创建资料库记录。',
            ),
            DirectoryState.error => Center(
              child: TextButton(
                onPressed: model.selected == null
                    ? widget.onAccounts
                    : model.refresh,
                child: const Text('重试 / 检查账号'),
              ),
            ),
            DirectoryState.ready => ListView.builder(
              itemCount: model.entries.length,
              itemBuilder: (context, index) {
                final entry = model.entries[index];
                final directory = entry.kind == SourceEntryKind.directory;
                LibraryEntry? existing;
                String? issue;
                try {
                  existing = model.existing(entry);
                } catch (e) {
                  issue = sourceMessage(e);
                }
                final supported =
                    !directory && entry.name.toLowerCase().endsWith('.cbz');
                final saved = existing;
                return CNMediaRow(
                  title: entry.name,
                  metadata: directory ? '目录' : '${entry.size ?? '?'} bytes',
                  status: issue != null
                      ? '匹配冲突'
                      : saved != null
                      ? '已入库'
                      : directory
                      ? '打开目录'
                      : supported
                      ? '加入资料库'
                      : '暂不支持',
                  subtitle: issue,
                  trailing: directory
                      ? null
                      : TextButton(
                          onPressed: issue != null || model.adding
                              ? null
                              : saved != null
                              ? () => widget.onShow(saved)
                              : supported
                              ? () => _add(entry)
                              : null,
                          child: Text(
                            saved != null
                                ? '已入库 · 在资料库显示'
                                : supported
                                ? '加入资料库'
                                : '暂不支持',
                          ),
                        ),
                  onTap: issue != null || model.adding
                      ? null
                      : directory
                      ? () {
                          ++_navigation;
                          model.enter(entry);
                        }
                      : saved != null
                      ? () => widget.onShow(saved)
                      : supported
                      ? () => _add(entry)
                      : null,
                );
              },
            ),
          },
        ),
      ],
    ),
  );
}

class _AddDraft {
  _AddDraft(this.title, this.series, this.newSeries);
  final String title;
  final SeriesId? series;
  final String? newSeries;
}

class _AddRemoteDialog extends StatefulWidget {
  const _AddRemoteDialog({
    required this.entry,
    required this.catalog,
    required this.suggestedSeries,
  });
  final SourceEntry entry;
  final LibraryCatalog catalog;
  final String suggestedSeries;
  @override
  State<_AddRemoteDialog> createState() => _AddRemoteDialogState();
}

class _AddRemoteDialogState extends State<_AddRemoteDialog> {
  late final _title = TextEditingController(
    text: widget.entry.name.replaceFirst(
      RegExp(r'\.cbz$', caseSensitive: false),
      '',
    ),
  );
  late final _series = TextEditingController(text: widget.suggestedSeries);
  final _form = GlobalKey<FormState>();
  SeriesId? _selected;
  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(
        context,
        _AddDraft(_title.text.trim(), _selected, _series.text.trim()),
      );
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _series.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('加入资料库'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('登记远程文件，阅读需要联网。本操作不下载整本，也不修改网盘文件。'),
              DropdownButtonFormField<SeriesId>(
                decoration: const InputDecoration(labelText: '目标系列'),
                initialValue: _selected,
                items: [
                  const DropdownMenuItem(value: null, child: Text('新建系列')),
                  for (final summary in widget.catalog.seriesSummaries)
                    DropdownMenuItem(
                      value: summary.series.id,
                      child: Text(
                        summary.series.title,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() => _selected = id),
              ),
              if (_selected == null)
                TextFormField(
                  controller: _series,
                  decoration: const InputDecoration(labelText: '新系列标题'),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? '请填写标题' : null,
                ),
              TextFormField(
                controller: _title,
                autofocus: true,
                decoration: const InputDecoration(labelText: '卷册标题'),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? '请填写标题' : null,
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('检查并添加')),
    ],
  );
}
