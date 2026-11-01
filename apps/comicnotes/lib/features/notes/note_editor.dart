import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';

class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, required this.note});
  final Annotation note;
  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _body = TextEditingController(text: widget.note.body);
  late final _tags = TextEditingController(text: widget.note.tags.join(', '));
  @override
  void dispose() {
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('编辑笔记'),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _body,
              autofocus: true,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(labelText: '笔记正文'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: '标签',
                hintText: '用逗号分隔',
              ),
            ),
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
        onPressed: () => Navigator.pop(
          context,
          Annotation.fromJson({
            ...widget.note.toJson(),
            'body': _body.text.trim(),
            'tags': _tags.text
                .split(RegExp('[,，]'))
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toSet()
                .toList(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        ),
        child: const Text('保存'),
      ),
    ],
  );
}

Future<Annotation?> editNote(BuildContext context, Annotation note) async {
  if (!CNNativeForms.available) {
    return showDialog<Annotation>(
      context: context,
      builder: (_) => NoteEditor(note: note),
    );
  }
  final values = await CNNativeForms.show(
    title: '编辑笔记',
    message: note.pageIndex == null ? '' : '第 ${note.pageIndex! + 1} 页',
    fields: [
      {'id': 'body', 'label': '笔记正文', 'value': note.body, 'multiline': true},
      {'id': 'tags', 'label': '标签（用逗号分隔）', 'value': note.tags.join(', ')},
    ],
  );
  if (values == null) return null;
  return Annotation.fromJson({
    ...note.toJson(),
    'body': values['body'],
    'tags': (values['tags'] as String)
        .split(RegExp('[,，]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList(),
    'updatedAt': DateTime.now().toUtc().toIso8601String(),
  });
}
