import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'editorial_catalog_document.dart';
import 'editorial_dialog.dart';
import 'editorial_entry.dart';
import 'editorial_session.dart';
import 'online_metadata_client.dart';
import 'online_metadata_dialog.dart';

/// Explicit dependencies shared by the window toolbar and book detail routes.
/// It does not keep a second library, modify preferences or open files eagerly.
class EditorialAccessScope extends InheritedWidget {
  const EditorialAccessScope({
    super.key,
    required this.catalog,
    required this.openDocument,
    required this.onChanged,
    required super.child,
    this.native,
    this.searcher,
  });
  final LibraryCatalog catalog;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final VoidCallback onChanged;
  final NativeEditorial? native;
  final OnlineMetadataSearcher? searcher;

  static EditorialAccessScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EditorialAccessScope>();
  bool get supported => catalog is SqliteLibraryCatalog;

  Future<void> edit(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    final entry = library.browseDocument(id);
    if (entry == null) return;
    await openLibraryEditorial(context, catalog: library, entry: entry,
        openDocument: openDocument, native: native);
    onChanged();
  }

  Future<void> match(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    ComicDocument? document;
    try {
      document = editorialCatalogSnapshot(library, id);
      final session = EditorialSession(
        catalog: library, document: document, native: native ?? NativeEditorial(),
        localPath: null, readable: false,
      );
      final adopted = await showDialog<bool>(
        context: context,
        builder: (_) => OnlineMetadataReviewDialog(session: session, searcher: searcher),
      );
      if (!context.mounted || adopted != true || !session.dirty) return;
      final choice = await showDialog<_SaveChoice>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _MatchedMetadataSave(session: session),
      );
      if (!context.mounted) return;
      if (choice == _SaveChoice.edit) {
        await showEditorialDialog(context, session,
            pageIndex: (session.entry.progress?.pageIndex ?? 0).clamp(0, document.pageCount - 1));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is StateError ? error.message.toString()
              : '资料匹配未完成；书库记录和漫画文件保持不变。'),
        ));
      }
    } finally {
      await document?.close();
      onChanged();
    }
  }

  @override
  bool updateShouldNotify(EditorialAccessScope old) =>
      old.catalog != catalog || old.openDocument != openDocument ||
      old.onChanged != onChanged || old.native != native || old.searcher != searcher;
}

/// Visible window-level entry, so it does not depend on right-click menus or a
/// hover-only information button. A single workflow owns the selection dialog.
class EditorialToolbarButton extends StatefulWidget {
  const EditorialToolbarButton({super.key});
  @override
  State<EditorialToolbarButton> createState() => _EditorialToolbarButtonState();
}

class _EditorialToolbarButtonState extends State<EditorialToolbarButton> {
  bool _busy = false;
  Future<void> _open(EditorialAccessScope access) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final choice = await showDialog<({DocumentId id, bool online})>(
        context: context,
        builder: (_) => _VolumeMetadataPicker(catalog: access.catalog),
      );
      if (!mounted || choice == null) return;
      if (choice.online) {
        await access.match(context, choice.id);
      } else {
        await access.edit(context, choice.id);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = EditorialAccessScope.maybeOf(context);
    if (access == null || !access.supported) return const SizedBox.shrink();
    final compact = MediaQuery.sizeOf(context).width < 430;
    return Tooltip(
      message: '卷册资料：在线匹配元数据、编辑目录与资料',
      child: compact
          ? IconButton(key: const ValueKey('library-metadata-entry'),
              tooltip: '卷册资料', onPressed: _busy ? null : () => _open(access),
              icon: const Icon(Icons.manage_search, size: 20))
          : TextButton.icon(key: const ValueKey('library-metadata-entry'),
              onPressed: _busy ? null : () => _open(access),
              icon: const Icon(Icons.manage_search, size: 18),
              label: const Text('卷册资料')),
    );
  }
}

enum _SaveChoice { saved, edit, discard }

class _MatchedMetadataSave extends StatefulWidget {
  const _MatchedMetadataSave({required this.session});
  final EditorialSession session;
  @override
  State<_MatchedMetadataSave> createState() => _MatchedMetadataSaveState();
}

