import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// Source IDs remain unchanged in saved data; only their presentation is localised.
String editorialChapterSourceLabel(String source) => switch (source) {
  'native' => '文件目录',
  'manual' => '手动添加',
  'sidecar' => '外挂资料',
  'filename' => '文件名候选',
  'ocr-title' => '识别章节标题',
  'ocr-toc' => '识别目录页',
  _ => '其他来源',
};

class EditorialFieldGroup {
  const EditorialFieldGroup(this.title, this.description, this.fields);
  final String title, description;
  final List<EditorialField> fields;
}

/// Keep every field in exactly one group. Storage ownership is unchanged.
const editorialFieldGroups = [
  EditorialFieldGroup('系列资料', '系列名、原文名、作者与系列简介会在同系列内共享。', [
    EditorialField.seriesTitle,
    EditorialField.originalTitle,
    EditorialField.writer,
    EditorialField.seriesSummary,
  ]),
  EditorialFieldGroup('卷册与当前版本', '卷名、卷号与同卷各版本共享；版本、出版社和 ISBN 请按当前文件核对。', [
    EditorialField.title,
    EditorialField.number,
    EditorialField.edition,
    EditorialField.publisher,
    EditorialField.releaseDate,
    EditorialField.isbn,
    EditorialField.language,
    EditorialField.readingDirection,
    EditorialField.penciller,
    EditorialField.summary,
  ]),
  EditorialFieldGroup('日版发行参考', '纸书发行与电子版上线分别记录，不替换当前文件的出版信息。', [
    EditorialField.japanesePublisher,
    EditorialField.japaneseIsbn,
    EditorialField.japaneseReleaseDate,
    EditorialField.japaneseEbookReleaseDate,
  ]),
  EditorialFieldGroup('补充信息与来源', '别名、原始语言与来源链接保存在当前文件的整理资料中。', [
    EditorialField.aliases,
    EditorialField.originalLanguage,
    EditorialField.sourceLinks,
  ]),
];

