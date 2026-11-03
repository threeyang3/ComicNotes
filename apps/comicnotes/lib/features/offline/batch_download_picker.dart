import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/document_edition_editor.dart';
import '../library/volume_display_name.dart';
import 'download_queue.dart';
import 'download_queue_ui.dart';

Future<void> showBatchDownloadPicker(
  BuildContext context, {
  required DownloadQueue queue,
  required List<LibraryEntry> entries,
}) async {
  final files = <DocumentId, LibraryEntry>{
    for (final entry in entries)
      if (supportsQueuedDownload(entry.document.format))
        entry.document.id: entry,
  };
  final selections = await showDialog<Map<DocumentId, DocumentReplicaId?>>(
    context: context,
    builder: (_) => _BatchDownloadPicker(queue: queue, files: files),
  );
  if (selections == null || selections.isEmpty || !context.mounted) return;
  final results = <DownloadEnqueueResult>[];
  String? failure;
  try {
    for (final id in files.keys) {
      if (selections.containsKey(id)) {
        results.add(queue.enqueue(id, sourceReplica: selections[id]));
      }
    }
  } on OfflineException catch (error) {
    failure = error.code;
  }
  showDownloadEnqueueSummary(context, queue, results, failure: failure);
}

class _BatchDownloadPicker extends StatefulWidget {
  const _BatchDownloadPicker({required this.queue, required this.files});

  final DownloadQueue queue;
  final Map<DocumentId, LibraryEntry> files;

  @override
  State<_BatchDownloadPicker> createState() => _BatchDownloadPickerState();
}

class _BatchDownloadPickerState extends State<_BatchDownloadPicker> {
  final selected = <DocumentId, DocumentReplicaId?>{};

  Widget _file(LibraryEntry entry) {
    final id = entry.document.id;
    final chosen = selected.containsKey(id);
    final candidates = chosen
        ? widget.queue.offline.remoteCandidates(id)
        : const <DocumentReplica>[];
    final title = volumeDisplayName(entry);
    final original = entry.document.title ?? entry.publication.title;
    final source = candidates
        .where((candidate) => candidate.id == selected[id])
        .firstOrNull;
    return Row(
      children: [
        Expanded(
          child: CheckboxListTile(
            key: ValueKey('download-pick-${id.value}'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            value: chosen,
            onChanged: (value) => setState(() {
              if (value == true) {
                selected[id] = null;
              } else {
                selected.remove(id);
              }
            }),
            title: Text(title),
            subtitle: Text(
              [
                fileEdition(entry) ?? '未指定版本',
                entry.document.format.name.toUpperCase(),
                if (original != title) original,
              ].join(' · '),
            ),
          ),
        ),
        if (candidates.length > 1)
          TextButton(
            onPressed: () async {
              final choice = await chooseDownloadSource(
                context,
                widget.queue,
                candidates,
              );
              if (mounted && choice != null && selected.containsKey(id)) {
                setState(() => selected[id] = choice);
              }
            },
            child: Text(
              source == null
                  ? '选择来源'
                  : downloadSourceLabel(widget.queue, source.sourceId),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('选择要下载的文件'),
    content: SizedBox(
      width: 490,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('按卷册顺序入队。不同版本的文件可以分别选择。'),
          const SizedBox(height: 8),
          if (widget.files.isEmpty)
            const Text('此作品没有支持下载的文件。')
          else
            for (final entry in widget.files.values) _file(entry),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: selected.isEmpty
            ? null
            : () => Navigator.pop(context, selected),
        child: Text(selected.isEmpty ? '加入队列' : '加入队列（${selected.length} 个文件）'),
      ),
    ],
  );
}
