import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'local_import_removal.dart';
import 'series_editor.dart' show seriesTargetLabels;

Future<bool> transferSeriesVolumes(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySeriesBatchOperations operations,
  required Series source,
  required Iterable<LibraryEntry> selected,
  required bool Function(SeriesId) isSeriesVisible,
  bool merge = false,
}) async {
  if (!isSeriesVisible(source.id)) return false;
  final ids = selected.map((entry) => entry.publication.id).toSet();
  if (ids.isEmpty) return false;
  final choices = [
    for (final summary in catalog.seriesSummaries)
      if (summary.series.id != source.id && isSeriesVisible(summary.series.id))
        summary.series,
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  if (choices.isEmpty) {
    _showBatchNotice(context, '当前书库没有可选的目标系列。', CNNoticeKind.info);
    return false;
  }
  final labels = seriesTargetLabels(choices);
  SeriesId? target;
  final accepted = await showDialog<SeriesId>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => CNDialog(
        title: Text(merge ? '合并系列' : '移入其他系列'),
        maxWidth: 440,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              merge
                  ? '将《${source.title}》的全部 ${ids.length} 个卷册合并到目标系列。'
                  : '移动所选的 ${ids.length} 个卷册及其所有版本。',
            ),
            if (merge) const Text('卷册版本、阅读进度和笔记会随卷册保留。'),
            const SizedBox(height: 14),
            CNDropdownButtonFormField<SeriesId>(
              key: const ValueKey('series-transfer-target'),
              initialValue: target,
              decoration: const InputDecoration(labelText: '目标系列'),
              isExpanded: true,
              items: [
                for (final choice in choices)
                  DropdownMenuItem(
                    value: choice.id,
                    child: Text(
                      labels[choice.id]!,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => refresh(() => target = value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: target == null
                ? null
                : () => Navigator.pop(context, target),
            child: Text(merge ? '确认合并' : '移动所选卷册'),
          ),
        ],
      ),
    ),
  );
  if (accepted == null || !context.mounted) return false;
  if (!isSeriesVisible(source.id) || !isSeriesVisible(accepted)) {
    _showBatchNotice(context, '系列的访问范围已变化，请重新选择。', CNNoticeKind.warning);
    return false;
  }
  try {
    operations.moveSeriesPublications(source.id, accepted, ids, merge: merge);
    _showBatchNotice(
      context,
      merge ? '已合并到《${labels[accepted]}》。' : '已移动 ${ids.length} 个卷册。',
      CNNoticeKind.success,
    );
    return true;
  } catch (error) {
    _showBatchNotice(
      context,
      error is StateError ? error.message.toString() : '所选卷册未能移动，请重试。',
      CNNoticeKind.error,
    );
    return false;
  }
}

Future<bool> removeSeriesLocalImports(
  BuildContext context, {
  required LocalImportRemoval removal,
  required LibraryCatalog catalog,
  required SeriesId seriesId,
  required Iterable<LibraryEntry> selected,
  required bool Function() canRemove,
}) async {
  final ids = selected.map((entry) => entry.document.id).toSet();
  if (ids.isEmpty) return false;
  final confirmed = await cnConfirm(
    context,
    title: '删除本地副本？',
    message:
        '删除所选 ${ids.length} 个文件的漫笺管理副本，并解除已有的外部原文件引用。漫画原文件、书库记录、阅读进度和笔记会保留。',
    confirm: '删除本地副本',
    destructive: true,
  );
  if (!confirmed || !context.mounted || !canRemove()) return false;
  var deleted = 0, detached = 0, failed = 0;
  var inUse = false;
  for (final id in ids) {
    if (!context.mounted ||
        !canRemove() ||
        catalog.browseDocument(id)?.series.id != seriesId) {
      failed++;
      continue;
    }
    try {
      final result = await removal.remove(id);
      deleted += result.deletedFiles;
      detached += result.detachedFiles;
    } on LocalImportRemovalException catch (error) {
      if (error.code == 'notImported') continue;
      deleted += error.deletedFiles;
      detached += error.detachedFiles;
      inUse |= error.code == 'inUse';
      failed++;
    }
  }
  if (context.mounted) {
    final message = [
      if (deleted != 0) '已删除 $deleted 个本地副本。',
      if (detached != 0) '已清除 $detached 条本地来源记录。',
      if (failed != 0) '$failed 个文件的操作未完成。',
      if (inUse) '请先关闭正在打开或阅读的卷册。',
    ].join();
    _showBatchNotice(
      context,
      message.isEmpty ? '所选文件的本地来源已移除。' : message,
      failed == 0 ? CNNoticeKind.success : CNNoticeKind.warning,
    );
  }
  return failed == 0;
}

void _showBatchNotice(BuildContext context, String title, CNNoticeKind kind) {
  cnShowNotice(
    context,
    CNNotice(title: title, kind: kind),
    replaceCurrent: true,
  );
}
