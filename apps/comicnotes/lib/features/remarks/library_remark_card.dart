import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

Future<bool> showLibraryRemarkEditor(
  BuildContext context, {
  required LibraryRemarksStore store,
  required LibraryRemarkTarget target,
  required String title,
}) async {
  final previous = store.remarkFor(target);
  if (CNNativeForms.available) {
    var draft = previous;
    var message = '记录自己的整理信息；留空并保存即可清除。';
    while (context.mounted) {
      final result = await CNNativeForms.show(
        title: '${target.label} · $title',
        message: message,
        fields: [
          {
            'id': 'body',
            'label': target.label,
            'multiline': true,
            'value': draft,
          },
        ],
      );
      if (result == null) return false;
      draft = result['body'] as String? ?? '';
      try {
        store.saveRemark(target, draft, expectedText: previous);
        return true;
      } on FormatException catch (error) {
        message = error.message;
      } on StateError catch (error) {
        if (context.mounted) {
          await cnAlert<void>(
            context,
            title: '备注未保存',
            message: error.message,
            actions: [CNAlertAction<void>(label: '好', isDefault: true)],
          );
        }
        return false;
      }
    }
    return false;
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _RemarkEditor(
          store: store,
          target: target,
          title: title,
          previous: previous,
        ),
      ) ??
      false;
}

class LibraryRemarkCard extends StatefulWidget {
  const LibraryRemarkCard({
    super.key,
    required this.store,
    required this.target,
    required this.title,
    this.onChanged,
    this.compact = false,
  });

  final LibraryRemarksStore store;
  final LibraryRemarkTarget target;
  final String title;
  final VoidCallback? onChanged;
  final bool compact;

  @override
  State<LibraryRemarkCard> createState() => _LibraryRemarkCardState();
}

class _LibraryRemarkCardState extends State<LibraryRemarkCard> {
  Future<void> _edit() async {
    final changed = await showLibraryRemarkEditor(
      context,
      store: widget.store,
      target: widget.target,
      title: widget.title,
    );
    if (!changed || !mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final remark = widget.store.remarkFor(widget.target);
    if (widget.compact) {
      final palette = CNPalette.of(context);
      if (remark.isEmpty) {
        return IconButton(
          tooltip: '添加备注',
          onPressed: _edit,
          color: palette.textSecondary,
          iconSize: 17,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          padding: const EdgeInsets.all(6),
          icon: const Icon(CupertinoIcons.square_pencil),
        );
      }
      return Tooltip(
        message: '编辑备注',
        child: TextButton(
          onPressed: _edit,
          style: TextButton.styleFrom(
            foregroundColor: palette.textSecondary,
            padding: const EdgeInsets.symmetric(vertical: 6),
            minimumSize: const Size(0, 32),
            alignment: Alignment.centerLeft,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: CNTypography.bodySecondary.copyWith(height: 1.45),
          ),
          child: Text(remark, maxLines: 4, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.target.label,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            if (remark.isEmpty)
              const Text('记录缺漏、整理说明或待办。')
            else
              SelectableText(remark),
            TextButton.icon(
              icon: const Icon(CupertinoIcons.square_pencil, size: 18),
              label: Text(remark.isEmpty ? '添加备注' : '编辑备注'),
              onPressed: _edit,
            ),
          ],
        ),
      ),
    );
  }
}

class _RemarkEditor extends StatefulWidget {
  const _RemarkEditor({
    required this.store,
    required this.target,
    required this.title,
    required this.previous,
  });
  final LibraryRemarksStore store;
  final LibraryRemarkTarget target;
  final String title, previous;

  @override
  State<_RemarkEditor> createState() => _RemarkEditorState();
}

class _RemarkEditorState extends State<_RemarkEditor> {
  late final _controller = TextEditingController(text: widget.previous);
  String? _error;

  void _save() {
    try {
      widget.store.saveRemark(
        widget.target,
        _controller.text,
        expectedText: widget.previous,
      );
      Navigator.pop(context, true);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    } on StateError catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text('${widget.target.label} · ${widget.title}'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('记录自己的整理信息；留空并保存即可清除。'),
          const SizedBox(height: 12),
          CupertinoTextField(
            key: const ValueKey('library-remark-field'),
            controller: _controller,
            autofocus: true,
            minLines: 5,
            maxLines: 10,
            maxLength: 10000,
            placeholder: widget.target.kind == LibraryRemarkKind.series
                ? '例如：部分卷册尚未收齐'
                : '例如：这本书有缺漏，待替换完整版本',
            padding: const EdgeInsets.all(12),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      if (widget.previous.isNotEmpty)
        TextButton(
          onPressed: () => _controller.clear(),
          child: const Text('清空'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存备注')),
    ],
  );
}
