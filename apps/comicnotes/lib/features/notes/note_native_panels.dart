import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';

import 'note_editor.dart';

/// Values shared by the inline workspace and its AppKit filter sheet.
class NoteFilterValues {
  const NoteFilterValues({
    this.scope = 'all',
    this.kind = 'all',
    this.sort = 'updatedAt',
    this.tagMatch = 'all',
    this.reviewStatus = 'all',
    this.reference,
    this.page,
    this.tags = const [],
  });

  final String scope, kind, sort, tagMatch, reviewStatus;
  final String? reference, page;
  final List<String> tags;
}

class NoteFilterPage {
  const NoteFilterPage({required this.id, required this.label});
  final String id, label;
}

class NoteFilterSource {
  const NoteFilterSource({
    required this.id,
    required this.title,
    this.pages = const [],
  });
  final String id, title;
  final List<NoteFilterPage> pages;
}

Future<void> showNativeNoteFilters({
  required NoteFilterValues values,
  required List<NoteFilterSource> sources,
  required List<String> recentTags,
  required ValueChanged<NoteFilterValues> onChanged,
  required VoidCallback onClear,
}) async {
  var current = values;
  late CNNativePanel panel;

  NoteFilterSource? source() =>
      sources.where((source) => source.id == current.reference).firstOrNull;

  Map<String, Object?> choice(
    String id,
    String label,
    String value,
    Map<String, String> options,
  ) => {
    'type': 'choice',
    'id': id,
    'label': label,
    'value': value,
    'options': [
      for (final entry in options.entries)
        {'value': entry.key, 'label': entry.value},
    ],
  };

  List<Map<String, Object?>> items() {
    final reference = source();
    return [
      {'type': 'heading', 'label': tr('来源')},
      choice('scope', tr('来源范围'), current.scope, {
        'all': tr('全部'),
        'series': tr('当前作品'),
        'volume': tr('当前卷'),
        'page': tr('当前页'),
      }),
      if (current.scope != 'all') ...[
        if (sources.isNotEmpty)
          choice('reference', tr('参考出处'), current.reference ?? '', {
            if (current.reference == null) '': tr('请选择参考出处'),
            for (final source in sources) source.id: source.title,
          })
        else
          {'label': tr('书库中还没有可供筛选的作品。')},
        if (current.scope == 'page')
          if (reference != null && reference.pages.isNotEmpty)
            choice('page', tr('页面'), current.page ?? '', {
              if (!reference.pages.any((page) => page.id == current.page))
                current.page ?? '': tr('请选择页面'),
              for (final page in reference.pages) page.id: page.label,
            })
          else
            {'label': tr('在笔记详情的更多操作中选择「仅看此页的笔记」。')},
      ],
      {'type': 'heading', 'label': tr('内容')},
      choice('kind', tr('内容类型'), current.kind, {
        'all': tr('全部类型'),
        'region': tr('区域摘录'),
        'pageNote': tr('整页笔记与点批注'),
        if (current.kind == 'bookmark') 'bookmark': tr('旧视图的页面书签'),
      }),
      choice('reviewStatus', tr('整理状态'), current.reviewStatus, {
        'all': tr('全部状态'),
        'inbox': tr('待整理'),
        'organized': tr('已整理'),
      }),
      choice('sort', tr('排序'), current.sort, {
        'updatedAt': tr('最近更新'),
        'createdAt': tr('最近创建'),
        'readingOrder': tr('作品内阅读顺序'),
      }),
      {'type': 'heading', 'label': tr('标签')},
      choice('tagMatch', tr('标签匹配方式'), current.tagMatch, {
        'all': tr('同时包含所有标签'),
        'any': tr('包含任意标签'),
      }),
      {'label': current.tags.isEmpty ? tr('未限定标签') : current.tags.join('、')},
      {'type': 'button', 'id': 'tags', 'label': tr('选择筛选标签…')},
      {'type': 'button', 'id': 'clear', 'label': tr('清除筛选')},
    ];
  }

  panel = CNNativePanel(
    title: tr('筛选笔记'),
    glassBackground: true,
    items: items(),
    onAction: (id, value) async {
      if (id == 'clear') {
        current = NoteFilterValues(
          reference: current.reference,
          page: current.page,
        );
        onClear();
        await panel.update(items());
        return;
      }
      if (id == 'tags') {
        final result = await CNNativeForms.show(
          title: tr('筛选标签'),
          message: tr('输入标签，用逗号分隔。清空后查看全部标签。'),
          submit: tr('应用筛选'),
          inlineTitle: true,
          fields: [_tagField(current.tags.join(', '), recentTags)],
        );
        if (result == null) return;
        current = NoteFilterValues(
          scope: current.scope,
          kind: current.kind,
          sort: current.sort,
          tagMatch: current.tagMatch,
          reviewStatus: current.reviewStatus,
          reference: current.reference,
          page: current.page,
          tags: parseNoteTags(result['tags'] as String? ?? ''),
        );
      } else {
        if (value is! String) return;
        if (id == 'page' &&
            !(source()?.pages.any((page) => page.id == value) ?? false)) {
          return;
        }
        var reference = current.reference;
        var page = current.page;
        if (id == 'reference') {
          final selected = sources
              .where((source) => source.id == value)
              .firstOrNull;
          if (selected == null) return;
          reference = selected.id;
          // Page identities belong to their source. Never retain a page from
          // another volume when the reference changes.
          page = selected.pages.firstOrNull?.id;
        } else if (id == 'scope' &&
            value != current.scope &&
            reference == null &&
            sources.isNotEmpty) {
          reference = sources.first.id;
          page = sources.first.pages.firstOrNull?.id;
        }
        current = NoteFilterValues(
          scope: id == 'scope' ? value : current.scope,
          kind: id == 'kind' ? value : current.kind,
          sort: id == 'sort' ? value : current.sort,
          tagMatch: id == 'tagMatch' ? value : current.tagMatch,
          reviewStatus: id == 'reviewStatus' ? value : current.reviewStatus,
          reference: reference,
          page: id == 'page' ? value : page,
          tags: current.tags,
        );
      }
      onChanged(current);
      await panel.update(items());
    },
  );
  await panel.show();
}

Future<List<String>?> showNativeBatchNoteTags({
  required NoteTagOperation operation,
  required int count,
  required List<String> recentTags,
}) async {
  final label = switch (operation) {
    NoteTagOperation.add => tr('添加标签'),
    NoteTagOperation.remove => tr('移除标签'),
    NoteTagOperation.replace => tr('替换全部标签'),
  };
  final explanation = switch (operation) {
    NoteTagOperation.add => tr('原有标签会保留，只添加下方标签。'),
    NoteTagOperation.remove => tr('只移除下方标签，其他标签会保留。'),
    NoteTagOperation.replace => tr('原有全部标签会被替换；留空将清空标签。'),
  };
  final result = await CNNativeForms.show(
    title: label,
    message: trf('已选 {count} 则笔记。{explanation}', {
      'count': count,
      'explanation': explanation,
    }),
    submit: label,
    destructive: operation == NoteTagOperation.replace,
    inlineTitle: true,
    fields: [_tagField('', recentTags)],
  );
  return result == null ? null : parseNoteTags(result['tags'] as String? ?? '');
}

Map<String, Object?> _tagField(String value, List<String> suggestions) => {
  'id': 'tags',
  'type': 'tags',
  'label': tr('标签'),
  'value': value,
  'placeholder': tr('输入标签，用逗号分隔'),
  'suggestions': suggestions,
};
