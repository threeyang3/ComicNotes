import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../reviews/personal_review.dart';
import 'personal_data_sync_data.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get personalDataUntrackedCorrectionsNotice =>
    tr('较早的人工翻译校正仅保存在本机；请重新打开相应原页，确认来源后参加同步。');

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
    final title = trf('{kind}同步冲突', {'kind': _kindLabel(identity.kind)});
    final help = tr('各设备的修改和删除状态均已保留。核对完整内容后选择要继续使用的版本；稍后处理会保留全部候选。');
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
              {
                'label': trf('来源位置\n{index}', {
                  'index': _origin(versions[index]),
                }),
              },
            {
              'type': 'button',
              'id': versions[index].key,
              'label': _choiceLabel(versions[index]),
            },
          ],
          {'type': 'button', 'id': 'defer', 'label': tr('稍后处理')},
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
                          _heading(versions[index], index),
                          style: Theme.of(dialogContext).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        SelectableText(_details(versions[index])),
                        if (_origin(versions[index]).isNotEmpty)
                          ExpansionTile(
                            title: Text(tr('来源位置')),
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
              child: Text(tr('稍后处理')),
            ),
          ],
        ),
      );
    }
    if (selected == null || !context.mounted) return;
    if (canResolve?.call() == false) {
      await _alert(
        context,
        tr('暂时无法保存'),
        tr('同步配置或资料正在更新，请稍后重新核对最新候选。'),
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
        tr('未保存选择'),
        error is PersonalDataConflictException
            ? tr('候选已在别处更新，请重新打开并核对最新内容。各个版本仍已保留。')
            : tr('无法保存个人资料，已保留各个版本，请稍后重试。'),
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
  actions: [CNAlertAction(label: tr('完成'), isCancel: true)],
);

String _kindLabel(String kind) => switch (kind) {
  'personal-review' => tr('个人评价'),
  'vocabulary' => tr('词汇收藏'),
  'translation-correction' => tr('人工翻译校正'),
  _ => tr('个人资料'),
};

String _choiceLabel(PersonalDataVersion row) =>
    row.deleted ? tr('保留删除状态') : tr('保留这个版本');

String _heading(PersonalDataVersion row, int index) {
  final label = row.deleted
      ? tr('已删除')
      : row.kind == 'vocabulary'
      ? row.value!['term'] as String
      : row.kind == 'personal-review'
      ? (jsonDecode(row.id) as List).first == 'series'
            ? tr('系列评价')
            : tr('单本评价')
      : tr('人工校正');
  return trf('版本 {index} · {label}', {'index': index + 1, 'label': label});
}

String _details(PersonalDataVersion row) {
  final value = row.value;
  final rawTime = value?['updatedAt'];
  final updated = rawTime is String
      ? DateTime.tryParse(rawTime) ?? row.updatedAt
      : row.updatedAt;
  final fields = <String>[
    if (updated.millisecondsSinceEpoch != 0)
      trf('修改时间 · {updated}', {'updated': _date(updated)}),
  ];
  if (value == null) {
    fields.add(
      row.kind == 'personal-review' ? tr('此版本已清除评分和短评。') : tr('此版本已删除该记录。'),
    );
    return fields.join('\n\n');
  }
  switch (row.kind) {
    case 'personal-review':
      fields.add(
        trf('评分\n{toDouble}', {
          'toDouble': personalRatingLabel(
            (value['rating'] as num?)?.toDouble(),
          ),
        }),
      );
      fields.add(
        trf('短评\n{empty}', {
          'empty': _text(value['comment'], empty: tr('短评为空')),
        }),
      );
    case 'vocabulary':
      final labels = {
        'term': tr('词汇'),
        'context': tr('原文上下文'),
        'translation': tr('译文'),
        'reading': tr('读音'),
        'dictionaryForm': tr('原形'),
        'partOfSpeech': tr('词性'),
        'explanation': tr('释义'),
        'example': tr('例句'),
        'notes': tr('我的备注'),
      };
      for (final entry in labels.entries) {
        fields.add(
          trf('{entryValue}\n{empty}', {
            'entryValue': entry.value,
            'empty': _text(value[entry.key], empty: tr('未填写')),
          }),
        );
      }
      if (value['textSource'] case final Map source) {
        if (source['bookTitle'] case final String book when book.isNotEmpty) {
          fields.add(trf('书名\n{book}', {'book': book}));
        }
        if (source['chapterTitle'] case final String chapter
            when chapter.isNotEmpty) {
          fields.add(trf('章节\n{chapter}', {'chapter': chapter}));
        }
        if (source['quote'] case final String quote when quote.isNotEmpty) {
          fields.add(trf('原文摘录\n{quote}', {'quote': quote}));
        }
      }
    case 'translation-correction':
      final block = value['block'] as Map;
      fields.add(
        trf('识别原文\n{empty}', {
          'empty': _text(block['text'], empty: tr('原文为空')),
        }),
      );
      fields.add(
        trf('人工原文校正\n{sourceCorrection}', {
          'sourceCorrection': _correction(value['sourceCorrection']),
        }),
      );
      fields.add(
        trf('人工译文\n{translationCorrection}', {
          'translationCorrection': _correction(value['translationCorrection']),
        }),
      );
  }
  return fields.join('\n\n');
}

String _origin(PersonalDataVersion row) {
  final value = row.value;
  if (row.kind == 'personal-review') {
    final identity = jsonDecode(row.id) as List;
    return trf('{series}标识 · {identity}', {
      'series': identity.first == 'series' ? tr('系列') : tr('单本'),
      'identity': identity[1],
    });
  }
  final fields = <String>[];
  if (row.kind == 'translation-correction') {
    final identity = jsonDecode(row.id) as List;
    fields.add(trf('文档标识 · {identity}', {'identity': identity[0]}));
    fields.add(trf('页面标识 · {identity}', {'identity': identity[1]}));
  } else {
    if (value?['documentId'] case final String document) {
      fields.add(trf('文档标识 · {document}', {'document': document}));
    }
    if (value?['pageIndex'] case final int page) {
      fields.add(trf('页码 · {page}', {'page': page + 1}));
    }
    if (value?['textSource'] case final Map source) {
      if (source['href'] case final String href) {
        fields.add(trf('章节位置 · {href}', {'href': href}));
      }
      if (source['cfi'] case final String cfi) {
        fields.add(trf('段落位置 · {cfi}', {'cfi': cfi}));
      }
    }
  }
  final block = value?['block'];
  final region = block is Map ? block['region'] : value?['region'];
  if (region is Map) {
    String edge(String name) =>
        ((region[name] as num) * 100).toStringAsFixed(1);
    fields.add(
      trf('页面区域 · 左 {left}%、上 {top}%、右 {right}%、下 {bottom}%', {
        'left': edge('left'),
        'top': edge('top'),
        'right': edge('right'),
        'bottom': edge('bottom'),
      }),
    );
  }
  return fields.join('\n');
}

String _correction(Object? value) =>
    value == null ? tr('未校正') : _text(value, empty: tr('已清空'));

String _text(Object? value, {required String empty}) =>
    value is String && value.isNotEmpty ? value : empty;

String _date(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}
