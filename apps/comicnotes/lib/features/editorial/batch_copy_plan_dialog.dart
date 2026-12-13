import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'batch_copy_plan.dart';

class BatchCopyPlanDialog extends StatefulWidget {
  const BatchCopyPlanDialog({
    super.key,
    required this.directory,
    required this.labels,
    required this.preview,
    required this.execute,
    required this.onExported,
  });

  final String directory;
  final Map<DocumentId, String> labels;
  final BatchWithSession preview, execute;
  final void Function(DocumentId, String) onExported;

  @override
  State<BatchCopyPlanDialog> createState() => _BatchCopyPlanDialogState();
}

class _BatchCopyPlanDialogState extends State<BatchCopyPlanDialog> {
  final _template = TextEditingController(text: '{filename}-edited');
  final _fields = {
    for (final field in batchCopyFields) field: TextEditingController(),
  };
  final _results = <DocumentId, BatchCopyResult>{};
  final _excluded = <DocumentId, String>{};
  final _occupied = <DocumentId>{};
  List<String> _available = const [];
  BatchCopyPlan? _plan;
  String? _message, _progress;
  bool _stored = false, _loaded = false, _stop = false;
  bool get _busy => _progress != null;

  @override
  void initState() {
    super.initState();
    _list();
  }

  Future<void> _list() async {
    try {
      final files = await BatchCopyPlan.available(widget.directory);
      if (mounted) setState(() => _available = files..sort());
    } catch (error) {
      if (mounted) setState(() => _message = batchCopyError(error));
    }
  }

