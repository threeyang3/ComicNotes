import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'epub_study_sync_data.dart';

/// Every concurrent version remains stored until the user chooses one. A
/// cancelled dialog never resolves a conflict or silently restores a deletion.
Future<void> showReadingDataConflicts(
  BuildContext context,
  EpubStudySyncData data, {
  bool parentSettings = false,
  bool Function()? canResolve,
}) async {
  while (context.mounted && data.conflicts.isNotEmpty) {
    final versions = data.conflicts.first;
    final expectedKeys = Set<String>.unmodifiable(
      versions.map((row) => row.key),
    );
    final kind = versions.first.identity.kind == 'text-note'
        ? '文字笔记'
        : 'EPUB 书签';
    final title = '$kind同步冲突';
    const help = '各设备的修改均已保留。核对完整内容后选择要继续使用的版本；稍后处理会保留所有版本。';
    final ReadingDataVersion? selected;
    if (CNNativeForms.available) {
      late final CNNativePanel panel;
      panel = CNNativePanel(
        title: title,
        parentSettings: parentSettings,
        items: [
          {'label': help},
          for (var index = 0; index < versions.length; index++) ...[
            {
              'type': 'heading',
              'label': '版本 ${index + 1} · ${_label(versions[index])}',
            },
            {'label': _details(versions[index])},
            {
              'type': 'button',
              'id': versions[index].key,
              'label': versions[index].deleted ? '保留删除状态' : '保留这个版本',
            },
          ],
        ],
        onAction: (id, _) => panel.close(id),
      );
      final choice = await panel.show();
      selected = versions.where((row) => row.key == choice).firstOrNull;
    } else {
      if (!context.mounted) return;
      selected = await showDialog<ReadingDataVersion>(
        context: context,
        builder: (dialogContext) => CNDialog(
          title: Text(title),
          content: SizedBox(
            width: 600,
            height: 460,
            child: ListView(
              children: [
                const Text(help),
                for (var index = 0; index < versions.length; index++)
                  Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '版本 ${index + 1} · ${_label(versions[index])}',
                          style: Theme.of(dialogContext).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        SelectableText(_details(versions[index])),
                        TextButton(
                          key: ValueKey(
                            'reading-conflict-${versions[index].key}',
                          ),
                          onPressed: () =>
                              Navigator.pop(dialogContext, versions[index]),
                          child: Text(
                            versions[index].deleted ? '保留删除状态' : '保留这个版本',
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('稍后处理'),
            ),
          ],
        ),
      );
    }
    if (selected == null || !context.mounted) return;
    if (canResolve?.call() == false) {
      await cnAlert<void>(
        context,
        title: '正在同步',
        message: '请等待本次同步完成，再检查阅读资料的最新版本。',
        parentSettings: parentSettings,
        actions: [const CNAlertAction(label: '完成', isCancel: true)],
      );
      return;
    }
    try {
      data.resolve(selected, expectedKeys: expectedKeys);
    } catch (error) {
      if (!context.mounted) return;
      await cnAlert<void>(
        context,
        title: '未保存选择',
        message: error is StateError
            ? error.message
            : '无法保存阅读资料，已保留各个版本，请稍后重试。',
        parentSettings: parentSettings,
        actions: [const CNAlertAction(label: '完成', isCancel: true)],
      );
      return;
    }
  }
}

String _label(ReadingDataVersion row) {
  if (row.deleted) return '已删除';
  if (row.identity.kind == 'epub-bookmark') {
    return row.value!['title'] as String;
  }
  final anchor = row.value!['anchor'] as Map;
  final title = anchor['chapterTitle'] as String;
  return title.isEmpty ? '文字笔记' : title;
}

String _details(ReadingDataVersion row) {
  final time = row.updatedAt.toLocal().toString();
  if (row.deleted) return '$time\n此版本已删除该记录。';
  if (row.identity.kind == 'epub-bookmark') {
    final location = row.value!['location'] as Map;
    return '$time\n${row.value!['title']}\n第 ${(location['spineIndex'] as int) + 1} 节';
  }
  final anchor = row.value!['anchor'] as Map;
  final quote = anchor['quote'] as String;
  final body = row.value!['body'] as String;
  final tags = (row.value!['tags'] as List).cast<String>();
  return [
    time,
    if (quote.isNotEmpty) '摘录\n$quote',
    if (body.isNotEmpty) '笔记\n$body',
    if (tags.isNotEmpty) '标签 · ${tags.join(' · ')}',
  ].join('\n\n');
}
