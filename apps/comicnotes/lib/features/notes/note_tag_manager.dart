import 'package:flutter/material.dart';

class NoteTagManager extends StatefulWidget {
  const NoteTagManager({super.key, required this.counts});
  final Map<String, int> counts;
  @override
  State<NoteTagManager> createState() => _NoteTagManagerState();
}

class _NoteTagManagerState extends State<NoteTagManager> {
  final _from = TextEditingController(), _to = TextEditingController();
  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('标签管理'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              (widget.counts.keys.toList()..sort())
                  .map((tag) => '$tag（${widget.counts[tag]}）')
                  .join('、'),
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
