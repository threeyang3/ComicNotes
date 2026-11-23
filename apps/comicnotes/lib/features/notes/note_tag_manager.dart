import 'package:comicnotes_design/comicnotes_design.dart';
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
    final query = _search.text.trim().toLowerCase();
    final tags =
        widget.counts.keys
            .where((tag) => tag.toLowerCase().contains(query))
            .toList()
          ..sort();
    return CNDialog(
      title: const Text('标签管理'),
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
                  hintText: '搜索笔记标签',
                  prefixIcon: const Icon(CupertinoIcons.search, size: 16),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除笔记标签搜索',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(CupertinoIcons.xmark, size: 14),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                query.isEmpty
                    ? '${widget.counts.length} 个笔记标签'
                    : '${tags.length} 个匹配标签',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (tags.isEmpty) const Text('没有找到匹配的笔记标签'),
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
                decoration: const InputDecoration(labelText: '原标签（多个用逗号分隔）'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('manage-tags-to'),
                controller: _to,
                decoration: const InputDecoration(labelText: '目标标签'),
              ),
              const SizedBox(height: 12),
              const Text('一个原标签用于重命名，多个原标签合并为目标标签。其他标签保留。'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, [_from.text, _to.text]),
          child: const Text('应用'),
        ),
      ],
    );
  }
}
