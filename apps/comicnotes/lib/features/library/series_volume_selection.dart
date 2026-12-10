import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'library_macos_chrome.dart';
import 'series_volume_actions.dart';

typedef SeriesVolumeSelectionControls = ({
  bool active,
  VoidCallback? onToggle,
  Widget? toggleButton,
  Widget? actionBar,
  ({bool? selected, VoidCallback? onToggle}) Function(LibraryEntry) forEntry,
});

class SeriesVolumeSelection extends StatefulWidget {
  const SeriesVolumeSelection({
    super.key,
    required this.documents,
    this.selectAllLabel,
    required this.onRename,
    required this.onCrop,
    required this.onQueue,
    required this.onRemove,
    required this.canQueue,
    required this.canRemove,
    this.onMarkRead,
    this.onMarkUnread,
    this.onMove,
    this.onDeleteLocal,
    this.canDeleteLocal,
    required this.builder,
  });

  final List<LibraryEntry> documents;
  final String? selectAllLabel;
  final Future<bool> Function(List<LibraryEntry>)? onQueue,
      onRemove,
      onRename,
      onCrop,
      onMove,
      onDeleteLocal;
  final bool Function(LibraryEntry)? canQueue, canRemove, canDeleteLocal;
  final bool Function(List<LibraryEntry>)? onMarkRead, onMarkUnread;
  final Widget Function(BuildContext, SeriesVolumeSelectionControls) builder;

  @override
  State<SeriesVolumeSelection> createState() => _SeriesVolumeSelectionState();
}

class _SeriesVolumeSelectionState extends State<SeriesVolumeSelection> {
  final _ids = <DocumentId>{};
  bool _active = false;
  bool _busy = false;

  bool _canQueue(LibraryEntry entry) =>
      widget.onQueue != null && widget.canQueue?.call(entry) == true;

  bool _canRemove(LibraryEntry entry) =>
      widget.onRemove != null && widget.canRemove?.call(entry) == true;

  bool _canDeleteLocal(LibraryEntry entry) =>
      widget.onDeleteLocal != null &&
      widget.canDeleteLocal?.call(entry) == true;

  bool _canMarkUnread(LibraryEntry entry) => entry.isRead || entry.isReading;

  bool _canSelect(LibraryEntry entry) =>
      widget.onRename != null ||
      widget.onCrop != null ||
      widget.onMove != null ||
      (widget.onMarkRead != null && !entry.isRead) ||
      (widget.onMarkUnread != null && _canMarkUnread(entry)) ||
      _canQueue(entry) ||
      _canRemove(entry) ||
      _canDeleteLocal(entry);

