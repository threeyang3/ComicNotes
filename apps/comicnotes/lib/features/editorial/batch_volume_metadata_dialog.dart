import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'batch_volume_metadata.dart';
import 'online_metadata_client.dart';

Future<void> showBatchVolumeMetadataDialog(
  BuildContext context, {
  required SqliteLibraryCatalog catalog,
  required Iterable<LibraryEntry> entries,
  NativeEditorial? native,
  OnlineMetadataSearcher? searcher,
  VoidCallback? onSaved,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => BatchVolumeMetadataDialog(
    catalog: catalog,
    entries: entries,
    native: native,
    searcher: searcher,
    onSaved: onSaved,
  ),
);

class BatchVolumeMetadataDialog extends StatefulWidget {
  const BatchVolumeMetadataDialog({
    super.key,
    required this.catalog,
    required this.entries,
    this.native,
    this.searcher,
    this.onSaved,
  });

  final SqliteLibraryCatalog catalog;
  final Iterable<LibraryEntry> entries;
  final NativeEditorial? native;
  final OnlineMetadataSearcher? searcher;
  final VoidCallback? onSaved;

  @override
  State<BatchVolumeMetadataDialog> createState() =>
      _BatchVolumeMetadataDialogState();
}

class _BatchVolumeRow {
  _BatchVolumeRow(this.target);

  final BatchVolumeMetadataTarget target;
  BatchVolumeMetadataReview? review;
  String? error;
  bool selected = false, saved = false;

  bool get canSave => review?.canSave == true && error == null && !saved;
  bool get pending => target.canSearch && review == null;
  String get label => volumeDisplayName(target.entry, includeVolumeTitle: true);
}

class _BatchVolumeMetadataDialogState extends State<BatchVolumeMetadataDialog> {
  late final _native = widget.native ?? NativeEditorial();
  OnlineMetadataClient? _ownedClient;
  BatchVolumeMetadata get _service => BatchVolumeMetadata(
    widget.catalog,
    widget.searcher ?? (_ownedClient ??= OnlineMetadataClient()),
    _native,
  );

  late final _rows = _service
      .plan(widget.entries)
      .map(_BatchVolumeRow.new)
      .toList();
  bool _searching = false, _saving = false;
  int _generation = 0, _done = 0, _total = 0;
  String? _message;
  bool get _working => _searching || _saving;

  @override
  void dispose() {
    _generation++;
    _ownedClient?.close();
    super.dispose();
  }

  Future<void> _search() async {
    final pending = _rows.where((row) => row.pending).toList();
    if (_working || pending.isEmpty) return;
    final serial = ++_generation;
    final service = _service;
    bool cancelled() => !mounted || serial != _generation;
    setState(() {
      _searching = true;
      _total = pending.length;
      _done = 0;
      _message = null;
    });
    for (final row in pending) {
      try {
        final review = await service.lookup(row.target, cancelled: cancelled);
        if (cancelled()) return;
        row.review = review;
        row.error = null;
      } catch (error) {
        if (cancelled()) return;
        row.error = _errorMessage(error, '检索失败');
      }
      setState(() => _done++);
    }
    setState(() {
      _searching = false;
      final failed = pending.where((row) => row.error != null).length;
      _message = '已检索 $_done/$_total 卷${failed == 0 ? '' : '，$failed 卷检索失败'}';
    });
  }

  void _cancel() {
    _generation++;
    _ownedClient?.close();
    _ownedClient = null;
    setState(() {
      _searching = false;
      _message = '已停止检索，保留 $_done 卷的结果';
    });
  }

  void _selectAll() => setState(() {
    for (final row in _rows) {
      row.selected = row.canSave;
    }
  });

  Future<void> _save() async {
    final selected = _rows.where((row) => row.selected && row.canSave).toList();
    if (_working || selected.isEmpty) return;
    final service = _service;
    final onSaved = widget.onSaved;
    setState(() {
      _saving = true;
      _total = selected.length;
      _done = 0;
      _message = null;
    });
    var saved = 0;
    try {
      for (final row in selected) {
        if (!mounted) break;
        try {
          await service.save(row.review!);
          row.saved = true;
          saved++;
        } catch (error) {
          row.error = _errorMessage(error, '保存失败');
        }
        row.selected = false;
        if (mounted) setState(() => _done++);
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          final failed = selected.length - saved;
          _message = '已保存 $saved 卷${failed == 0 ? '' : '，$failed 卷未保存'}';
        });
      }
      if (saved > 0) onSaved?.call();
    }
  }

  String _errorMessage(Object error, String action) => error is StateError
      ? error.message.toString()
      : error is FormatException
      ? error.message
      : '$action，请重试。';

  Widget _row(_BatchVolumeRow row) {
    final review = row.review;
    final match = review?.match;
    final target = row.target;
    final proposals = match?.proposals(target.scope) ?? const {};
    String fieldValue(EditorialField field) {
      final value = target.value(field);
      if (target.isCleared(field)) return '保留清空';
      if (value != null && value.isNotEmpty) return '$value（保留）';
      if (review?.additions[field] case final update?) return update;
      if (proposals[field] case final candidate?) return '$candidate（待核对）';
      return '—';
    }

    return CheckboxListTile(
      key: ValueKey('batch-volume-metadata:${target.id.value}'),
      controlAffinity: ListTileControlAffinity.leading,
      value: row.selected || row.saved,
      onChanged: _working || !row.canSave
          ? null
          : (value) => setState(() => row.selected = value ?? false),
      title: Text(row.label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              target.scope.label,
              target.source.label,
              row.error ??
                  (row.saved
                      ? '已保存'
                      : review?.message ??
                            target.unavailable ??
                            (target.canSearch ? '待检索' : '无待补全字段')),
            ].join(' · '),
          ),
          for (final (index, field) in target.fields.indexed)
            Text(
              "${const ['出版社', 'ISBN', '发行日期'][index]} ${fieldValue(field)}",
            ),
          if (match?.warnings case final warnings? when warnings.isNotEmpty)
            Text(warnings.join(' · ')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _rows.where((row) => row.selected && row.canSave).length;
    final selectable = _rows.where((row) => row.canSave).length;
    return PopScope(
      canPop: !_working,
      child: CNDialog(
        title: const Text('批量补全卷册资料'),
        maxWidth: 720,
        scrollable: false,
        content: SizedBox(
          width: 640,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_working) ...[
                Text('${_searching ? '检索' : '保存'} $_done/$_total 卷'),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _done / _total),
              ] else if (_message case final message?) ...[
                Text(message),
                const SizedBox(height: 6),
              ],
              Expanded(
                child: _rows.isEmpty
                    ? const Center(child: Text('当前版别没有带卷号的卷册。'))
                    : ListView.separated(
                        itemCount: _rows.length,
                        itemBuilder: (context, index) => _row(_rows[index]),
                        separatorBuilder: (_, _) => const Divider(height: 1),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : _searching
                ? _cancel
                : () => Navigator.pop(context),
            child: Text(_searching ? '取消检索' : '关闭'),
          ),
          TextButton(
            onPressed: !_working && _rows.any((row) => row.pending)
                ? _search
                : null,
            child: const Text('检索缺项'),
          ),
          TextButton(
            onPressed: !_working && selectable > selected ? _selectAll : null,
            child: const Text('勾选全部无冲突项'),
          ),
          FilledButton(
            onPressed: !_working && selected > 0 ? _save : null,
            child: const Text('保存到书库'),
          ),
        ],
      ),
    );
  }
}
