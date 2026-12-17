import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../catalogs/online_catalog_service.dart';
import 'batch_chapter_review.dart';
import 'batch_volume_metadata_dialog.dart';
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
    this.editorialSuggestionsForSeries,
  });
  final LibraryCatalog catalog;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final VoidCallback onChanged;
  final NativeEditorial? native;
  final OnlineMetadataSearcher? searcher;
  final List<MetadataSuggestion> Function(SeriesId)?
  editorialSuggestionsForSeries;

  List<MetadataSuggestion> _suggestions(LibraryEntry entry) =>
      editorialSuggestionsForSeries?.call(entry.series.id) ?? const [];

  static EditorialAccessScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EditorialAccessScope>();
  bool get supported => catalog is SqliteLibraryCatalog;

  bool isReadOnlyMetadata(DocumentId id) =>
      OnlineCatalogService.maybeOf(catalog)?.isReadOnlyMetadataDocument(id) ==
      true;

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

  Future<bool> edit(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return false;
    if (isReadOnlyMetadata(id)) return false;
    final entry = library.summaryForDocument(id);
    if (entry == null) return false;
    final result = await openLibraryEditorial(
      context,
      catalog: library,
      entry: entry,
      openDocument: openDocument,
      native: native,
      suggestions: _suggestions(entry),
    );
    final saved = result?.saved == true;
    if (saved) _notifySaved();
    return saved;
  }

  Future<void> match(BuildContext context, DocumentId id) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    final entry = library.summaryForDocument(id);
    if (entry == null) return;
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
        suggestions: _suggestions(entry),
      );
      final adopted = await showDialog<OnlineMetadataReviewResult>(
        context: context,
        builder: (_) =>
            OnlineMetadataReviewDialog(session: session, searcher: searcher),
      );
      saved = adopted == OnlineMetadataReviewResult.saved;
      if (!context.mounted) return;
      if (adopted == OnlineMetadataReviewResult.draft) {
        final result = await showEditorialDialog(
          context,
          session,
          pageIndex: (session.initialEntry.progress?.pageIndex ?? 0).clamp(
            0,
            document.pageCount - 1,
          ),
          startInMetadata: true,
        );
        saved = result?.saved == true;
      }
    } catch (error) {
      if (context.mounted) {
        cnShowNotice(
          context,
          CNNotice(
            title: error is StateError
                ? error.message.toString()
                : tr('资料匹配未完成；请重新打开后核对，漫画原文件未修改。'),
            kind: CNNoticeKind.error,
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
      if (saved) {
        _notifySaved();
        if (context.mounted) {
          cnShowNotice(
            context,
            CNNotice(title: tr('匹配资料已保存到书库'), kind: CNNoticeKind.success),
          );
        }
      }
    }
  }

  Future<void> openBatchMetadata(
    BuildContext context,
    Iterable<LibraryEntry> entries,
  ) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    await showBatchVolumeMetadataDialog(
      context,
      catalog: library,
      entries: entries,
      native: native,
      searcher: searcher,
      onSaved: _notifySaved,
    );
  }

  Future<void> openSeries(
    BuildContext context,
    SeriesId seriesId, {
    Iterable<LibraryEntry>? editionEntries,
  }) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog) return;
    final choice = await showDialog<EditorialVolumeChoice>(
      context: context,
      builder: (_) => EditorialVolumePicker(
        catalog: library,
        seriesId: seriesId,
        canBatchMetadata: editionEntries?.isNotEmpty == true,
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice.batchMetadata && editionEntries != null) {
      await openBatchMetadata(context, editionEntries);
    } else if (choice.batch.isNotEmpty) {
      await openBatchChapters(context, choice.batch);
    } else if (choice.id case final id?) {
      if (choice.online) {
        await match(context, id);
      } else {
        await edit(context, id);
      }
    }
  }

  Future<bool> openBatchChapters(
    BuildContext context,
    List<DocumentId> ids,
  ) async {
    final library = catalog;
    if (library is! SqliteLibraryCatalog || ids.isEmpty) return false;
    var saved = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BatchChapterReviewDialog(
        catalog: library,
        ids: ids,
        openDocument: openDocument,
        native: native ?? NativeEditorial(),
        onSaved: () {
          saved = true;
          _notifySaved();
        },
      ),
    );
    return saved;
  }

  @override
  bool updateShouldNotify(EditorialAccessScope old) =>
      old.catalog != catalog ||
      old.openDocument != openDocument ||
      old.onChanged != onChanged ||
      old.native != native ||
      old.searcher != searcher ||
      old.editorialSuggestionsForSeries != editorialSuggestionsForSeries;
}

class SeriesEditorialButton extends StatefulWidget {
  const SeriesEditorialButton({super.key, required this.seriesId});

  final SeriesId seriesId;
  @override
  State<SeriesEditorialButton> createState() => _SeriesEditorialButtonState();
}

class _SeriesEditorialButtonState extends State<SeriesEditorialButton> {
  bool _busy = false;

  Future<void> _open(EditorialAccessScope access) async {
    if (_busy || !access.supported) return;
    setState(() => _busy = true);
    try {
      await access.openSeries(context, widget.seriesId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = EditorialAccessScope.maybeOf(context);
    if (access == null || !access.supported) return const SizedBox.shrink();
    return IconButton(
      key: const ValueKey('series-metadata-entry'),
      tooltip: tr('卷册资料'),
      style: CNCompactWindowToolbar.buttonStyle(context),
      onPressed: _busy ? null : () => _open(access),
      icon: const Icon(CupertinoIcons.doc_text, size: 16),
    );
  }
}
