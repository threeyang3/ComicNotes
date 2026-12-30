import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'note_controls.dart';
import 'note_sources.dart';

String noteTitle(Annotation note) {
  if (note.title.trim().isNotEmpty) return note.title;
  if (note.body.trim().isNotEmpty) return note.body;
  if (note.point != null) return tr('点批注');
  if (note.spread != null) {
    return note.kind == AnnotationKind.region ? tr('跨页截图') : tr('双页笔记');
  }
  return switch (note.kind) {
    AnnotationKind.region => tr('画面收藏'),
    AnnotationKind.pageNote => tr('整页笔记'),
    AnnotationKind.bookmark => tr('页面书签'),
  };
}

List<String> parseNoteTags(String value) => value
    .split(RegExp('[,，]')) // l10n-ignore
    .map((tag) => tag.trim())
    .where((tag) => tag.isNotEmpty)
    .toSet()
    .toList();

Widget notePreviewFrame(
  BuildContext context, {
  required double height,
  required Widget child,
}) => ClipRRect(
  borderRadius: BorderRadius.circular(8),
  child: ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: SizedBox(height: height, child: child),
    ),
  ),
);

/// Shared explicit-save editor. The draft's source is immutable while reading.
class NoteComposer extends StatefulWidget {
  const NoteComposer({
    super.key,
    required this.note,
    required this.onSave,
    required this.onCancel,
    required this.onSaved,
    this.onConfirmCancel,
    this.recentTags = const [],
    this.preview,
    this.previewHeight = 200,
    this.source,
    this.collapseActionsWhenClean = false,
  });
  final Annotation note;
  final Future<void> Function(Annotation) onSave;
  final VoidCallback onCancel;
  final Future<bool> Function()? onConfirmCancel;
  final ValueChanged<Annotation> onSaved;
  final List<String> recentTags;
  final Widget? preview;

  /// Null lets the preview size itself when it switches between states.
  final double? previewHeight;
  final String? source;
  final bool collapseActionsWhenClean;

  @override
  State<NoteComposer> createState() => NoteComposerState();
}

class NoteComposerState extends State<NoteComposer> {
  late final _title = TextEditingController(text: widget.note.title);
  late final _body = TextEditingController(text: widget.note.body);
  late final _tags = TextEditingController(text: widget.note.tags.join(', '));
  late final _draftFields = Listenable.merge([_title, _body, _tags]);
  late var _reviewStatus = widget.note.reviewStatus;
  bool _saving = false;
  bool get isSaving => _saving;
  String? _error;

  bool get isDirty =>
      _title.text != widget.note.title ||
      _reviewStatus != widget.note.reviewStatus ||
      _body.text != widget.note.body ||
      _tags.text != widget.note.tags.join(', ');

  Future<bool> confirmDiscard() async {
    if (_saving) return false;
    if (!isDirty) return true;
    return cnConfirm(
      context,
      title: tr('放弃未保存的修改？'),
      message: tr('标题、感想、标签或整理状态尚未保存。'),
      confirm: tr('放弃修改'),
      destructive: true,
    );
  }

  void discardChanges() {
    setState(() {
      _title.text = widget.note.title;
      _body.text = widget.note.body;
      _tags.text = widget.note.tags.join(', ');
      _reviewStatus = widget.note.reviewStatus;
      _error = null;
    });
  }

