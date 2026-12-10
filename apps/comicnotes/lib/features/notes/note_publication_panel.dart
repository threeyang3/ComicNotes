import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../platform/directory_access.dart';
import 'note_controls.dart';
import 'note_editor.dart';
import 'note_export_service.dart';
import 'note_publication_service.dart';

Future<NotePublicationResult?> showNotePublication(
  BuildContext context, {
  required NotePublicationService service,
  required String scopeKey,
  required String scopeTitle,
  required String exportScope,
  required List<Annotation> annotations,
  required Map<String, String> sourceTitles,
  String? linkedPath,
}) async {
  // Keep the selected parent's grant through preview and publication, including
  // sibling temporary files and relative images in an iPad File Provider.
  final access = await DirectoryAccess.pick(
    initialDirectory: linkedPath == null ? null : p.dirname(linkedPath),
    confirmButtonText: tr('授权此文件夹'),
  );
  if (access == null) return null;
  try {
    if (!context.mounted) return null;
    final directory = access.path;

    final files = await Directory(directory)
        .list(followLinks: false)
        .where(
          (entry) =>
              entry is File && p.extension(entry.path).toLowerCase() == '.md',
        )
        .map((entry) => entry.path)
        .toList();
    files.sort(
      (a, b) =>
          p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()),
    );
    if (!context.mounted) return null;
    final choice = await _chooseNote(
      context,
      title: scopeTitle,
      linkedPath: linkedPath,
      files: files,
      exportScope: exportScope,
    );
    if (choice == null || !context.mounted) return null;
    final create = choice.isEmpty;
    final String path;
    if (create) {
      final name = await _newFilename(context, scopeTitle);
      if (name == null || !context.mounted) return null;
      path = p.join(directory, name);
    } else {
      path = choice;
    }

    Future<NotePublicationPreview> reload(List<Annotation> notes) =>
        service.preview(
          scopeKey: scopeKey,
          path: path,
          directory: directory,
          create: create,
          annotations: notes,
          sourceTitles: sourceTitles,
        );

    final preview = await reload(annotations);
    if (!context.mounted) return null;
    return await showDialog<NotePublicationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PublicationPreviewSheet(
        service: service,
        preview: preview,
        reload: reload,
      ),
    );
  } finally {
    await access.close();
  }
}

Future<String?> _chooseNote(
  BuildContext context, {
  required String title,
  required String? linkedPath,
  required List<String> files,
  required String exportScope,
}) {
  String? selected = files.where((file) => file == linkedPath).firstOrNull;
  return showDialog<String>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, refresh) => NoteSheet(
        title: tr('选择作品随记'),
        subtitle: '$title · $exportScope',
        width: 500,
        height: 430,
        content: files.isEmpty
            ? Center(
                child: Text(
                  linkedPath == null
                      ? tr('此文件夹没有 Markdown 随记。')
                      : tr('请授权原随记现在所在的文件夹。'),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (linkedPath != null && !files.contains(linkedPath))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                      child: Text(tr('原随记可能已移动，请选择移动后的原文件。')),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: files.length,
                      itemBuilder: (context, index) {
                        final file = files[index];
                        return ListTile(
                          dense: true,
                          selected: selected == file,
                          leading: const Icon(
                            CupertinoIcons.doc_text,
                            size: 18,
                          ),
                          title: Text(
                            p.basename(file),
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: selected == file
                              ? const Icon(CupertinoIcons.check_mark, size: 15)
                              : null,
                          onTap: () => refresh(() => selected = file),
                        );
                      },
                    ),
                  ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          if (linkedPath == null)
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: Text(tr('新建随记…')),
            ),
          FilledButton(
            onPressed: selected == null
                ? null
                : () => Navigator.pop(context, selected),
            child: Text(tr('生成预览')),
          ),
        ],
      ),
    ),
  );
}