  @override
  void dispose() {
    _template.dispose();
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _work(String progress, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _message = null;
      _progress = progress;
      _stop = false;
    });
    try {
      await action();
    } catch (error) {
      _message = batchCopyError(error);
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  void _reset() {
    _occupied.clear();
    _excluded.clear();
    _results.clear();
    _plan = null;
    _loaded = _stored = false;
    _message = null;
  }

  Future<void> _showPlan(BatchCopyPlan plan) async {
    for (final item in plan.items) {
      if (!mounted || _stop) return;
      if (await item.occupied(widget.directory)) _occupied.add(item.id);
    }
    if (!_stop) _plan = plan;
  }

  Future<void> _open(String name) => _work(tr('读取整理计划'), () async {
    _reset();
    final plan = await BatchCopyPlan.load(
      widget.directory,
      name,
      widget.labels.keys.toSet(),
    );
    await _showPlan(plan);
    _loaded = _stored = true;
  });

  Future<void> _preview() => _work(tr('核验本地卷册'), () async {
    _reset();
    final template = _template.text.trim();
    checkBatchNameTemplate(template);
    final fill = {
      for (final field in _fields.entries)
        field.key: ?normalizeEditorialValue(field.key, field.value.text),
    };
    final rows = <BatchCopyItem>[];
    var size = 0;
    for (final (index, id) in widget.labels.keys.indexed) {
      if (!mounted || _stop) return;
      setState(
        () => _progress =
            '${index + 1}/${widget.labels.length} · ${widget.labels[id]}',
      );
      late final BatchCopyItem item;
      try {
        await widget.preview(id, (session) async {
          item = await BatchCopyItem.prepare(
            session,
            template: template,
            fillMissing: fill,
          );
        });
      } catch (error) {
        _excluded[id] = batchCopyError(error);
        continue;
      }
      size += item.encodedSize;
      if (size > batchPlanByteLimit) throw FormatException(tr('文件过大，请分批整理。'));
      rows.add(item);
      if (rows.length > 1024) {
        throw FormatException(tr('每份整理计划请选择 1 至 1024 卷。'));
      }
    }
    if (_stop) return;
    if (rows.isNotEmpty) await _showPlan(BatchCopyPlan(template, rows));
  });

  Future<void> _save() => _work(tr('保存整理计划'), () async {
    await _plan!.save(widget.directory);
    _stored = true;
    _message = tr('已保存计划。下次选择同一文件夹即可继续。');
    await _list();
  });

  Future<void> _run() => _work(tr('导出副本'), () async {
    final plan = _plan!;
    final label = tr('导出副本');
    _results.clear();
    var failed = 0, done = 0, skipped = 0;
    await for (final result in plan.run(
      widget.directory,
      widget.execute,
      stop: () => _stop || !mounted,
    )) {
      if (!mounted) return;
      _stored = true;
      if (result.error != null) {
        failed++;
      } else {
        result.skipped ? skipped++ : done++;
        if (!_loaded) widget.onExported(result.item.id, result.item.name);
      }
      setState(() {
        _results[result.item.id] = result;
        _progress = '$label ${_results.length}/${plan.items.length}';
      });
    }
    _message =
        trf('新导出 {done} 卷，已核验跳过 {skipped} 卷，失败 {failed} 卷，待处理 {left} 卷。', {
          'done': done,
          'skipped': skipped,
          'failed': failed,
          'left': plan.items.length - _results.length,
        });
    await _list();
  });

  Widget _field(EditorialField field) => TextField(
    controller: _fields[field],
    enabled: !_busy,
    maxLength: field == EditorialField.language ? 32 : 160,
    decoration: InputDecoration(
      labelText: switch (field) {
        EditorialField.publisher => tr('出版社'),
        EditorialField.language => tr('出版语言'),
        _ => field.label,
      },
      hintText: field == EditorialField.language
          ? 'ja / zh-Hant / zh-Hans'
          : null,
      counterText: '',
    ),
  );

  Widget _item(BatchCopyItem item) {
    final result = _results[item.id];
    final chapters = item.chapters;
    final summary = [
      widget.labels[item.id]!,
      if (result == null && _occupied.contains(item.id)) tr('已有同名文件，执行时核验'),
      if (result != null)
        result.error ?? (result.skipped ? tr('已核验跳过') : tr('已导出')),
      if (chapters == null)
        tr('保留原目录')
      else
        trf('{count} 项目录', {'count': chapters.length}),
      for (final update in item.additions.entries)
        '${update.key.label} + ${update.value}',
    ];
    final title = Text(item.name);
    final subtitle = Text(
      summary.join(' · '),
      style: result?.error == null
          ? null
          : TextStyle(color: Theme.of(context).colorScheme.error),
    );
    if (chapters == null || chapters.isEmpty) {
      return ListTile(title: title, subtitle: subtitle, dense: true);
    }
    return ExpansionTile(
      key: ValueKey(item.id),
      title: title,
      subtitle: subtitle,
      dense: true,
      children: [
        SizedBox(
          height: (chapters.length * 30.0).clamp(36.0, 184.0),
          child: ListView.builder(
            primary: false,
            itemCount: chapters.length,
            itemBuilder: (_, index) {
              final chapter = chapters[index];
              return Text(
                '${chapter.pageIndex + 1}    ${chapter.displayTitle}',
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 680,
        scrollable: false,
        title: Text(tr('批量整理计划')),
        content: SizedBox(
          width: 610,
          height: 444,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.directory,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              if (_busy) ...[
                const LinearProgressIndicator(),
                Text(_progress!, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
              if (_message != null) Text(_message!),
              if (plan == null)
                Expanded(
                  child: ListView(
                    children: [
                      if (_available.isNotEmpty)
                        CNDropdownButton<String>(
                          key: const ValueKey('load-batch-plan'),
                          isExpanded: true,
                          hint: Text(tr('继续已保存的计划…')),
                          onChanged: _busy
                              ? null
                              : (value) {
                                  if (value != null) _open(value);
                                },
                          items: [
                            for (final name in _available)
                              DropdownMenuItem(value: name, child: Text(name)),
                          ],
                        ),
                      Text(tr('沿用已保存的卷册资料和已核对的目录。未扫描卷保留原有目录，待核对卷不导出。')),
                      const SizedBox(height: 16),
                      TextField(
                        key: const ValueKey('batch-template'),
                        controller: _template,
                        enabled: !_busy,
                        maxLength: 180,
                        decoration: InputDecoration(
                          labelText: tr('文件名模板（自动添加扩展名）'),
                          counterText: '',
                        ),
                      ),
                      Text(
                        tr(
                          '可用 {filename}、{series}、{title}、{volume}、{edition}、{author}、{publisher}、{isbn}。用 {volume:02} 补足两位卷号。',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(tr('可选填副本的缺失资料，已有值和手动清空项均保留。')),
                      _field(EditorialField.publisher),
                      _field(EditorialField.language),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(tr('更多共用资料')),
                        children: [
                          for (final field in batchCopyFields.skip(2))
                            _field(field),
                        ],
                      ),
                      for (final error in _excluded.entries)
                        Text('${widget.labels[error.key]} · ${error.value}'),
                    ],
                  ),
                )
              else ...[
                Text(
                  '${plan.fileName} · ${plan.template}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(tr('执行时将计划、日志、副本及侧车存入此文件夹。已有成品仅在与成功记录吻合时跳过。原件和书库资料不变。')),
                const Divider(),
                Expanded(
                  child: ListView.builder(
                    itemCount: plan.items.length + _excluded.length,
                    itemBuilder: (_, index) {
                      if (index < plan.items.length) {
                        return _item(plan.items[index]);
                      }
                      final error = _excluded.entries.elementAt(
                        index - plan.items.length,
                      );
                      return ListTile(
                        title: Text(widget.labels[error.key]!),
                        subtitle: Text(error.value),
                        leading: const Icon(
                          CupertinoIcons.exclamationmark_circle,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_busy)
            TextButton(
              onPressed: _stop ? null : () => setState(() => _stop = true),
              child: Text(tr('完成本卷后停止')),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('关闭')),
            ),
            if (plan == null)
              FilledButton(onPressed: _preview, child: Text(tr('预览计划')))
            else ...[
              TextButton(
                onPressed: () => setState(_reset),
                child: Text(tr('返回设置')),
              ),
              if (!_stored)
                TextButton(onPressed: _save, child: Text(tr('仅保存计划'))),
              FilledButton(
                onPressed: _run,
                child: Text(
                  trf('按计划导出 {count} 卷', {'count': plan.items.length}),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
