import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'light_novel_note_editor.dart';
import 'light_novel_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class LightNovelNotesList extends StatelessWidget {
  const LightNovelNotesList({
    super.key,
    required this.store,
    required this.notes,
    required this.onRead,
    required this.canRead,
    this.labelFor,
    this.emptyMessage,
  });

  final LightNovelStore store;
  final List<LightNovelTextNote> notes;
  final ValueChanged<LightNovelTextNote> onRead;
  final bool Function(LightNovelTextNote) canRead;
  final String Function(LightNovelTextNote)? labelFor;
  final String? emptyMessage;

  Future<void> _remove(BuildContext context, LightNovelTextNote note) async {
    if (!await cnConfirm(
          context,
          title: tr('删除这则文字笔记？'),
          message: tr('已摘录的原文与笔记将一起删除。'),
          confirm: tr('删除'),
          destructive: true,
        ) ||
        !context.mounted) {
      return;
    }
    try {
      store.removeNote(note.id);
    } catch (_) {
      if (context.mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('笔记未能删除，请重试。'), kind: CNNoticeKind.error),
          replaceCurrent: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    if (notes.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: CNEmptyState(
            icon: CNSystemSymbol(
              'note.text',
              fallback: CupertinoIcons.doc_text,
              size: 36,
              color: palette.textTertiary,
            ),
            title: tr('暂无文字笔记'),
            description: emptyMessage ?? tr('还没有文字笔记。阅读时选中一段文字，即可保存摘录或写下笔记。'),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: notes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final note = notes[index];
        final sourceAvailable = canRead(note);
        final label = labelFor?.call(note) ?? note.anchor.chapterTitle;
        return CNSurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (label.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    label,
                    style: CNTypography.bodySecondary.copyWith(
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              if (note.anchor.quote.isNotEmpty)
                Container(
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(width: 2.5, color: palette.accent),
                    ),
                  ),
                  child: SelectableText(
                    note.anchor.quote,
                    style: CNTypography.body.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              if (note.body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    note.body,
                    style: CNTypography.body.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              if (note.tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in note.tags) CNBadge(label: tag),
                    ],
                  ),
                ),
              if (!sourceAvailable)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    tr('原文件暂不可用或版本已变化，摘录仍保留。'),
                    style: CNTypography.caption.copyWith(
                      color: palette.textTertiary,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: sourceAvailable ? () => onRead(note) : null,
                    icon: const CNSystemSymbol(
                      'book',
                      fallback: CupertinoIcons.book,
                      size: 15,
                    ),
                    label: Text(tr('回到原文')),
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      IconButton(
                        tooltip: tr('复制摘录与笔记'),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(
                              text: [
                                label,
                                note.anchor.quote,
                                note.body,
                                if (note.tags.isNotEmpty)
                                  note.tags.map((tag) => '#$tag').join(' '),
                              ].where((text) => text.isNotEmpty).join('\n\n'),
                            ),
                          );
                          cnShowNotice(
                            context,
                            CNNotice(
                              title: tr('已复制摘录与笔记'),
                              kind: CNNoticeKind.success,
                            ),
                            replaceCurrent: true,
                          );
                        },
                        icon: CNSystemSymbol(
                          'doc.on.doc',
                          fallback: CupertinoIcons.doc_on_doc,
                          size: 16,
                          color: palette.textSecondary,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('编辑文字笔记'),
                        onPressed: store.enabled
                            ? () => editLightNovelNote(context, store, note)
                            : null,
                        icon: CNSystemSymbol(
                          'pencil',
                          fallback: CupertinoIcons.pencil,
                          size: 16,
                          color: palette.textSecondary,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('删除文字笔记'),
                        onPressed: store.enabled
                            ? () => _remove(context, note)
                            : null,
                        icon: CNSystemSymbol(
                          'trash',
                          fallback: CupertinoIcons.trash,
                          size: 16,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
