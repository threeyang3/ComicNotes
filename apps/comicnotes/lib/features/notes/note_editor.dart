import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'note_controls.dart';

String noteTitle(Annotation note) {
  if (note.body.trim().isNotEmpty) return note.body;
  return switch (note.kind) {
    AnnotationKind.region => '画面收藏',
    AnnotationKind.pageNote => '整页笔记',
    AnnotationKind.bookmark => '页面书签',
  };
}

List<String> parseNoteTags(String value) => value
    .split(RegExp('[,，]'))
    .map((tag) => tag.trim())
    .where((tag) => tag.isNotEmpty)
    .toSet()
    .toList();

/// Shared explicit-save editor. The draft's source is immutable while reading.
class NoteComposer extends StatefulWidget {
  const NoteComposer({
    super.key,
    required this.note,
    required this.onSave,
    required this.onCancel,
    required this.onSaved,
    this.recentTags = const [],
    this.preview,
    this.source,
  });
  final Annotation note;
  final Future<void> Function(Annotation) onSave;
  final VoidCallback onCancel;
  final ValueChanged<Annotation> onSaved;
  final List<String> recentTags;
  final Widget? preview;
  final String? source;

  @override
  State<NoteComposer> createState() => NoteComposerState();
}

class NoteComposerState extends State<NoteComposer> {
  late final _body = TextEditingController(text: widget.note.body);
  late final _tags = TextEditingController(text: widget.note.tags.join(', '));
  bool _saving = false;
  String? _error;
  bool get isDirty =>
      _body.text != widget.note.body ||
      _tags.text != widget.note.tags.join(', ');

  Future<bool> confirmDiscard() async {
    if (_saving) return false;
    if (!isDirty) return true;
    return cnConfirm(
      context,
      title: '放弃未保存的修改？',
      message: '正文和标签尚未保存。',
      confirm: '放弃修改',
      destructive: true,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final edited = Annotation.fromJson({
        ...widget.note.toJson(),
        'body': _body.text.trim(),
        'tags': parseNoteTags(_tags.text),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await widget.onSave(edited);
      if (mounted) widget.onSaved(edited);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ArgumentError
              ? '最多添加 32 个标签，每个标签最多 64 字。请调整后重试。'
              : '未能保存。输入和出处已保留，请检查存储后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
      const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  noteTitle(widget.note),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (widget.source != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    widget.source!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (widget.preview != null) ...[
                  const SizedBox(height: 16),
                  SizedBox(height: 200, child: widget.preview),
                ],
                const SizedBox(height: 20),
                Text(
                  '感想',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: CNPalette.of(context).textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('note-body'),
                  controller: _body,
                  enabled: !_saving,
                  minLines: 4,
                  maxLines: 12,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                  decoration: noteFieldDecoration(
                    context,
                    hintText: '可以只收藏画面，稍后再整理',
                  ),
                ),
                const SizedBox(height: 16),
                NoteTagField(
                  controller: _tags,
                  suggestions: widget.recentTags,
                  enabled: !_saving,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: _saving
                    ? null
                    : () async {
                        if (await confirmDiscard() && mounted) {
                          widget.onCancel();
                        }
                      },
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(62, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '正在保存…' : '保存'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class NoteTagField extends StatelessWidget {
  const NoteTagField({
    super.key,
    required this.controller,
    this.suggestions = const [],
    this.enabled = true,
  });
  final TextEditingController controller;
  final List<String> suggestions;
  final bool enabled;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: controller,
    builder: (context, value, _) {
      final selected = parseNoteTags(value.text);
      final lastTag = value.text
          .split(RegExp('[,，]'))
          .last
          .trim()
          .toLowerCase();
      final fragment = suggestions.any((tag) => tag.toLowerCase() == lastTag)
          ? ''
          : lastTag;
      final matching = suggestions
          .where(
            (tag) =>
                !selected.contains(tag) &&
                (fragment.isEmpty || tag.toLowerCase().contains(fragment)),
          )
          .take(8)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '标签（可选）',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('note-tags'),
            controller: controller,
            enabled: enabled,
            style: const TextStyle(fontSize: 13),
            decoration: noteFieldDecoration(context, hintText: '输入标签，用逗号分隔'),
          ),
          if (matching.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              fragment.isEmpty ? '最近标签 · 点击添加' : '匹配标签 · 点击补全',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final tag in matching)
                  ActionChip(
                    label: Text(tag),
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    labelStyle: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    onPressed: !enabled
                        ? null
                        : () {
                            final tags = [...selected];
                            if (fragment.isNotEmpty &&
                                tags.isNotEmpty &&
                                tags.last != tag &&
                                tag.toLowerCase().contains(fragment)) {
                              tags.removeLast();
                            }
                            controller.text = '${{...tags, tag}.join(', ')}, ';
                            controller.selection = TextSelection.collapsed(
                              offset: controller.text.length,
                            );
                          },
                  ),
              ],
            ),
          ],
        ],
      );
    },
  );
}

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