  @override
  void didUpdateWidget(covariant SeriesVolumeSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ids.isEmpty) return;
    final currentIds = widget.documents
        .map((entry) => entry.document.id)
        .toSet();
    _ids.retainAll(currentIds);
  }

  ({bool? selected, VoidCallback? onToggle}) _selectionFor(LibraryEntry entry) {
    if (!_active) return (selected: null, onToggle: null);
    final id = entry.document.id;
    final selected = _ids.contains(id);
    return (
      selected: selected,
      onToggle: _busy || (!selected && !_canSelect(entry))
          ? null
          : () => setState(() {
              if (!_ids.remove(id)) _ids.add(id);
            }),
    );
  }

  Future<void> _perform(
    Future<bool> Function(List<LibraryEntry>) action,
    List<LibraryEntry> entries,
  ) async {
    if (_busy || entries.isEmpty) return;
    setState(() => _busy = true);
    var completed = false;
    try {
      completed = await action(entries);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (completed) {
            _active = false;
            _ids.clear();
          }
        });
      }
    }
  }

  void _toggle() {
    setState(() {
      _active = !_active;
      _ids.clear();
    });
  }

  Widget _buildToggle(BuildContext context, VoidCallback? onToggle) {
    final palette = CNPalette.of(context);
    final label = _active ? tr('退出多选') : tr('多选');
    final touch = CNTheme.usesTouchLayout(context);
    return IconButton(
      tooltip: label,
      isSelected: _active,
      style: usesDesktopLibraryChrome(context)
          ? macLibraryIconStyle(
              context,
              active: _active,
              size: const Size.square(32),
            )
          : touch
          ? seriesVolumeTouchStyle(
              context,
              foreground: _active ? palette.accent : palette.textSecondary,
            )
          : CNCompactWindowToolbar.buttonStyle(
              context,
              foregroundColor: _active ? palette.accent : palette.textSecondary,
            ),
      onPressed: onToggle,
      icon: Semantics(
        label: label,
        child: const CNSystemSymbol(
          'checkmark.square',
          fallback: CupertinoIcons.checkmark_square,
          size: 20,
        ),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final palette = CNPalette.of(context);
    final eligible = {
      for (final entry in widget.documents)
        if (_canSelect(entry)) entry.document.id,
    };
    final selectionStyle = TextButton.styleFrom(
      foregroundColor: palette.textSecondary,
      textStyle: CNTheme.withSystemFont(const TextStyle(fontSize: 12)),
      minimumSize: const Size(0, 28),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final selected = widget.documents
        .where((entry) => _ids.contains(entry.document.id))
        .toList();
    final queue = selected.where(_canQueue).toList();
    final remove = selected.where(_canRemove).toList();
    final local = selected.where(_canDeleteLocal).toList();
    final onQueue = widget.onQueue;
    final onRemove = widget.onRemove;
    final onRename = widget.onRename;
    final onCrop = widget.onCrop;
    final onMarkRead = widget.onMarkRead;
    final onMarkUnread = widget.onMarkUnread;
    final onMove = widget.onMove;
    final onDeleteLocal = widget.onDeleteLocal;
    final unread = selected.where((entry) => !entry.isRead).toList();
    final readOrReading = selected.where(_canMarkUnread).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Material(
        color: palette.hover.withValues(alpha: .45),
        borderRadius: CNRadius.control,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  trf('已选 {count} 项', {'count': _ids.length}),
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ),
              Wrap(
                children: [
                  TextButton(
                    style: selectionStyle,
                    onPressed: _busy || eligible.every(_ids.contains)
                        ? null
                        : () => setState(() => _ids.addAll(eligible)),
                    child: Text(widget.selectAllLabel ?? tr('全选')),
                  ),
                  TextButton(
                    style: selectionStyle,
                    onPressed: _busy || eligible.isEmpty
                        ? null
                        : () => setState(() {
                            final unselected = eligible.difference(_ids);
                            _ids.removeAll(eligible);
                            _ids.addAll(unselected);
                          }),
                    child: Text(tr('反选')),
                  ),
                  TextButton(
                    style: selectionStyle,
                    onPressed: _busy || _ids.isEmpty
                        ? null
                        : () => setState(_ids.clear),
                    child: Text(tr('清空选择')),
                  ),
                ],
              ),
              if (onMarkRead != null)
                TextButton.icon(
                  onPressed: !_busy && unread.isNotEmpty
                      ? () => _perform(
                          (entries) async => onMarkRead(entries),
                          unread,
                        )
                      : null,
                  icon: const Icon(CupertinoIcons.checkmark_circle, size: 16),
                  label: Text(tr('标记所选为已读')),
                ),
              if (onMarkUnread != null)
                TextButton.icon(
                  onPressed: !_busy && readOrReading.isNotEmpty
                      ? () => _perform(
                          (entries) async => onMarkUnread(entries),
                          readOrReading,
                        )
                      : null,
                  icon: const Icon(CupertinoIcons.circle, size: 15),
                  label: Text(tr('标为未读')),
                ),
              if (onMove != null)
                TextButton.icon(
                  onPressed: !_busy && selected.isNotEmpty
                      ? () => _perform(onMove, selected)
                      : null,
                  icon: const Icon(CupertinoIcons.folder, size: 15),
                  label: Text(tr('移入其他系列…')),
                ),
              if (onQueue != null)
                TextButton.icon(
                  onPressed: !_busy && queue.isNotEmpty
                      ? () => _perform(onQueue, queue)
                      : null,
                  icon: const CNSystemSymbol(
                    'icloud.and.arrow.down',
                    fallback: CupertinoIcons.cloud_download,
                    size: 16,
                  ),
                  label: Text(tr('下载所选')),
                ),
              if (onRemove != null)
                TextButton.icon(
                  onPressed: !_busy && remove.isNotEmpty
                      ? () => _perform(onRemove, remove)
                      : null,
                  icon: const Icon(CupertinoIcons.trash, size: 15),
                  label: Text(tr('移除下载')),
                ),
              if (onDeleteLocal != null)
                TextButton.icon(
                  onPressed: !_busy && local.isNotEmpty
                      ? () => _perform(onDeleteLocal, local)
                      : null,
                  icon: const Icon(CupertinoIcons.trash, size: 15),
                  label: Text(tr('删除本地副本…')),
                ),
              if (onRename != null)
                IconButton(
                  tooltip: tr('批量修改卷名'),
                  color: palette.textSecondary,
                  onPressed: !_busy && selected.isNotEmpty
                      ? () => _perform(onRename, selected)
                      : null,
                  icon: const CNSystemSymbol(
                    'pencil',
                    fallback: CupertinoIcons.pencil,
                    size: 19,
                  ),
                ),
              if (onCrop != null)
                IconButton(
                  tooltip: tr('批量裁剪封面'),
                  color: palette.textSecondary,
                  onPressed: !_busy && selected.isNotEmpty
                      ? () => _perform(onCrop, selected)
                      : null,
                  icon: const CNSystemSymbol(
                    'crop',
                    fallback: CupertinoIcons.crop,
                    size: 19,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canToggle = _active || widget.documents.any(_canSelect);
    final onToggle = canToggle && !_busy ? _toggle : null;
    return widget.builder(context, (
      active: _active,
      onToggle: onToggle,
      toggleButton: canToggle ? _buildToggle(context, onToggle) : null,
      actionBar: _active ? _buildActions(context) : null,
      forEntry: _selectionFor,
    ));
  }
}
