import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'note_editor.dart' show parseNoteTags;

class NoteTagManager extends StatefulWidget {
  const NoteTagManager({super.key, required this.counts});
  final Map<String, int> counts;
  @override
  State<NoteTagManager> createState() => _NoteTagManagerState();
}

class _NoteTagManagerState extends State<NoteTagManager> {
  final _from = TextEditingController(), _to = TextEditingController();
  final _search = TextEditingController();
  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = japaneseSearchKey(_search.text.trim());
    final tags =
        widget.counts.keys
            .where(
              (tag) => query.isEmpty || japaneseSearchKey(tag).contains(query),
            )
            .toList()
          ..sort();
    return CNDialog(
      title: Text(tr('标签管理')),
      scrollable: false,
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('note-tag-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: tr('搜索笔记标签'),
                  prefixIcon: const Icon(CupertinoIcons.search, size: 16),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: tr('清除笔记标签搜索'),
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(CupertinoIcons.xmark, size: 14),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                query.isEmpty
                    ? trf('{count} 个笔记标签', {'count': widget.counts.length})
                    : trf('{count} 个匹配标签', {'count': tags.length}),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (tags.isEmpty) Text(tr('没有找到匹配的笔记标签')),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in tags)
                    ActionChip(
                      label: Text('$tag（${widget.counts[tag]}）'),
                      onPressed: () {
                        _from.text = {
                          ...parseNoteTags(_from.text),
                          tag,
                        }.join(', ');
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('manage-tags-from'),
                controller: _from,
                decoration: InputDecoration(labelText: tr('原标签（多个用逗号分隔）')),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('manage-tags-to'),
                controller: _to,
                decoration: InputDecoration(labelText: tr('目标标签')),
              ),
              const SizedBox(height: 12),
              Text(tr('一个原标签用于重命名，多个原标签合并为目标标签。其他标签保留。')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, [_from.text, _to.text]),
          child: Text(tr('应用')),
        ),
      ],
    );
  }
}