  Future<bool> save() async {
    if (_saving) return false;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final edited = Annotation.fromJson({
        ...widget.note.toJson(),
        'title': _title.text.trim(),
        'reviewStatus': _reviewStatus.name,
        'body': _body.text.trim(),
        'tags': parseNoteTags(_tags.text),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await widget.onSave(edited);
      if (mounted) widget.onSaved(edited);
      return true;
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ArgumentError
              ? tr('最多添加 32 个标签，每个标签最多 64 字。请调整后重试。')
              : tr('未能保存。输入和出处已保留，请检查存储后重试。'),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.enter, meta: true): save,
      const SingleActivator(LogicalKeyboardKey.enter, control: true): save,
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.source != null) ...[
                  SelectableText(
                    widget.source!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: CNPalette.of(context).textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.preview case final preview?) ...[
                  if (widget.previewHeight case final height?)
                    notePreviewFrame(context, height: height, child: preview)
                  else
                    preview,
                  const SizedBox(height: 16),
                ],
                _NoteTitleField(controller: _title, enabled: !_saving),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('note-body'),
                  controller: _body,
                  enabled: !_saving,
                  minLines: 4,
                  maxLines: 12,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                  decoration: noteFieldDecoration(
                    context,
                    hintText: tr('写下想法或留白稍后整理…'),
                  ),
                ),
                const SizedBox(height: 12),
                NoteTagField(
                  controller: _tags,
                  suggestions: widget.recentTags,
                  enabled: !_saving,
                ),
                const SizedBox(height: 12),
                IgnorePointer(
                  ignoring: _saving,
                  child: NoteReviewStatusField(
                    value: _reviewStatus,
                    onChanged: (value) => setState(() => _reviewStatus = value),
                  ),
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
        ListenableBuilder(
          listenable: _draftFields,
          builder: (context, child) =>
              !widget.collapseActionsWhenClean || isDirty || _saving
              ? child!
              : const SizedBox.shrink(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      style: noteSecondaryButtonStyle(),
                      onPressed: _saving
                          ? null
                          : () async {
                              final confirmed =
                                  await (widget.onConfirmCancel?.call() ??
                                      confirmDiscard());
                              if (confirmed && mounted) {
                                widget.onCancel();
                              }
                            },
                      child: Text(tr('取消')),
                    ),
                    FilledButton(
                      style: notePrimaryButtonStyle(),
                      onPressed: _saving ? null : save,
                      child: Text(_saving ? tr('正在保存…') : tr('保存')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _NoteTitleField extends StatelessWidget {
  const _NoteTitleField({required this.controller, this.enabled = true});
  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return TextField(
      key: const ValueKey('note-title'),
      controller: controller,
      enabled: enabled,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
      decoration: InputDecoration(
        hintText: tr('添加标题…'),
        hintStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: palette.textTertiary,
        ),
        isDense: true,
        filled: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: palette.accent, width: 1.2),
        ),
      ),
    );
  }
}

class NoteReviewStatusField extends StatelessWidget {
  const NoteReviewStatusField({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final AnnotationReviewStatus value;
  final ValueChanged<AnnotationReviewStatus> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final organized = value == AnnotationReviewStatus.organized;
    final activeColor = organized ? palette.success : palette.textSecondary;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: organized ? tr('已整理（点击切回待整理）') : tr('待整理（点击标为已整理）'),
        child: Semantics(
          button: true,
          toggled: organized,
          label: organized ? tr('已整理') : tr('待整理'),
          child: InkWell(
            onTap: () => onChanged(
              organized
                  ? AnnotationReviewStatus.inbox
                  : AnnotationReviewStatus.organized,
            ),
            borderRadius: CNRadius.pill,
            child: AnimatedContainer(
              duration: CNMotion.fast,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: organized
                    ? palette.success.withValues(alpha: .14)
                    : palette.sidebar,
                borderRadius: CNRadius.pill,
                border: Border.all(
                  color: organized
                      ? palette.success.withValues(alpha: .45)
                      : palette.separator.withValues(alpha: .6),
                  width: .5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  CNSystemSymbol(
                    organized ? 'checkmark.circle.fill' : 'tray',
                    fallback: organized
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.tray,
                    size: 14,
                    color: activeColor,
                  ),
                  Text(
                    organized ? tr('已整理') : tr('待整理'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: activeColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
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
          .split(RegExp('[,，]')) // l10n-ignore
          .last
          .trim()
          .toLowerCase();
      final fragment = suggestions.any((tag) => tag.toLowerCase() == lastTag)
          ? ''
          : japaneseSearchKey(lastTag);
      final matching = suggestions
          .where(
            (tag) =>
                !selected.contains(tag) &&
                (fragment.isEmpty || japaneseSearchKey(tag).contains(fragment)),
          )
          .take(8)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('note-tags'),
            controller: controller,
            enabled: enabled,
            style: const TextStyle(fontSize: 13),
            decoration: noteFieldDecoration(
              context,
              hintText: tr('标签，逗号分隔…'),
              prefixIcon: Icon(
                CupertinoIcons.number,
                size: 14,
                color: CNPalette.of(context).textTertiary,
              ),
            ),
          ),
          if (selected.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in selected)
                  InputChip(
                    label: Text(tag, style: const TextStyle(fontSize: 11.5)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 0,
                    ),
                    deleteIcon: const Icon(CupertinoIcons.xmark, size: 11),
                    deleteButtonTooltipMessage: trf('移除标签 {tag}', {'tag': tag}),
                    onDeleted: !enabled
                        ? null
                        : () {
                            final remaining = selected
                                .where((t) => t != tag)
                                .toList();
                            controller.text = remaining.join(', ');
                            controller.selection = TextSelection.collapsed(
                              offset: controller.text.length,
                            );
                          },
                    side: BorderSide(
                      color: CNPalette.of(
                        context,
                      ).accent.withValues(alpha: .35),
                      width: .5,
                    ),
                    shape: const StadiumBorder(),
                    backgroundColor: CNPalette.of(
                      context,
                    ).accent.withValues(alpha: .10),
                    labelStyle: TextStyle(
                      color: CNPalette.of(context).accent,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ],
          if (matching.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in matching)
                  ActionChip(
                    label: Text(tag, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 1,
                    ),
                    side: BorderSide(
                      color: CNPalette.of(context).separator,
                      width: .5,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    backgroundColor: Theme.of(context).colorScheme.surface,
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
                                japaneseSearchKey(tag).contains(fragment)) {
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
  late final _title = TextEditingController(text: widget.note.title);
  late final _body = TextEditingController(text: widget.note.body);
  late final _tags = TextEditingController(text: widget.note.tags.join(', '));
  late var _reviewStatus = widget.note.reviewStatus;
  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NoteSheet(
    title: tr('编辑笔记'),
    content: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _NoteTitleField(controller: _title),
          const SizedBox(height: 16),
          Text(
            tr('感想'),
            style: TextStyle(
              fontSize: 12,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _body,
            autofocus: true,
            minLines: 5,
            maxLines: 12,
            style: const TextStyle(fontSize: 13, height: 1.6),
            decoration: noteFieldDecoration(context, hintText: tr('记录对画面的想法')),
          ),
          const SizedBox(height: 16),
          NoteTagField(controller: _tags),
          const SizedBox(height: 16),
          NoteReviewStatusField(
            value: _reviewStatus,
            onChanged: (value) => setState(() => _reviewStatus = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          Annotation.fromJson({
            ...widget.note.toJson(),
            'title': _title.text.trim(),
            'reviewStatus': _reviewStatus.name,
            'body': _body.text.trim(),
            'tags': _tags.text
                .split(RegExp('[,，]')) // l10n-ignore
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toSet()
                .toList(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        ),
        child: Text(tr('保存')),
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
    title: tr('编辑笔记'),
    message: notePageLabel(note) ?? '',
    fields: [
      {'id': 'title', 'label': tr('标题（可选）'), 'value': note.title},
      {
        'id': 'body',
        'label': tr('笔记正文'),
        'value': note.body,
        'multiline': true,
      },
      {
        'id': 'tags',
        'type': 'tags',
        'label': tr('标签'),
        'value': note.tags.join(', '),
        'suggestions': note.tags,
      },
      {
        'id': 'reviewStatus',
        'label': tr('整理状态'),
        'value': note.reviewStatus.name,
        'options': [
          {'value': 'inbox', 'label': tr('待整理')},
          {'value': 'organized', 'label': tr('已整理')},
        ],
      },
    ],
  );
  if (values == null) return null;
  return Annotation.fromJson({
    ...note.toJson(),
    'title': (values['title'] as String? ?? note.title).trim(),
    'reviewStatus': values['reviewStatus'] ?? note.reviewStatus.name,
    'body': values['body'],
    'tags': (values['tags'] as String)
        .split(RegExp('[,，]')) // l10n-ignore
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList(),
    'updatedAt': DateTime.now().toUtc().toIso8601String(),
  });
}