Future<String?> _newFilename(BuildContext context, String title) async {
  String value = AnnotationExportService.filename(title);
  String? error;
  String? filename(String value) {
    var name = value.trim();
    if (name.toLowerCase().endsWith('.md')) {
      name = name.substring(0, name.length - 3).trimRight();
    }
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.startsWith('.') ||
        RegExp(r'[<>:"/\\|?*\x00-\x1F]').hasMatch(name)) {
      return null;
    }
    return '$name.md';
  }

  if (CNNativeForms.available) {
    while (context.mounted) {
      final result = await CNNativeForms.show(
        title: tr('新建并发布'),
        message: error ?? tr('保存为 Markdown 随记（.md）。'),
        submit: tr('生成预览'),
        fields: [
          {'id': 'name', 'label': tr('文件名'), 'value': value, 'required': true},
        ],
      );
      if (result == null || !context.mounted) return null;
      value = result['name'] as String? ?? '';
      final name = filename(value);
      if (name != null) return name;
      error = tr('请输入有效的随记文件名。');
    }
    return null;
  }
  return showDialog<String>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, refresh) {
        void submit() {
          final name = filename(value);
          if (name == null) {
            refresh(() => error = tr('请输入有效的随记文件名。'));
            return;
          }
          Navigator.pop(context, name);
        }

        return NoteSheet(
          title: tr('新建并发布'),
          content: Padding(
            padding: const EdgeInsets.all(20),
            child: TextFormField(
              initialValue: value,
              autofocus: true,
              onChanged: (text) => refresh(() {
                value = text;
                error = null;
              }),
              onFieldSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: tr('文件名'),
                suffixText: '.md',
                errorText: error,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(onPressed: submit, child: Text(tr('生成预览'))),
          ],
        );
      },
    ),
  );
}

class _PublicationPreviewSheet extends StatefulWidget {
  const _PublicationPreviewSheet({
    required this.service,
    required this.preview,
    required this.reload,
  });
  final NotePublicationService service;
  final NotePublicationPreview preview;
  final Future<NotePublicationPreview> Function(List<Annotation>) reload;

  @override
  State<_PublicationPreviewSheet> createState() =>
      _PublicationPreviewSheetState();
}

class _PublicationPreviewSheetState extends State<_PublicationPreviewSheet> {
  late var _preview = widget.preview;
  bool _busy = false;
  bool _cancelRequested = false;
  bool _stale = false;
  bool _legacyConfirmed = false;
  String? _error;
  AnnotationId? _failedId;

