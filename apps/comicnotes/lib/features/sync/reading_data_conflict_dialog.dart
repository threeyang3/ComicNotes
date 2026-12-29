import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'epub_study_sync_data.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
        ? tr('文字笔记')
        : tr('EPUB 书签');
    final title = trf('{kind}同步冲突', {'kind': kind});
    final help = tr('各设备的修改均已保留。核对完整内容后选择要继续使用的版本；稍后处理会保留所有版本。');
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
              'label': trf('版本 {index} · {index2}', {
                'index': index + 1,
                'index2': _label(versions[index]),
              }),
            },
            {'label': _details(versions[index])},
            {
              'type': 'button',
              'id': versions[index].key,
              'label': versions[index].deleted ? tr('保留删除状态') : tr('保留这个版本'),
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
          scrollable: false,
          title: Text(title),
          content: SizedBox(
            width: 600,
            height: (MediaQuery.sizeOf(dialogContext).height * 0.6).clamp(
              220.0,
              460.0,
            ),
            child: ListView(
              children: [
                Text(help),
                for (var index = 0; index < versions.length; index++)
                  Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trf('版本 {index} · {index2}', {
                            'index': index + 1,
                            'index2': _label(versions[index]),
                          }),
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
                            versions[index].deleted
                                ? tr('保留删除状态')
                                : tr('保留这个版本'),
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
              child: Text(tr('稍后处理')),
            ),
          ],
        ),
      );
    }
    if (selected == null || !context.mounted) return;
    if (canResolve?.call() == false) {
      await cnAlert<void>(
        context,
        title: tr('正在同步'),
        message: tr('请等待本次同步完成，再检查阅读资料的最新版本。'),
        parentSettings: parentSettings,
        actions: [CNAlertAction(label: tr('完成'), isCancel: true)],
      );
      return;
    }
    try {
      data.resolve(selected, expectedKeys: expectedKeys);
    } catch (error) {
      if (!context.mounted) return;
      await cnAlert<void>(
        context,
        title: tr('未保存选择'),
        message: error is StateError
            ? error.message
            : tr('无法保存阅读资料，已保留各个版本，请稍后重试。'),
        parentSettings: parentSettings,
        actions: [CNAlertAction(label: tr('完成'), isCancel: true)],
      );
      return;
    }
  }
}

String _label(ReadingDataVersion row) {
  if (row.deleted) return tr('已删除');
  if (row.identity.kind == 'epub-bookmark') {
    return row.value!['title'] as String;
  }
  final anchor = row.value!['anchor'] as Map;
  final title = anchor['chapterTitle'] as String;
  return title.isEmpty ? tr('文字笔记') : title;
}

String _details(ReadingDataVersion row) {
  final time = row.updatedAt.toLocal().toString();
  if (row.deleted) return trf('{time}\n此版本已删除该记录。', {'time': time});
  if (row.identity.kind == 'epub-bookmark') {
    final location = row.value!['location'] as Map;
    return trf('{time}\n{title}\n第 {int} 节', {
      'time': time,
      'title': row.value!['title'],
      'int': (location['spineIndex'] as int) + 1,
    });
  }
  final anchor = row.value!['anchor'] as Map;
  final quote = anchor['quote'] as String;
  final body = row.value!['body'] as String;
  final tags = (row.value!['tags'] as List).cast<String>();
  return [
    time,
    if (quote.isNotEmpty) trf('摘录\n{quote}', {'quote': quote}),
    if (body.isNotEmpty) trf('笔记\n{body}', {'body': body}),
    if (tags.isNotEmpty) trf('标签 · {join}', {'join': tags.join(' · ')}),
  ].join('\n\n');
}