class EditorialGuide extends StatelessWidget {
  const EditorialGuide({
    super.key,
    required this.title,
    required this.message,
    this.icon = CupertinoIcons.info_circle,
  });
  final String title, message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.accent.withValues(alpha: .18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: palette.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Explicit edit/read actions, with destructive and ordering actions secondary.
/// Row geometry stays stable when a pointer enters/leaves it.
class EditorialChapterRow extends StatelessWidget {
  const EditorialChapterRow({
    super.key,
    required this.chapter,
    required this.selecting,
    required this.selected,
    this.onSelected,
    this.onEdit,
    this.onOpen,
    this.onMoveUp,
    this.onMoveDown,
    this.onDelete,
  });
  final EditorialChapter chapter;
  final bool selecting, selected;
  final ValueChanged<bool?>? onSelected;
  final VoidCallback? onEdit, onOpen, onMoveUp, onMoveDown, onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final style = CNCompactWindowToolbar.buttonStyle(context);
    final title = chapter.displayTitle;
    final nested = chapter.parentId != null;
    return Material(
      color: selecting && selected ? palette.selected : Colors.transparent,
      shape: Border(bottom: BorderSide(color: palette.separator, width: .5)),
      child: InkWell(
        onTap: selecting
            ? onSelected == null
                  ? null
                  : () => onSelected!(!selected)
            : onEdit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (selecting)
                Semantics(
                  label: '选择章节：$title',
                  child: Checkbox.adaptive(
                    value: selected,
                    onChanged: onSelected,
                  ),
                )
              else
                Container(
                  width: 38,
                  constraints: const BoxConstraints(minHeight: 38),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${chapter.pageIndex + 1}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: nested ? 10 : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '文件第 ${chapter.pageIndex + 1} 页 · ${editorialChapterSourceLabel(chapter.source)}'
                        '${nested ? ' · 子章节' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              if (!selecting) ...[
                IconButton(
                  key: ValueKey('editorial-edit-${chapter.id}'),
                  tooltip: '编辑章节标题与起始页',
                  style: style,
                  onPressed: onEdit,
                  icon: const Icon(CupertinoIcons.pencil, size: 16),
                ),
                IconButton(
                  key: ValueKey('editorial-open-${chapter.id}'),
                  tooltip: '跳到章节',
                  style: style,
                  onPressed: onOpen,
                  icon: const Icon(CupertinoIcons.book, size: 16),
                ),
                CNPopupMenuButton<String>(
                  key: ValueKey('editorial-chapter-actions-${chapter.id}'),
                  tooltip: '章节更多操作',
                  style: style,
                  enabled: onEdit != null,
                  icon: const Icon(CupertinoIcons.ellipsis, size: 16),
                  onSelected: (value) {
                    switch (value) {
                      case 'up':
                        onMoveUp?.call();
                      case 'down':
                        onMoveDown?.call();
                      case 'delete':
                        onDelete?.call();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'up',
                      enabled: onMoveUp != null,
                      child: const Text('向上移动'),
                    ),
                    PopupMenuItem(
                      value: 'down',
                      enabled: onMoveDown != null,
                      child: const Text('向下移动'),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'delete',
                      enabled: onDelete != null,
                      child: Text(
                        '删除此章节…',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showEditorialHelp(BuildContext context, {required int section}) =>
    showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('如何整理这卷漫画'),
        maxWidth: 620,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            EditorialGuide(
              title: '编辑 → 核对 → 保存到书库',
              message: '修改先进入草稿。点击“保存到书库”后，阅读目录与资料才会更新；漫画原件不会被覆盖。',
            ),
            _HelpSection(
              title: '章节：告诉阅读器每章从哪一页开始',
              highlighted: section == 0,
              text:
                  '点击“当前页建章节”，填写标题和起始页；也可点击现有章节的铅笔修改。'
                  '页码使用文件中的第几张图，不是纸面印刷页码。\n'
                  '“从文件名找候选”和“文字识别”只产生待审核项；核对后才加入目录。'
                  '需要批量编号或删除时，先进入“选择章节”。',
            ),
            _HelpSection(
              title: '资料：先匹配，再逐项确认',
              highlighted: section == 1,
              text:
                  '点击“在线匹配单本资料”，选择来源与版本，检查 ISBN、卷号和出版社。'
                  '采用后仍要保存到书库。\n'
                  '“补全缺失资料”只使用已经缓存或文件内的候选，不会联网；'
                  '已有值和明确清空的字段不会自动覆盖。系列共享字段与本卷版本字段会分别注明。',
            ),
            _HelpSection(
              title: '文字识别：从页面提取候选文字',
              highlighted: section == 2,
              text:
                  '先打开原漫画，选取页面区域和语言后识别。识别结果可能出错，'
                  '请核对标题与实际文件起始页。当前设备不支持识别时，仍可手动编辑章节与资料。',
            ),
            const Divider(height: 24),
            const Text(
              '保存、草稿与文件写出不是同一件事',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              '关闭时可以保留本机草稿，稍后用“恢复草稿”继续；正式保存才进入书库记录。\n'
              '需要让资料跟随本地或网盘文件时，保存后使用“导入与导出 → 外挂资料与文件位置…”，'
              '明确选择写出位置。JSON 导出和 CBZ 新副本是独立操作，不会自动替换原件。',
              style: TextStyle(height: 1.5),
            ),
          ],
        ),
        actions: [
          CNDialogAction.primary(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('明白了'),
          ),
        ],
      ),
    );

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    required this.title,
    required this.text,
    required this.highlighted,
  });
  final String title, text;
  final bool highlighted;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: highlighted ? CNPalette.of(context).accent : null,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          text,
          style: TextStyle(
            height: 1.5,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
      ],
    ),
  );
}
