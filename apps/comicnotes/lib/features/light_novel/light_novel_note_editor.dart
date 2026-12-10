import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'light_novel_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef LightNovelNoteDraft = ({String body, List<String> tags});

Future<LightNovelNoteDraft?> showLightNovelNoteEditor(
  BuildContext context, {
  required String quote,
  String body = '',
  List<String> tags = const [],
  String? title,
  void Function(LightNovelNoteDraft)? onSave,
}) => showDialog<LightNovelNoteDraft>(
  context: context,
  builder: (_) => _NoteDialog(
    quote: quote,
    body: body,
    tags: tags,
    title: title ?? tr('添加文字笔记'),
    onSave: onSave,
  ),
);

Future<void> editLightNovelNote(
  BuildContext context,
  LightNovelStore store,
  LightNovelTextNote note,
) async {
  await showLightNovelNoteEditor(
    context,
    quote: note.anchor.quote,
    body: note.body,
    tags: note.tags,
    title: tr('编辑文字笔记'),
    onSave: (draft) => store.updateNote(
      note.id,
      body: draft.body,
      tags: draft.tags,
      kind: draft.body.isEmpty
          ? LightNovelNoteKind.excerpt
          : LightNovelNoteKind.note,
    ),
  );
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({
    required this.quote,
    required this.body,
    required this.tags,
    required this.title,
    this.onSave,
  });
  final String quote, body, title;
  final List<String> tags;
  final void Function(LightNovelNoteDraft)? onSave;
  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _body = TextEditingController(text: widget.body);
  late final _tags = TextEditingController(text: widget.tags.join('，'));
  String? _error;

  @override
  void dispose() {
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  void _submit() {
    final tags = _tags.text
        .split(RegExp('[,，]')) // l10n-ignore
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList();
    if (tags.length > 16 || tags.any((tag) => tag.length > 64)) {
      setState(() => _error = tr('最多 16 个标签，每个标签不超过 64 字。'));
      return;
    }
    if (_body.text.trim().isEmpty && widget.quote.trim().isEmpty) {
      setState(() => _error = tr('请填写笔记内容。'));
      return;
    }
    final draft = (body: _body.text.trim(), tags: tags);
    try {
      widget.onSave?.call(draft);
    } catch (_) {
      setState(() => _error = tr('笔记未能保存，草稿仍保留。请检查模块状态和本机存储权限后重试。'));
      return;
    }
    Navigator.pop(context, draft);
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    maxWidth: 520,
    title: Text(widget.title),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.quote.isNotEmpty) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: SelectableText(widget.quote),
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              key: const ValueKey('novel-note-body'),
              controller: _body,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              maxLength: 16000,
              decoration: InputDecoration(
                labelText: '笔记',
                hintText: tr('写下感想、伏笔或人物线索…'),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('novel-note-tags'),
              controller: _tags,
              maxLength: 1040,
              decoration: InputDecoration(
                labelText: '标签',
                hintText: tr('用逗号分隔，如：人物，伏笔'),
                counterText: '',
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _submit, child: Text(tr('保存'))),
    ],
  );
}