class _MatchedMetadataSaveState extends State<_MatchedMetadataSave> {
  bool _saving = false;
  String? _error;
  Future<void> _save() async {
    if (_saving) return;
    setState(() { _saving = true; _error = null; });
    try {
      await widget.session.save();
      if (mounted) Navigator.pop(context, _SaveChoice.saved);
    } catch (_) {
      if (mounted) setState(() {
        _saving = false;
        _error = '保存未完成。可能有并发修改或存储错误；本次草稿仍保留，可进入完整整理器核对。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: CNDialog(
      title: const Text('保存匹配的卷册资料'),
      maxWidth: 540,
      content: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${widget.session.entry.series.title} · ${volumeDisplayName(widget.session.entry)}'),
          const SizedBox(height: 12),
          const Text('所选候选已加入本次草稿，尚未写入书库。保存只更新漫笺资料，不修改漫画或网盘文件，也不覆盖个人笔记与阅读进度。'),
          if (_saving) const Padding(padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator()),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ]),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, _SaveChoice.discard),
            child: const Text('放弃本次草稿')),
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, _SaveChoice.edit),
            child: const Text('继续编辑')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('保存到书库')),
      ],
    ),
  );
}

class _VolumeMetadataPicker extends StatefulWidget {
  const _VolumeMetadataPicker({required this.catalog});
  final LibraryCatalog catalog;
  @override
  State<_VolumeMetadataPicker> createState() => _VolumeMetadataPickerState();
}

class _VolumeMetadataPickerState extends State<_VolumeMetadataPicker> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  DocumentId? _selected;
  late final List<LibraryEntry> _entries = widget.catalog.browseEntries.toList();

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = _entries.where((entry) =>
      '${entry.series.title} ${entry.series.originalTitle ?? ''} ${entry.publication.title} '
      '${entry.document.title ?? ''} ${entry.edition ?? ''}'
          .toLowerCase().contains(_query.toLowerCase())).toList();
    final selected = _selected == null ? null : widget.catalog.browseDocument(_selected!);
    final canMatch = selected != null && selected.document.fingerprint?.isNotEmpty == true &&
        selected.document.pageCount > 0;
    void choose(bool online) {
      if (selected == null) return;
      Navigator.pop(context, (id: selected.document.id, online: online));
    }
    return CNDialog(
      title: const Text('卷册资料'), maxWidth: 720,
      content: SizedBox(width: 640,
        height: math.min(500.0, MediaQuery.sizeOf(context).height * .62),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('先选择具体一卷，再在线匹配书目，或编辑该卷的章节与资料。不会自动批量刮削。'),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('metadata-volume-search'), controller: _search,
            decoration: const InputDecoration(labelText: '搜索作品、卷名或版本',
                prefixIcon: Icon(Icons.search), isDense: true),
            onChanged: (value) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 150), () {
                if (mounted) setState(() => _query = value.trim());
              });
            }),
          const SizedBox(height: 8),
          Expanded(child: results.isEmpty
              ? const Center(child: Text('没有找到卷册。'))
              : ListView.builder(itemCount: math.min(results.length, 250),
                  itemBuilder: (context, index) {
                    final entry = results[index];
                    return ListTile(
                      key: ValueKey('metadata-volume-${entry.document.id.value}'),
                      selected: _selected == entry.document.id,
                      leading: Icon(_selected == entry.document.id
                          ? Icons.radio_button_checked : Icons.radio_button_off),
                      title: Text(entry.series.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${volumeDisplayName(entry, includeVolumeTitle: true)}'
                          '${entry.edition == null ? '' : ' · ${entry.edition}'}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => setState(() => _selected = entry.document.id),
                    );
                  })),
          if (results.length > 250) const Text('仅显示前 250 项，请输入更多文字缩小范围。'),
          if (selected != null && !canMatch)
            const Text('此卷尚未建立稳定页面记录。请先打开一次漫画，再在线匹配资料。'),
        ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        TextButton(onPressed: selected == null ? null : () => choose(false),
            child: const Text('编辑目录与资料')),
        FilledButton.icon(onPressed: canMatch ? () => choose(true) : null,
            icon: const Icon(Icons.travel_explore), label: const Text('在线匹配本卷')),
      ],
    );
  }
}
