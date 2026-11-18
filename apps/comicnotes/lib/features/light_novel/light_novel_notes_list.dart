import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'light_novel_note_editor.dart';
import 'light_novel_store.dart';

class LightNovelNotesList extends StatelessWidget {
  const LightNovelNotesList({
    super.key,
    required this.store,
    required this.notes,
    required this.onRead,
    required this.canRead,
    this.labelFor,
    this.emptyMessage = '还没有文字笔记。阅读时选中一段文字，即可保存摘录或写下笔记。',
  });

  final LightNovelStore store;
  final List<LightNovelTextNote> notes;
  final ValueChanged<LightNovelTextNote> onRead;
  final bool Function(LightNovelTextNote) canRead;
  final String Function(LightNovelTextNote)? labelFor;
  final String emptyMessage;

  Future<void> _remove(BuildContext context, LightNovelTextNote note) async {
    if (!await cnConfirm(
          context,
          title: '删除这则文字笔记？',
          message: '已摘录的原文与笔记将一起删除。',
          confirm: '删除',
          destructive: true,
        ) ||
        !context.mounted) {
      return;
    }
    try {
      store.removeNote(note.id);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('笔记未能删除，请重试。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(emptyMessage, textAlign: TextAlign.center),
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
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (label.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                if (note.anchor.quote.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.only(left: 12),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          width: 3,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                    child: SelectableText(note.anchor.quote),
                  ),
                if (note.body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SelectableText(note.body),
                  ),
                if (note.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tag in note.tags)
                          Chip(
                            label: Text(tag),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                if (!sourceAvailable)
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                      '原文件暂不可用或版本已变化，摘录仍保留。',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: sourceAvailable ? () => onRead(note) : null,
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: const Text('回到原文'),
                    ),
                    IconButton(
                      tooltip: '复制摘录与笔记',
                      onPressed: () => Clipboard.setData(
                        ClipboardData(
                          text: [
                            label,
                            note.anchor.quote,
                            note.body,
                            if (note.tags.isNotEmpty)
                              note.tags.map((tag) => '#$tag').join(' '),
                          ].where((text) => text.isNotEmpty).join('\n\n'),
                        ),
                      ),
                      icon: const Icon(Icons.copy_outlined, size: 18),
                    ),
                    IconButton(
                      tooltip: '编辑文字笔记',
                      onPressed: store.enabled
                          ? () => editLightNovelNote(context, store, note)
                          : null,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                    ),
                    IconButton(
                      tooltip: '删除文字笔记',
                      onPressed: store.enabled
                          ? () => _remove(context, note)
                          : null,
                      icon: const Icon(Icons.delete_outline, size: 18),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
