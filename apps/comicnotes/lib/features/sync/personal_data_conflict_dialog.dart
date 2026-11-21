import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../reviews/personal_review.dart';
import 'personal_data_sync_data.dart';

const personalDataUntrackedCorrectionsNotice =
    '较早的人工翻译校正仅保存在本机；请重新打开相应原页，确认来源后参加同步。';

/// The chosen version acknowledges exactly the candidates shown when the
/// dialog opened. Changes received while it is open require another review.
Future<void> showPersonalDataConflicts(
  BuildContext context,
  PersonalDataSyncData data, {
  bool parentSettings = false,
  bool Function()? canResolve,
}) async {
  while (context.mounted && data.conflicts.isNotEmpty) {
    final versions = List<PersonalDataVersion>.of(data.conflicts.first);
    final identity = versions.first;
    final token = data.store.token(identity.kind, identity.id);
    final title = '${_kindLabel(identity.kind)}同步冲突';
    const help = '各设备的修改和删除状态均已保留。核对完整内容后选择要继续使用的版本；稍后处理会保留全部候选。';
    final PersonalDataVersion? selected;
    if (CNNativeForms.available) {
      late final CNNativePanel panel;
      panel = CNNativePanel(
        title: title,
        parentSettings: parentSettings,
        items: [
          {'label': help},
          for (var index = 0; index < versions.length; index++) ...[
            {'type': 'heading', 'label': _heading(versions[index], index)},
            {'label': _details(versions[index])},
            if (_origin(versions[index]).isNotEmpty)
              {'label': '来源位置\n${_origin(versions[index])}'},
            {
              'type': 'button',
              'id': versions[index].key,
              'label': _choiceLabel(versions[index]),
            },
          ],
          {'type': 'button', 'id': 'defer', 'label': '稍后处理'},
        ],
        onAction: (id, _) => panel.close(id),
      );
      final key = await panel.show();
      selected = versions.where((row) => row.key == key).firstOrNull;
    } else {
      if (!context.mounted) return;
      selected = await showDialog<PersonalDataVersion>(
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
                          _heading(versions[index], index),
                          style: Theme.of(dialogContext).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        SelectableText(_details(versions[index])),
                        if (_origin(versions[index]).isNotEmpty)
                          ExpansionTile(
                            title: const Text('来源位置'),
                            tilePadding: EdgeInsets.zero,
                            childrenPadding: const EdgeInsets.only(bottom: 12),
                            expandedAlignment: Alignment.centerLeft,
                            children: [
                              SelectableText(_origin(versions[index])),
                            ],
                          ),
                        TextButton(
                          key: ValueKey(
                            'personal-conflict-${versions[index].key}',
                          ),
                          onPressed: () =>
                              Navigator.pop(dialogContext, versions[index]),
                          child: Text(_choiceLabel(versions[index])),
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
      await _alert(
        context,
        '暂时无法保存',
        '同步配置或资料正在更新，请稍后重新核对最新候选。',
        parentSettings,
      );
      return;
    }
    try {
      data.resolve(selected, expectedToken: token);
    } catch (error) {
      if (!context.mounted) return;
      await _alert(
        context,
        '未保存选择',
        error is PersonalDataConflictException
            ? '候选已在别处更新，请重新打开并核对最新内容。各个版本仍已保留。'
            : '无法保存个人资料，已保留各个版本，请稍后重试。',
        parentSettings,
      );
      return;
    }
  }
}

Future<void> _alert(
  BuildContext context,
  String title,
  String message,
  bool parentSettings,
) => cnAlert<void>(
  context,
  title: title,
  message: message,
  parentSettings: parentSettings,
  actions: [const CNAlertAction(label: '完成', isCancel: true)],
);

String _kindLabel(String kind) => switch (kind) {
  'personal-review' => '个人评价',
  'vocabulary' => '词汇收藏',
  'translation-correction' => '人工翻译校正',
  _ => '个人资料',
};

String _choiceLabel(PersonalDataVersion row) =>
    row.deleted ? '保留删除状态' : '保留这个版本';

String _heading(PersonalDataVersion row, int index) {
  final label = row.deleted
      ? '已删除'
      : row.kind == 'vocabulary'
      ? row.value!['term'] as String
      : row.kind == 'personal-review'
      ? (jsonDecode(row.id) as List).first == 'series'
            ? '系列评价'
            : '单本评价'
      : '人工校正';
  return '版本 ${index + 1} · $label';
}

String _details(PersonalDataVersion row) {
  final value = row.value;
  final rawTime = value?['updatedAt'];
  final updated = rawTime is String
      ? DateTime.tryParse(rawTime) ?? row.updatedAt
      : row.updatedAt;
  final fields = <String>[
    if (updated.millisecondsSinceEpoch != 0) '修改时间 · ${_date(updated)}',
  ];
  if (value == null) {
    fields.add(row.kind == 'personal-review' ? '此版本已清除评分和短评。' : '此版本已删除该记录。');
    return fields.join('\n\n');
  }
  switch (row.kind) {
    case 'personal-review':
      fields.add(
        '评分\n${personalRatingLabel((value['rating'] as num?)?.toDouble())}',
      );
      fields.add('短评\n${_text(value['comment'], empty: '短评为空')}');
    case 'vocabulary':
      const labels = {
        'term': '词汇',
        'context': '原文上下文',
        'translation': '译文',
        'reading': '读音',
        'dictionaryForm': '原形',
        'partOfSpeech': '词性',
        'explanation': '释义',
        'example': '例句',
        'notes': '我的备注',
      };
      for (final entry in labels.entries) {
        fields.add('${entry.value}\n${_text(value[entry.key], empty: '未填写')}');
      }
      if (value['textSource'] case final Map source) {
        if (source['bookTitle'] case final String book when book.isNotEmpty) {
          fields.add('书名\n$book');
        }
        if (source['chapterTitle'] case final String chapter
            when chapter.isNotEmpty) {
          fields.add('章节\n$chapter');
        }
        if (source['quote'] case final String quote when quote.isNotEmpty) {
          fields.add('原文摘录\n$quote');
        }
      }
    case 'translation-correction':
      final block = value['block'] as Map;
      fields.add('识别原文\n${_text(block['text'], empty: '原文为空')}');
      fields.add('人工原文校正\n${_correction(value['sourceCorrection'])}');
      fields.add('人工译文\n${_correction(value['translationCorrection'])}');
  }
  return fields.join('\n\n');
}

String _origin(PersonalDataVersion row) {
  final value = row.value;
  if (row.kind == 'personal-review') {
    final identity = jsonDecode(row.id) as List;
    return '${identity.first == 'series' ? '系列' : '单本'}标识 · ${identity[1]}';
  }
  final fields = <String>[];
  if (row.kind == 'translation-correction') {
    final identity = jsonDecode(row.id) as List;
    fields.add('文档标识 · ${identity[0]}');
    fields.add('页面标识 · ${identity[1]}');
  } else {
    if (value?['documentId'] case final String document) {
      fields.add('文档标识 · $document');
    }
    if (value?['pageIndex'] case final int page) fields.add('页码 · ${page + 1}');
    if (value?['textSource'] case final Map source) {
      if (source['href'] case final String href) fields.add('章节位置 · $href');
      if (source['cfi'] case final String cfi) fields.add('段落位置 · $cfi');
    }
  }
  final block = value?['block'];
  final region = block is Map ? block['region'] : value?['region'];
  if (region is Map) {
    String edge(String name) =>
        ((region[name] as num) * 100).toStringAsFixed(1);
    fields.add(
      '页面区域 · 左 ${edge('left')}%、上 ${edge('top')}%、右 ${edge('right')}%、下 ${edge('bottom')}%',
    );
  }
  return fields.join('\n');
}

String _correction(Object? value) =>
    value == null ? '未校正' : _text(value, empty: '已清空');

String _text(Object? value, {required String empty}) =>
    value is String && value.isNotEmpty ? value : empty;

String _date(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}
