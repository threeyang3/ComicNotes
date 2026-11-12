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
import 'editorial_volume_picker.dart';
import 'online_metadata_client.dart';
import 'online_metadata_dialog.dart';

/// Explicit dependencies shared by the toolbar and book-detail routes. The
/// scope neither owns another catalog nor opens files before the user asks.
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

  void _notifySaved() {
    try {
      onChanged();
    } catch (error, stack) {
      // The transaction already committed. A view refresh must not report that
      // the book was not saved, or cause callers to repeat a successful write.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'comicnotes metadata',
          context: ErrorDescription(
            'while refreshing a committed metadata edit',
          ),
        ),
      );
    }
  }

  Future<void> edit(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    final entry = library.summaryForDocument(id);
    if (entry == null) return;
    final result = await openLibraryEditorial(
      context,
      catalog: library,
      entry: entry,
      openDocument: openDocument,
      native: native,
    );
    if (result?.saved == true) _notifySaved();
  }

  Future<void> match(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    ComicDocument? document;
    var saved = false;
    try {
      document = editorialCatalogSnapshot(library, id);
      final session = EditorialSession(
        catalog: library,
        document: document,
        native: native ?? NativeEditorial(),
        localPath: null,
        readable: false,
      );
      final adopted = await showDialog<bool>(
        context: context,
        builder: (_) =>
            OnlineMetadataReviewDialog(session: session, searcher: searcher),
      );
      if (!context.mounted || adopted != true || !session.dirty) return;
      final choice = await showDialog<_SaveChoice>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _MatchedMetadataSave(session: session),
      );
      saved = choice == _SaveChoice.saved;
      if (!context.mounted) return;
      if (choice == _SaveChoice.edit) {
        final result = await showEditorialDialog(
          context,
          session,
          pageIndex: (session.initialEntry.progress?.pageIndex ?? 0).clamp(
            0,
            document.pageCount - 1,
          ),
        );
        saved = result?.saved == true;
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message.toString()
                  : '资料匹配未完成；请重新打开后核对，漫画原文件未修改。',
            ),
          ),
        );
      }
    } finally {
      try {
        await document?.close();
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'comicnotes metadata',
            context: ErrorDescription(
              'while closing a catalog-only metadata view',
            ),
          ),
        );
      }
      // Merely opening or cancelling a lookup must not rebuild the library.
      if (saved) _notifySaved();
    }
  }

  @override
  bool updateShouldNotify(EditorialAccessScope old) =>
      old.catalog != catalog ||
      old.openDocument != openDocument ||
      old.onChanged != onChanged ||
      old.native != native ||
      old.searcher != searcher;
}

class EditorialToolbarButton extends StatefulWidget {
  const EditorialToolbarButton({super.key});
  @override
  State<EditorialToolbarButton> createState() => _EditorialToolbarButtonState();
}

class _EditorialToolbarButtonState extends State<EditorialToolbarButton> {
  bool _busy = false;

  Future<void> _open(EditorialAccessScope access) async {
    final catalog = access.catalog;
    if (_busy || catalog is! SqliteLibraryCatalog) return;
    setState(() => _busy = true);
    try {
      final choice = await showDialog<EditorialVolumeChoice>(
        context: context,
        builder: (_) => EditorialVolumePicker(catalog: catalog),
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
    final action = _busy ? null : () => _open(access);
    if (compact) {
      return IconButton(
        key: const ValueKey('library-metadata-entry'),
        tooltip: '卷册资料：在线匹配、编辑目录与资料',
        style: CNCompactWindowToolbar.buttonStyle(context),
        onPressed: action,
        icon: const Icon(CupertinoIcons.doc_text, size: 17),
      );
    }
    return Tooltip(
      message: '在线匹配元数据、编辑目录与资料',
      child: TextButton.icon(
        key: const ValueKey('library-metadata-entry'),
        style: TextButton.styleFrom(
          foregroundColor: CNPalette.of(context).textSecondary,
          minimumSize: const Size(0, 30),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: action,
        icon: const Icon(CupertinoIcons.doc_text, size: 17),
        label: const Text('卷册资料', style: TextStyle(fontSize: 13)),
      ),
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
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.session.save();
      if (mounted) Navigator.pop(context, _SaveChoice.saved);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存未完成。可能有并发修改或存储错误；本次草稿仍保留，可进入完整整理器核对。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // The book may be removed elsewhere while this dialog is open. Render the
    // pinned identity; save performs the live version/ownership recheck.
    final entry = widget.session.initialEntry;
    return PopScope(
      canPop: false,
      child: CNDialog(
        title: const Text('保存匹配的卷册资料'),
        maxWidth: 540,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${entry.series.title} · ${volumeDisplayName(entry)}'),
            const SizedBox(height: 12),
            const Text('所选候选已加入本次草稿，尚未写入书库。保存不修改漫画或网盘文件，也不覆盖个人笔记与阅读进度。'),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () => Navigator.pop(context, _SaveChoice.discard),
            child: const Text('放弃本次草稿'),
          ),
          TextButton(
            onPressed: _saving
                ? null
                : () => Navigator.pop(context, _SaveChoice.edit),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存到书库'),
          ),
        ],
      ),
    );
  }
}