  Future<void> _publish() async {
    setState(() {
      _busy = true;
      _cancelRequested = false;
      _failedId = null;
      _error = null;
    });
    try {
      final result = await widget.service.publish(
        _preview,
        confirmLegacyTarget: _legacyConfirmed,
        isCancelled: () => !mounted || _cancelRequested,
      );
      if (mounted) Navigator.pop(context, result);
    } on NotePublicationException catch (error) {
      if (!mounted) return;
      if (error.code == 'cancelled') {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _stale = error.code == 'targetChanged';
        _failedId = error.code == 'imageUnavailable' ? error.note?.id : null;
        _error = notePublicationError(error);
      });
    } catch (error) {
      if (mounted) setState(() => _error = notePublicationError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh({AnnotationId? excluding}) async {
    final notes = [
      for (final item in _preview.items)
        if (item.note.id != excluding) item.note,
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await widget.reload(notes);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _stale = false;
        _failedId = null;
        _legacyConfirmed = false;
      });
    } catch (error) {
      if (mounted) setState(() => _error = notePublicationError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = <NotePublicationStatus, int>{};
    for (final item in _preview.items) {
      counts.update(item.status, (count) => count + 1, ifAbsent: () => 1);
    }
    final pending = counts[NotePublicationStatus.newItem] ?? 0;
    final unchanged = counts[NotePublicationStatus.unchanged] ?? 0;
    final issues = _preview.items
        .where(
          (item) =>
              item.status != NotePublicationStatus.newItem &&
              item.status != NotePublicationStatus.unchanged,
        )
        .toList();
    return PopScope(
      canPop: !_busy,
      child: NoteSheet(
        title: tr('发布预览'),
        subtitle: trf('{file} · 选中 {count} 则摘录', {
          'file': p.basename(_preview.path),
          'count': _preview.items.length,
        }),
        width: 560,
        height: 465,
        content: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SelectableText(_preview.path),
            const SizedBox(height: 10),
            Text(
              trf('新增 {pending} 则 · 笔记区块未改动 {unchanged} 则', {
                'pending': pending,
                'unchanged': unchanged,
              }),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (pending < _preview.items.length) Text(tr('已存在条目的外部图片未复核。')),
            if (_preview.needsLegacyConfirmation)
              CNCheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('确认这是移动或改名后的原随记')),
                subtitle: Text(tr('已找到旧记录中的摘录。这份文件还没有随记标记，请确认文件路径。')),
                value: _legacyConfirmed,
                onChanged: _busy
                    ? null
                    : (value) =>
                          setState(() => _legacyConfirmed = value ?? false),
              ),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final status in NotePublicationStatus.values)
                if (status != NotePublicationStatus.newItem &&
                    status != NotePublicationStatus.unchanged &&
                    counts.containsKey(status))
                  Text(
                    trf('{status} · {count} 则', {
                      'status': _statusLabel(status),
                      'count': counts[status],
                    }),
                  ),
              const SizedBox(height: 8),
              for (final item in issues)
                Text('${noteTitle(item.note)} · ${_statusLabel(item.status)}'),
            ],
            const SizedBox(height: 12),
            Text(tr('发布期间请暂停编辑这份随记。')),
            if (_busy) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 10),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy
                ? (_cancelRequested
                      ? null
                      : () => setState(() => _cancelRequested = true))
                : () => Navigator.pop(context),
            child: Text(
              _busy ? (_cancelRequested ? tr('正在取消…') : tr('取消发布')) : tr('取消'),
            ),
          ),
          if (_stale)
            FilledButton(
              onPressed: _busy ? null : () => _refresh(),
              child: Text(tr('刷新预览')),
            )
          else ...[
            if (_failedId != null && _preview.items.length > 1)
              TextButton(
                onPressed: _busy ? null : () => _refresh(excluding: _failedId),
                child: Text(tr('移除此条并重新预览')),
              ),
            FilledButton(
              onPressed:
                  _busy ||
                      (_preview.needsLegacyConfirmation && !_legacyConfirmed)
                  ? null
                  : _publish,
              child: Text(
                pending == 0
                    ? tr('完成')
                    : trf('追加 {count} 则', {'count': pending}),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _statusLabel(NotePublicationStatus status) => switch (status) {
  NotePublicationStatus.newItem => tr('新增'),
  NotePublicationStatus.unchanged => tr('笔记区块未改动'),
  NotePublicationStatus.localModified => tr('本地内容已修改，未更新外部条目'),
  NotePublicationStatus.externalModified => tr('随记条目已修改，保留外部内容'),
  NotePublicationStatus.bothModified => tr('本地和随记条目均有修改，保留外部内容'),
  NotePublicationStatus.missing => tr('曾发布的条目已缺失，未补回'),
  NotePublicationStatus.existingUnverified => tr('随记已有此条，未能核对原发布内容'),
};

String notePublicationError(Object error) {
  if (error case NotePublicationException(:final code, :final note)) {
    return switch (code) {
      'targetChanged' => tr('随记在预览后发生变化，请刷新预览。'),
      'targetMismatch' => tr('所选文件无法核对为原随记。请重新选择原文件。'),
      'legacyTargetUnconfirmed' => tr('请确认所选文件是移动或改名后的原随记。'),
      'targetMissing' => tr('找不到原随记。请重新选择移动后的文件。'),
      'targetNotWritable' => tr('这份随记当前不可写。请检查文件权限并重新授权所在文件夹。'),
      'invalidSelection' => tr('当前选择中有无法识别的摘录，请重新选择后再试。'),
      'targetExists' => tr('同名随记已存在，请选择已有文件或使用另一个名称。'),
      'imageUnavailable' => trf('无法准备「{title}」的完整图片。', {
        'title': note == null ? tr('所选摘录') : noteTitle(note),
      }),
      'assetConflict' => tr('目标图片目录有内容冲突，请检查后重试。'),
      'invalidTarget' => tr('请选择授权文件夹内的普通 Markdown 文件。'),
      'busy' => tr('另一个发布正在进行。'),
      _ => tr('发布未完成，请检查目标文件和本机资料。'),
    };
  }
  return tr('发布未完成，请重新授权随记所在文件夹并检查写入权限。');
}
