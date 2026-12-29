import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_ipad/comicnotes_ipad.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import '../../platform/directory_access.dart';
import '../../platform/mobile_file_transfer.dart';
import '../library/library_window_toolbar.dart'
    show LibraryPageTools, LibraryWindowCount;
import 'note_attachments.dart';
import 'note_editor.dart';
import 'note_export_service.dart';
import 'note_previews.dart';
import 'note_controls.dart';
import 'note_image_clipboard.dart';
import 'note_html_export_service.dart';
import 'eagle_export_service.dart';
import 'note_native_panels.dart';
import 'note_sources.dart';
import 'note_backup.dart';
import 'note_tag_manager.dart';
import 'note_publication_panel.dart';
import 'note_publication_service.dart';
import 'note_publication_store.dart';
import 'saved_note_views.dart';
import 'note_source_link.dart';
import 'note_gallery_layout.dart';
import 'note_layout_glyph.dart';
import 'note_workspace_sources.dart';
import '../privacy/privacy_space_controller.dart';
import '../settings/app_preferences.dart';
export 'note_previews.dart';

const _workspaceKinds = [AnnotationKind.region, AnnotationKind.pageNote];
String get _bookmarkLocation => tr('页面书签可在阅读器的页面与笔记导航中查看。');

List<NoteGalleryItem> galleryNotes(
  LibraryCatalog catalog,
  AnnotationStore store,
  String text,
) {
  final entries = {for (final e in catalog.entries) e.document.id: e};
  AnnotationQuery query(int limit) => AnnotationQuery(
    kinds: _workspaceKinds,
    text: text,
    sourceMatchDocumentIds: noteSourceIdsMatching(entries.values, text),
    limit: limit,
  );
  return store
      .query(query(store.count(query(1)).clamp(1, 1 << 30)))
      .map(
        (n) => NoteGalleryItem(
          entries[n.documentId] ?? unavailableNoteSource(n),
          n,
          sourceAvailable: entries.containsKey(n.documentId),
        ),
      )
      .toList();
}

typedef _Scope = NoteViewScope;

enum _ExportFormat { markdown, obsidian, html, eagle, publication }

enum _Maintenance { backup, restore, attachments, tags, cleanTrash, vocabulary }

enum _SelectionAction { page, invertPage, all }

enum _OrganizationAction { add, remove, replace, inbox, organized }

enum _NoteDetailAction { copyText, copyLink, filterPage, review, trash }

enum _NoteTransition { discard, save }

enum _SavedViewAction { open, save, rename, update, copy, delete }

class NotesGallery extends StatefulWidget {
  const NotesGallery({
    super.key,
    required this.catalog,
    required this.store,
    required this.openDocument,
    required this.onRead,
    this.attachments,
    this.savedViews,
    this.publications,
    this.preferences,
    this.syncRevision = 0,
    this.pageTools,
    this.showHeading = true,
    this.windowCount,
    this.phone = false,
    this.onOpenVocabulary,
    this.privacy,
  });
  final LibraryCatalog catalog;
  final AnnotationStore store;
  final NoteAttachments? attachments;
  final SavedNoteViews? savedViews;
  final NotePublicationStore? publications;
  final AppPreferencesStore? preferences;
  final int syncRevision;
  final Widget Function(List<Widget> actions)? pageTools;
  final bool showHeading;
  final ValueNotifier<LibraryWindowCount?>? windowCount;
  final bool phone;
  final PrivacySpaceController? privacy;

  /// Optional reading aid, reached through the existing management menu.
  final Future<void> Function()? onOpenVocabulary;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<void> Function(LibraryEntry, Annotation) onRead;
  @override
  State<NotesGallery> createState() => NotesGalleryState();
}

class NotesGalleryState extends State<NotesGallery> {
  Future<void> openAgentAction(String action) async {
    if (!await confirmLeave() || !mounted) return;
    switch (action) {
      case 'exportNotesMarkdown':
        await _export(_ExportFormat.markdown);
      case 'exportNotesHtml':
        await _export(_ExportFormat.html);
      case 'exportNotesEagle':
        await _export(_ExportFormat.eagle);
      case 'publishNotes':
        await _export(_ExportFormat.publication);
      case 'backupNotes':
        await _maintain(_Maintenance.backup);
      case 'restoreNotes':
        await _maintain(_Maintenance.restore);
      case 'noteTags':
        await _maintain(_Maintenance.tags);
      case 'noteTrash':
        if (!_trash) await _toggleTrash();
    }
  }

  late final _thumbnails = NoteThumbnails(
    widget.openDocument,
    attachments: widget.attachments,
  );
  late final _service = NoteService(widget.store);
  late final _preferences = widget.preferences ?? AppPreferencesStore();
  final _search = TextEditingController();
  final _searchKey = GlobalKey(debugLabel: 'notes-workspace-search');
  final _pageToolsKey = GlobalKey(debugLabel: 'notes-workspace-tools');
  final _filterTags = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'notes-workspace');
  final _reviewFocus = FocusNode(debugLabel: 'note-review-navigation');
  final _checked = <AnnotationId, Annotation>{};
  GlobalKey<NoteComposerState> _editorKey = GlobalKey();
  Timer? _debounce;
  String _query = '';
  _Scope _scope = _Scope.all;
  late final _savedViews = widget.savedViews ?? SavedNoteViews();
  String? _activeViewId;
  NoteViewRange? _pinnedRange;
  bool _pinnedRangeUnavailable = false;
  AnnotationKind? _kind;
  AnnotationReviewStatus? _reviewStatus;
  bool _trash = false, _maintaining = false;
  final _tags = <String>{};
  AnnotationTagMatch _tagMatch = AnnotationTagMatch.all;
  AnnotationSort _sort = AnnotationSort.updatedAt;
  DocumentId? _reference;
  PageId? _referencePage;
  bool _exporting = false, _cancelExport = false;
  bool _publishingAndroidExport = false;
  bool _selectionMode = false;
  AnnotationId? _selectionAnchor;
  bool _selectingDetail = false;
  final _previewRatios = <AnnotationId, double>{};
  Timer? _previewRelayoutTimer;
  final Map<Object, double> _footerExtentCache = {};
  bool _publishing = false;
  AnnotationId? _copying;
  int _page = 0, _total = 0;
  static const _pageSize = 48;
  List<NoteGalleryItem> _items = [];
  late NoteWorkspaceSources _sources;
  List<LibraryEntry> get _entries => _sources.entries;
  List<String> _recentTags = [];
  NoteGalleryItem? _selected;
  Route<void>? _detailRoute;
  Future<NoteSourceHealth>? _selectedHealth;
  List<AnnotationId> _reviewIds = const [];
  int _reviewIndex = 0;
  double? _reviewScroll;
  bool _confirmingTransition = false;
  CancellationController? _detailImageRequest;
  Future<Uint8List?>? _detailImage;
  bool get _reviewing => _reviewIds.isNotEmpty;
  bool _repairing = false;
  bool _inlineDetail = false;
  bool _wideFiltersOpen = false;
  StateSetter? _filtersRefresh;

  @override
  void initState() {
    super.initState();
    _preferences.addListener(_displayChanged);
    widget.privacy?.addListener(_privacyChanged);
    _reload(reset: false);
  }

  void _privacyChanged() {
    if (!mounted) return;
    setState(() {
      _reload(reset: false);
      if (_selected case final item?
          when !_sources.visibility.includes(item.note)) {
        _finishReviewForFilterChange();
        final route = _detailRoute;
        _detailRoute = null;
        if (route != null) route.navigator?.removeRoute(route);
      } else if (_reviewing) {
        final current = _selected?.note.id;
        final count = widget.store.count(_filter());
        final ids = count == 0
            ? const <AnnotationId>[]
            : widget.store.queryIds(_filter(offset: 0, limit: count));
        final index = ids.indexWhere((id) => id == current);
        if (index < 0) {
          _finishReviewForFilterChange();
        } else {
          _reviewIds = ids;
          _reviewIndex = index;
        }
      }
    });
    _filtersRefresh?.call(() {});
  }

  void _displayChanged() {
    if (mounted) setState(() {});
  }

  void _setLayout(NoteGalleryLayout layout) {
    try {
      _preferences.setNoteGalleryLayout(layout);
    } catch (_) {
      _message(tr('显示方式未保存，请重试。'), kind: CNNoticeKind.error);
    }
  }

  void _toggleWorkGrouping() {
    try {
      _preferences.setNoteGalleryGroupByWork(
        !_preferences.value.noteGalleryGroupByWork,
      );
    } catch (_) {
      _message(tr('分组设置未保存，请重试。'), kind: CNNoticeKind.error);
    }
  }

  void _setCardWidth(double width) {
    try {
      _preferences.setNoteGalleryCardWidth(width);
    } catch (_) {
      _message(tr('卡片大小未保存，请重试。'), kind: CNNoticeKind.error);
    }
  }

  @override
  void didUpdateWidget(covariant NotesGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.privacy != widget.privacy) {
      oldWidget.privacy?.removeListener(_privacyChanged);
      widget.privacy?.addListener(_privacyChanged);
      _privacyChanged();
      return;
    }
    if (oldWidget.syncRevision != widget.syncRevision) _reload(reset: false);
  }

  LibraryEntry? get _referenceEntry => _sources.entryFor(_reference);

  NoteViewRange get _viewRange =>
      _pinnedRange ??
      (
        scope: _scope,
        identity: switch (_scope) {
          _Scope.all => null,
          _Scope.series => _sources.seriesIdentityFor(_reference),
          _Scope.volume => _sources.publicationIdentityFor(_reference),
          _Scope.page => _reference,
        },
        page: _scope == _Scope.page ? _referencePage : null,
      );

  bool get _hasSearchFilters =>
      _viewRange.scope != _Scope.all ||
      _query.trim().isNotEmpty ||
      _tags.isNotEmpty ||
      _kind != null ||
      _reviewStatus != null;

  LibraryWindowCount get _workspaceCount => (
    label: trf('{count} 则笔记', {'count': _total}),
    semanticsLabel: _hasSearchFilters
        ? trf('筛选结果，共 {count} 则笔记', {'count': _total})
        : null,
  );

  bool _inViewRange(DocumentId id, NoteViewRange range) =>
      switch (range.identity) {
        SeriesId() => _sources.seriesIdentityFor(id) == range.identity,
        PublicationId() =>
          _sources.publicationIdentityFor(id) == range.identity,
        DocumentId() => id == range.identity,
        _ => range.scope == NoteViewScope.all,
      };

  AnnotationQuery _filter({int? limit, int? offset}) {
    final range = _viewRange;
    return AnnotationQuery(
      visibility: _sources.visibility,
      deletion: _trash ? AnnotationDeletion.deleted : AnnotationDeletion.active,
      reviewStatus: _reviewStatus,
      // Keep an old bookmark-only view empty until the user changes its filter.
      documentIds:
          _kind == AnnotationKind.bookmark ||
              _pinnedRangeUnavailable ||
              (range.scope == NoteViewScope.page && range.page == null)
          ? const []
          : range.scope == NoteViewScope.all
          ? null
          : _entries
                .map((e) => e.document.id)
                .where((id) => _inViewRange(id, range)),
      pageId: range.page,
      kinds: switch (_kind) {
        final AnnotationKind kind when _workspaceKinds.contains(kind) => [kind],
        _ => _workspaceKinds,
      },
      tags: _tags,
      tagMatch: _tagMatch,
      text: _query,
      sourceMatchDocumentIds: noteSourceIdsMatching(_entries, _query),
      documentOrder: _sort == AnnotationSort.readingOrder
          ? _entries.map((e) => e.document.id)
          : const [],
      sort: _sort,
      offset: offset ?? _page * _pageSize,
      limit: limit ?? _pageSize,
    );
  }

  void _reload({bool reset = true}) {
    _sources = NoteWorkspaceSources(
      widget.catalog,
      widget.store,
      kinds: _workspaceKinds,
      privacy: widget.privacy,
    );
    _pinnedRangeUnavailable = false;
    if (_pinnedRange case final range? when range.scope != NoteViewScope.all) {
      final reference = _referenceEntry;
      if (reference == null || !_inViewRange(reference.document.id, range)) {
        _reference = _entries
            .where((e) => _inViewRange(e.document.id, range))
            .firstOrNull
            ?.document
            .id;
      }
      _referencePage = range.page;
      _pinnedRangeUnavailable =
          _reference == null ||
          (range.scope == NoteViewScope.page &&
              !_containsPage(_reference!, range.page!));
    } else if (_referenceEntry == null && _entries.isNotEmpty) {
      final recent = _entries.toList()
        ..sort(
          (a, b) => (b.progress?.updatedAt ?? DateTime(1970)).compareTo(
            a.progress?.updatedAt ?? DateTime(1970),
          ),
        );
      _setReference(recent.first);
    }
    if (reset) {
      _page = 0;
      _resetSelection();
    }
    final filter = _filter();
    _total = widget.store.count(filter);
    if (_page * _pageSize >= _total) {
      _page = _total == 0 ? 0 : (_total - 1) ~/ _pageSize;
    }
    final offset = _page * _pageSize;
    final pageFilter = offset == filter.offset
        ? filter
        : _filter(offset: offset);
    _items = widget.store.query(pageFilter).map(_item).toList();
    if (_checked.isNotEmpty) {
      // A sync can remove notes or move them out of the current filter.
      // Refresh only selected IDs, including valid selections on other pages.
      // The open editor owns its draft and must not be reset by this refresh.
      final current = widget.store
          .query(
            AnnotationQuery(
              annotationIds: _checked.keys,
              deletion: filter.deletion,
              limit: _checked.length,
            ),
          )
          .where(filter.matches)
          .toList();
      _checked
        ..clear()
        ..addEntries(current.map((note) => MapEntry(note.id, note)));
      if (!_checked.containsKey(_selectionAnchor)) _selectionAnchor = null;
      if (_checked.isEmpty) _selectionMode = false;
    }
    final visibleIds = _items.map((item) => item.note.id).toSet();
    _previewRatios.removeWhere((id, _) => !visibleIds.contains(id));
    _recentTags = widget.store.recentTags(
      kinds: _workspaceKinds,
      visibility: _sources.visibility,
    );
    if (reset && _scroll.hasClients) _scroll.jumpTo(0);
  }

  NoteGalleryItem _item(Annotation note) {
    final available = _sources.readableEntryFor(note, widget.catalog);
    return NoteGalleryItem(
      available ?? unavailableNoteSource(note),
      note,
      sourceAvailable: available != null,
    );
  }

  void _setReference(LibraryEntry entry, [Annotation? note]) {
    _pinnedRange = null;
    _reference = entry.document.id;
    _referencePage =
        note?.pageId ??
        entry.progress?.pageId ??
        widget.catalog.pagesForDocument(entry.document.id).firstOrNull?.id ??
        widget.store
            .query(
              AnnotationQuery(
                documentIds: [entry.document.id],
                kinds: _workspaceKinds,
                limit: 1,
              ),
            )
            .firstOrNull
            ?.pageId;
  }

  bool _containsPage(DocumentId document, PageId page) =>
      widget.catalog
          .pagesForDocument(document)
          .any((item) => item.id == page) ||
      widget.store.count(
            AnnotationQuery(
              documentIds: [document],
              pageId: page,
              kinds: _workspaceKinds,
              deletion: AnnotationDeletion.all,
            ),
          ) >
          0;

  Future<void> _change(VoidCallback change) async {
    final wasReviewing = _reviewing;
    if (wasReviewing) {
      if (!await _confirmContinue() || !mounted) {
        if (mounted && _search.text != _query) _search.text = _query;
        return;
      }
    }
    setState(() {
      if (wasReviewing) _finishReviewForFilterChange();
      change();
      _reload();
    });
    _filtersRefresh?.call(() {});
  }

  Future<bool> _discard() async =>
      await _editorKey.currentState?.confirmDiscard() ?? true;
  bool get publicationInProgress => _publishing;
  bool get detailDialogIsCurrent => _detailRoute?.isCurrent == true;
  Future<bool> confirmLeave() => _reviewing ? _confirmContinue() : _discard();

  Future<bool> confirmExternalNavigation() async {
    final detail = detailDialogIsCurrent ? _detailRoute : null;
    if (!await _confirmContinue() || !mounted) return false;
    if (detail != null) {
      if (!detail.isCurrent) return false;
      _closeDetail();
      detail.navigator!.pop();
    }
    return true;
  }

  Future<bool> _confirmContinue() async {
    final editor = _editorKey.currentState;
    if (_confirmingTransition || editor?.isSaving == true) return false;
    if (editor == null || !editor.isDirty) return true;
    _confirmingTransition = true;
    try {
      final action = await cnAlert<_NoteTransition>(
        context,
        title: tr('处理未保存的修改'),
        message: tr('这则笔记有未保存的修改。'),
        actions: [
          CNAlertAction(label: tr('留在当前条目'), isCancel: true),
          CNAlertAction(
            value: _NoteTransition.discard,
            label: tr('放弃并继续'),
            destructive: true,
          ),
          CNAlertAction(
            value: _NoteTransition.save,
            label: tr('保存并继续'),
            isDefault: true,
          ),
        ],
      );
      if (!mounted || _editorKey.currentState != editor) return false;
      switch (action) {
        case _NoteTransition.save:
          return await editor.save();
        case _NoteTransition.discard:
          editor.discardChanges();
          return true;
        case null:
          return false;
      }
    } finally {
      _confirmingTransition = false;
    }
  }

  Annotation? _noteById(AnnotationId id) => widget.store
      .query(
        AnnotationQuery(
          visibility: _sources.visibility,
          annotationIds: [id],
          kinds: _workspaceKinds,
          limit: 1,
        ),
      )
      .firstOrNull;

  void _startReview(NoteGalleryItem item, VoidCallback? refresh) {
    if (_reviewing) return;
    _debounce?.cancel();
    if (_query != _search.text) {
      setState(() {
        _query = _search.text;
        _reload();
      });
    }
    final count = widget.store.count(_filter());
    final ids = count == 0
        ? const <AnnotationId>[]
        : widget.store.queryIds(_filter(offset: 0, limit: count));
    final index = ids.indexOf(item.note.id);
    if (index < 0) {
      _message(tr('这则笔记不在当前筛选结果中'));
      return;
    }
    setState(() {
      _reviewScroll = _scroll.hasClients ? _scroll.offset : null;
      _reviewIds = ids;
      _reviewIndex = index;
    });
    refresh?.call();
    _focusReviewNavigation();
  }

  void _focusReviewNavigation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reviewing) _reviewFocus.requestFocus();
    });
  }

  void _loadDetailImage(NoteGalleryItem item) {
    _detailImageRequest?.cancel();
    final request = _detailImageRequest = CancellationController();
    _detailImage = _thumbnails.loadFull(item, cancellation: request.token);
  }

  Future<void> _stepReview(int direction, VoidCallback? refresh) async {
    if (!await _confirmContinue() || !mounted || !_reviewing) return;
    for (
      var index = _reviewIndex + direction;
      index >= 0 && index < _reviewIds.length;
      index += direction
    ) {
      final note = _noteById(_reviewIds[index]);
      if (note == null) continue;
      final item = _item(note);
      setState(() {
        _reviewIndex = index;
        _selected = item;
        _selectedHealth = _attachmentHealth(item);
        _editorKey = GlobalKey();
        _loadDetailImage(item);
      });
      refresh?.call();
      _focusReviewNavigation();
      return;
    }
  }

  void _clearDetailImage() {
    _detailImageRequest?.cancel();
    _detailImageRequest = null;
    _detailImage = null;
  }

  void _finishReviewForFilterChange() {
    _clearDetailImage();
    _reviewIds = const [];
    _reviewScroll = null;
    _selected = null;
    _selectedHealth = null;
    _inlineDetail = false;
  }

  Future<void> _requestDetailClose(VoidCallback close) async {
    // Saving during review replaces the editor but keeps the same note.
    final id = _selected?.note.id;
    if (await confirmLeave() && mounted && _selected?.note.id == id) close();
  }

  void _closeDetail({bool inline = false}) {
    if (!_reviewing) {
      _clearDetailImage();
      if (inline) setState(() => _selected = null);
      return;
    }
    final offset = _reviewScroll;
    setState(() {
      _finishReviewForFilterChange();
      _reload(reset: false);
    });
    if (offset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_reviewing && _scroll.hasClients) {
          _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
        }
      });
    }
  }

  Future<void> _readDetail(VoidCallback? refresh) async {
    if (!await confirmLeave() || !mounted) return;
    final item = _selected;
    if (item == null || !item.sourceAvailable) return;
    await widget.onRead(item.entry, item.note);
    if (!mounted || _selected?.note.id != item.note.id) return;
    setState(() {
      if (_reviewing) {
        final latest = _noteById(item.note.id);
        if (latest != null) {
          _selected = _item(latest);
          _editorKey = GlobalKey();
        }
      } else {
        _reload(reset: false);
      }
    });
    refresh?.call();
  }

  Future<void> openAnnotation(AnnotationId id) async {
    final note = _noteById(id);
    if (note == null || !mounted) {
      if (mounted) _message(tr('这则笔记已不存在或已移入回收站'));
      return;
    }
    final width = (context.findRenderObject() as RenderBox?)?.size.width ?? 0;
    await _select(_item(note), width >= CNBreakpoints.detailPane);
  }

  void _message(
    String text, {
    String? detail,
    CNNoticeKind kind = CNNoticeKind.info,
  }) {
    cnShowNotice(
      context,
      CNNotice(title: text, detail: detail, kind: kind),
      replaceCurrent: true,
    );
  }

  Future<void> _select(NoteGalleryItem item, bool wide) async {
    // Two queued clicks can both pass the asynchronous discard check before
    // the first dialog installs its barrier. The editor belongs to one route.
    if (!_workspaceKinds.contains(item.note.kind) ||
        _selectingDetail ||
        _detailRoute != null) {
      return;
    }
    if (_inlineDetail && _selected?.note.id == item.note.id) return;
    _selectingDetail = true;
    try {
      if (!await confirmLeave() || !mounted) return;
      if (!_sources.visibility.includes(item.note)) return;
      if (_reviewing) _closeDetail();
      _focus.requestFocus();
      setState(() {
        _selected = item;
        _selectedHealth = _attachmentHealth(item);
        _inlineDetail = wide;
        _editorKey = GlobalKey();
        _loadDetailImage(item);
      });
      if (!wide) {
        final route = DialogRoute<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, refresh) => PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) async {
                if (!didPop && await confirmLeave() && dialogContext.mounted) {
                  _closeDetail();
                  Navigator.pop(dialogContext);
                }
              },
              child: CNDialog(
                // The embedded editor supplies its own title and guarded close
                // action, while sharing the same panel chrome as other sheets.
                title: const SizedBox.shrink(),
                titlePadding: EdgeInsets.zero,
                contentPadding: EdgeInsets.zero,
                scrollable: false,
                content: SizedBox(
                  width: 560,
                  height: (MediaQuery.sizeOf(context).height - 80).clamp(
                    240,
                    760,
                  ),
                  child: _detail(
                    close: () {
                      _closeDetail();
                      Navigator.pop(dialogContext);
                    },
                    refresh: () => refresh(() {}),
                  ),
                ),
              ),
            ),
          ),
        );
        _detailRoute = route;
        await Navigator.of(context, rootNavigator: true).push(route);
        if (identical(_detailRoute, route)) _detailRoute = null;
      }
    } finally {
      _selectingDetail = false;
    }
  }

  Widget _detail({required VoidCallback close, VoidCallback? refresh}) {
    final item = _selected;
    if (item == null) return const SizedBox.shrink();
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final actionStyle = touch
        ? IconButton.styleFrom(
            foregroundColor: palette.textSecondary,
            minimumSize: const Size.square(44),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.standard,
          )
        : CNCompactWindowToolbar.buttonStyle(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            CNSpace.lg,
            CNSpace.xs,
            CNSpace.sm,
            CNSpace.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('笔记详情'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CNTypography.bodySecondary.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              CNLiquidGlass(
                enabled: CNTheme.usesDesktopControls(context),
                radius: 17,
                child: IconButtonTheme(
                  data: IconButtonThemeData(style: actionStyle),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _healthStatusButton(item, refresh, actionStyle),
                      IconButton(
                        tooltip: tr('回到漫画'),
                        icon: const CNSystemSymbol(
                          'book',
                          fallback: CupertinoIcons.book,
                          size: 19,
                        ),
                        onPressed: !item.sourceAvailable || _trash
                            ? null
                            : () => _readDetail(refresh),
                      ),
                      IconButton(
                        tooltip: tr('复制图片'),
                        icon: const CNSystemSymbol(
                          'doc.on.doc',
                          fallback: CupertinoIcons.doc_on_doc,
                          size: 19,
                        ),
                        onPressed:
                            !NoteImageClipboard.supported ||
                                item.note.kind == AnnotationKind.bookmark ||
                                _copying != null
                            ? null
                            : () => _copyImage(item),
                      ),
                      CNPopupMenuButton<_NoteDetailAction>(
                        tooltip: tr('更多笔记操作'),
                        style: actionStyle,
                        icon: const CNSystemSymbol(
                          'ellipsis',
                          fallback: CupertinoIcons.ellipsis,
                          size: 19,
                        ),
                        onSelected: (action) async {
                          switch (action) {
                            case _NoteDetailAction.copyText:
                              await _copyText(item);
                            case _NoteDetailAction.copyLink:
                              await _copySourceLink(item);
                            case _NoteDetailAction.filterPage:
                              await _change(() {
                                _setReference(item.entry, item.note);
                                _scope = _Scope.page;
                              });
                            case _NoteDetailAction.review:
                              _startReview(item, refresh);
                            case _NoteDetailAction.trash:
                              await _delete(item, close);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: _NoteDetailAction.copyText,
                            child: Text(tr('复制笔记文字')),
                          ),
                          PopupMenuItem(
                            value: _NoteDetailAction.copyLink,
                            child: Text(tr('复制回源链接')),
                          ),
                          if (!_reviewing && !_trash) ...[
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: _NoteDetailAction.filterPage,
                              child: Text(tr('仅看此页的笔记')),
                            ),
                            PopupMenuItem(
                              value: _NoteDetailAction.review,
                              enabled: _total > 0,
                              child: Text(tr('回顾当前结果')),
                            ),
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: _NoteDetailAction.trash,
                              child: Text(tr('移入回收站…')),
                            ),
                          ],
                        ],
                      ),
                      IconButton(
                        tooltip: _reviewing ? tr('返回列表') : tr('关闭详情'),
                        icon: const CNSystemSymbol(
                          'xmark',
                          fallback: CupertinoIcons.xmark,
                          size: 16,
                        ),
                        onPressed: () => _requestDetailClose(close),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: .6, color: palette.separator),
        if (_reviewing) _reviewNavigation(item, refresh),
        _healthPanel(item, refresh),
        Expanded(
          child: _trash
              ? _trashDetail(item, close)
              : NoteComposer(
                  key: _editorKey,
                  note: item.note,
                  collapseActionsWhenClean: true,
                  recentTags: _recentTags,
                  source: '${item.entry.series.title}\n${_caption(item)}',
                  preview: item.note.kind == AnnotationKind.bookmark
                      ? null
                      : _preview(
                          item,
                          full: true,
                          framedHeight: _reviewing
                              ? (MediaQuery.sizeOf(context).height * .36).clamp(
                                  200.0,
                                  340.0,
                                )
                              : 200,
                        ),
                  previewHeight: null,
                  onSave: (note) async {
                    _service.update(
                      note,
                      body: note.body,
                      tags: note.tags,
                      title: note.title,
                      reviewStatus: note.reviewStatus,
                    );
                  },
                  onCancel: close,
                  onConfirmCancel: _reviewing ? _confirmContinue : null,
                  onSaved: (note) {
                    setState(() {
                      _selected = _item(_noteById(note.id) ?? note);
                      _editorKey = GlobalKey();
                      if (!_reviewing) _reload(reset: false);
                    });
                    refresh?.call();
                    _message(tr('已保存笔记'), kind: CNNoticeKind.success);
                  },
                ),
        ),
      ],
    );
  }

  Widget _reviewNavigation(NoteGalleryItem item, VoidCallback? refresh) {
    final hasPrevious = _reviewIndex > 0;
    final hasNext = _reviewIndex < _reviewIds.length - 1;
    return Focus(
      focusNode: _reviewFocus,
      onKeyEvent: (focus, event) {
        if (!focus.hasPrimaryFocus ||
            event is! KeyDownEvent ||
            HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isAltPressed ||
            HardwareKeyboard.instance.isShiftPressed) {
          return KeyEventResult.ignored;
        }
        final direction = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowLeft when hasPrevious => -1,
          LogicalKeyboardKey.arrowRight when hasNext => 1,
          _ => 0,
        };
        if (direction == 0) return KeyEventResult.ignored;
        unawaited(_stepReview(direction, refresh));
        return KeyEventResult.handled;
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            IconButton(
              tooltip: tr('上一条'),
              onPressed: hasPrevious ? () => _stepReview(-1, refresh) : null,
              icon: const Icon(CupertinoIcons.chevron_left, size: 16),
            ),
            Expanded(
              child: Column(
                children: [
                  Text(
                    trf('回顾 {current} / {total}', {
                      'current': _reviewIndex + 1,
                      'total': _reviewIds.length,
                    }),
                  ),
                  if (!_filter().matches(item.note))
                    Text(
                      tr('已不符合当前筛选'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: tr('下一条'),
              onPressed: hasNext ? () => _stepReview(1, refresh) : null,
              icon: const Icon(CupertinoIcons.chevron_right, size: 16),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(NoteGalleryItem item, VoidCallback close) async {
    if (!await _discard() || !mounted) return;
    if (!await cnConfirm(
          context,
          title: tr('移入回收站？'),
          message: tr('移入回收站，正文、截图和出处保留。可在回收站恢复，30 天后可清理。'),
          confirm: tr('移入回收站'),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      _service.delete(item.note);
      close();
      setState(() {
        _checked.remove(item.note.id);
        _reload(reset: false);
      });
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 6),
          showCloseIcon: true,
          content: CNNotice(title: tr('已移入回收站'), kind: CNNoticeKind.success),
          action: SnackBarAction(
            label: tr('撤销'),
            onPressed: () {
              try {
                _service.restore(item.note);
                if (mounted && !_reviewing) {
                  setState(() => _reload(reset: false));
                }
              } catch (_) {
                if (mounted) {
                  _message(tr('恢复未完成，请重试。'), kind: CNNoticeKind.error);
                }
              }
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) _message(tr('删除未完成，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<NoteSourceHealth> _attachmentHealth(NoteGalleryItem item) async =>
      NoteSourceHealth(
        attachment:
            await widget.attachments?.inspect(item.note) ??
            NoteAttachmentInspection(
              state: item.note.kind == AnnotationKind.bookmark
                  ? NoteAttachmentState.notRequired
                  : NoteAttachmentState.missing,
            ),
        sourceState: item.sourceAvailable
            ? NoteSourceState.notChecked
            : NoteSourceState.unavailable,
        capturedFingerprint: item.note.source?.fingerprint,
      );

  List<String> _healthWarnings(NoteSourceHealth health) => [
    if (health.attachment.state != NoteAttachmentState.healthy &&
        health.attachment.state != NoteAttachmentState.notRequired)
      health.attachmentLabel,
    if (health.sourceState != NoteSourceState.notChecked &&
        health.sourceState != NoteSourceState.verified)
      health.sourceLabel,
  ];

  Widget _healthStatusButton(
    NoteGalleryItem item,
    VoidCallback? refresh,
    ButtonStyle actionStyle,
  ) => FutureBuilder<NoteSourceHealth>(
    key: ValueKey(('health-btn', item.note.id)),
    future: _selectedHealth,
    builder: (context, snapshot) {
      final health = snapshot.data;
      if (health == null) return const SizedBox.shrink();
      final palette = CNPalette.of(context);
      final needsAttention = _healthWarnings(health).isNotEmpty;
      final verified =
          health.sourceState == NoteSourceState.verified && !needsAttention;
      final color = needsAttention
          ? palette.warning
          : verified
          ? palette.success
          : palette.textTertiary;
      return IconButton(
        key: const ValueKey('note-health-status-button'),
        tooltip: '${health.attachmentLabel} · ${health.sourceLabel}',
        style: actionStyle,
        onPressed: () => _showHealthDialog(item, health, refresh),
        icon: CNSystemSymbol(
          needsAttention
              ? 'exclamationmark.shield.fill'
              : verified
              ? 'checkmark.shield.fill'
              : 'shield',
          fallback: needsAttention
              ? CupertinoIcons.exclamationmark_shield_fill
              : verified
              ? CupertinoIcons.checkmark_shield_fill
              : CupertinoIcons.shield,
          size: 18,
          color: color,
        ),
      );
    },
  );

  Future<void> _showHealthDialog(
    NoteGalleryItem item,
    NoteSourceHealth health,
    VoidCallback? refresh,
  ) => showDialog<void>(
    context: context,
    builder: (dialogContext) => CNDialog(
      title: Text(tr('附件与来源校验')),
      maxWidth: 420,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(
            '${health.attachmentLabel} · ${health.sourceLabel}',
            style: Theme.of(dialogContext).textTheme.bodyMedium,
          ),
          if (health.capturedFingerprint != null ||
              health.currentFingerprint != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: CNPalette.of(dialogContext).sidebar,
                borderRadius: CNRadius.control,
              ),
              child: SelectableText(
                trf('收藏时：{captured}\n当前：{current}', {
                  'captured': health.capturedFingerprint ?? tr('未记录'),
                  'current': health.currentFingerprint ?? tr('未验证'),
                }),
                style: const TextStyle(fontSize: 11, height: 1.5),
              ),
            ),
        ],
      ),
      actions: [
        if (item.sourceAvailable &&
            health.sourceState == NoteSourceState.notChecked)
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              setState(() => _selectedHealth = _thumbnails.inspect(item));
              refresh?.call();
            },
            child: Text(tr('检查原作版本与页面')),
          ),
        if (health.canRepair && !_trash)
          FilledButton(
            onPressed: _repairing
                ? null
                : () {
                    Navigator.pop(dialogContext);
                    unawaited(_repairNoteAttachment(item, refresh));
                  },
            child: Text(_repairing ? tr('正在修复…') : tr('从原作修复附件')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(tr('关闭')),
        ),
      ],
    ),
  );

  Future<void> _repairNoteAttachment(
    NoteGalleryItem item,
    VoidCallback? refresh,
  ) async {
    if (!await _discard() || !mounted) return;
    setState(() => _repairing = true);
    refresh?.call();
    try {
      await _thumbnails.repair(item);
      if (mounted) {
        if (_selected?.note.id == item.note.id) {
          setState(() {
            _selectedHealth = _thumbnails.inspect(item);
            _loadDetailImage(item);
          });
        }
        _message(tr('已从验证过的原始页面修复图片'), kind: CNNoticeKind.success);
      }
    } catch (_) {
      if (mounted) {
        _message(tr('无法修复。需要收藏时的原作版本与精确页面，原附件已保留。'), kind: CNNoticeKind.error);
      }
    } finally {
      if (mounted) {
        setState(() => _repairing = false);
        refresh?.call();
      }
    }
  }

  Widget _healthPanel(NoteGalleryItem item, VoidCallback? refresh) =>
      FutureBuilder<NoteSourceHealth>(
        key: ValueKey(item.note.id),
        future: _selectedHealth,
        builder: (context, snapshot) {
          final health = snapshot.data;
          if (health == null) return const SizedBox.shrink();
          final warnings = _healthWarnings(health);
          if (warnings.isEmpty) return const SizedBox.shrink();
          final warning = CNPalette.of(context).warning;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: warning.withValues(alpha: .12),
                borderRadius: CNRadius.control,
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    size: 14,
                    color: warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      warnings.join(' · '),
                      style: TextStyle(fontSize: 12, color: warning),
                    ),
                  ),
                  if (health.canRepair && !_trash)
                    TextButton(
                      key: const ValueKey('repair-note-attachment'),
                      onPressed: _repairing
                          ? null
                          : () => _repairNoteAttachment(item, refresh),
                      child: Text(_repairing ? tr('正在修复…') : tr('修复')),
                    ),
                ],
              ),
            ),
          );
        },
      );

  Widget _trashDetail(NoteGalleryItem item, VoidCallback close) =>
      SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              noteTitle(item.note),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(
              [
                item.source,
                _caption(item),
                trf('移入时间：{time}', {
                  'time':
                      item.note.deletedAt
                          ?.toLocal()
                          .toString()
                          .split('.')
                          .first ??
                      '',
                }),
              ].join('\n'),
            ),
            if (item.note.kind != AnnotationKind.bookmark)
              SizedBox(height: 220, child: _preview(item, full: true)),
            SelectableText(item.note.body),
            const SizedBox(height: 12),
            Text(item.note.tags.join('、')),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => _restoreNotes([item.note], close: close),
                  child: Text(tr('恢复笔记')),
                ),
                TextButton(
                  onPressed: () => _permanentDelete([item.note], close: close),
                  child: Text(tr('永久删除…')),
                ),
              ],
            ),
          ],
        ),
      );

  Future<void> _restoreNotes(
    List<Annotation> notes, {
    VoidCallback? close,
  }) async {
    try {
      final restored = _service.restoreAll(notes);
      close?.call();
      if (!mounted) return;
      if (!_reviewing) {
        setState(() {
          _selected = null;
          _clearDetailImage();
          _resetSelection();
          _reload(reset: false);
        });
      }
      _message(
        trf('已恢复 {count} 则笔记', {'count': restored.length}),
        kind: CNNoticeKind.success,
      );
    } catch (_) {
      if (mounted) _message(tr('恢复未完成，回收站内容已保留。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _deleteSelected() => _deleteNotes(_checked.values.toList());

  Future<void> _deleteNotes(List<Annotation> notes) async {
    if (notes.isEmpty) return;
    if (!await _discard() || !mounted) return;
    if (!await cnConfirm(
          context,
          title: trf('删除 {count} 则笔记？', {'count': notes.length}),
          message: tr('移入回收站后仍可恢复，正文、截图和出处会保留。'),
          confirm: tr('移入回收站'),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      final deleted = _service.deleteAll(notes);
      setState(() {
        final ids = deleted.map((note) => note.id).toSet();
        if (ids.contains(_selected?.note.id)) {
          _selected = null;
          _inlineDetail = false;
          _clearDetailImage();
        }
        _checked.removeWhere((id, _) => ids.contains(id));
        if (_checked.isEmpty) _selectionMode = false;
        _reload(reset: false);
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            persist: false,
            duration: const Duration(seconds: 6),
            showCloseIcon: true,
            content: CNNotice(
              title: trf('已移入回收站 {count} 则', {'count': deleted.length}),
              kind: CNNoticeKind.success,
            ),
            action: SnackBarAction(
              label: tr('撤销'),
              onPressed: () => _restoreNotes(deleted),
            ),
          ),
        );
    } catch (_) {
      if (mounted) _message(tr('批量删除未完成，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _permanentDelete(
    List<Annotation> notes, {
    VoidCallback? close,
  }) async {
    if (!await cnConfirm(
          context,
          title: trf('永久删除 {count} 则笔记？', {'count': notes.length}),
          message: tr('这些笔记将无法从回收站恢复。无引用的图片可随后在附件管理中清理。'),
          confirm: tr('永久删除'),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      final deleted = _service.permanentlyDeleteAll(notes);
      close?.call();
      if (!mounted) return;
      setState(() {
        _selected = null;
        _clearDetailImage();
        _resetSelection();
        _reload(reset: false);
      });
      _message(
        trf('已永久删除 {count} 则笔记', {'count': deleted.length}),
        kind: CNNoticeKind.success,
      );
    } catch (_) {
      if (mounted) _message(tr('永久删除未完成，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _batchStatus(
    AnnotationReviewStatus status, {
    List<Annotation>? notes,
  }) async {
    if (!await _discard() || !mounted) return;
    try {
      _service.changeReviewStatus(notes ?? _checked.values.toList(), status);
      setState(() {
        _selected = null;
        _clearDetailImage();
        _resetSelection();
        _reload(reset: false);
      });
      _message(tr('已更新整理状态'), kind: CNNoticeKind.success);
    } catch (_) {
      if (mounted) _message(tr('整理状态未修改，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _batch(
    NoteTagOperation operation, {
    List<Annotation>? notes,
  }) async {
    if (!await _discard() || !mounted) return;
    final targets = notes ?? _checked.values.toList();
    final tags = CNNativeForms.available
        ? await showNativeBatchNoteTags(
            operation: operation,
            count: targets.length,
            recentTags: _recentTags,
          )
        : await showDialog<List<String>>(
            context: context,
            builder: (context) => _BatchTags(
              operation: operation,
              count: targets.length,
              recentTags: _recentTags,
            ),
          );
    if (tags == null || !mounted) return;
    try {
      _service.changeTags(targets, tags, operation: operation);
      setState(() {
        _resetSelection();
        _reload(reset: false);
        if (_selected case final item?) {
          final latest = widget.store
              .query(AnnotationQuery(annotationIds: [item.note.id], limit: 1))
              .firstOrNull;
          if (latest != null) {
            final updatedItem = _item(latest);
            _selected = updatedItem;
            _selectedHealth = _attachmentHealth(updatedItem);
            _editorKey = GlobalKey();
          }
        }
      });
      _message(tr('已修改标签'), kind: CNNoticeKind.success);
    } catch (_) {
      _message(
        tr('标签未修改。最多 32 个标签，每个最多 64 字；请检查后重试。'),
        kind: CNNoticeKind.warning,
      );
    }
  }

  String _caption(NoteGalleryItem item) => [
    if (item.note.point != null) tr('点批注'),
    item.entry.publication.title,
    ?notePageLabel(item.note),
  ].join(' · ');
  Widget _preview(
    NoteGalleryItem item, {
    bool full = false,
    double? framedHeight,
  }) {
    if (item.note.kind == AnnotationKind.bookmark) {
      return const Center(child: Icon(CupertinoIcons.bookmark, size: 32));
    }
    return FutureBuilder<Uint8List?>(
      future: full ? _detailImage : _thumbnails.load(item),
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          if (!full) _rememberPreviewRatio(item.note.id, snapshot.data!);
          final maxEdge = full ? 1400 : 400;
          final image = Image(
            image: ResizeImage(
              MemoryImage(snapshot.data!),
              width: maxEdge,
              height: maxEdge,
              policy: ResizeImagePolicy.fit,
              allowUpscaling: false,
            ),
            fit: BoxFit.contain,
          );
          final preview = full
              ? Semantics(
                  button: true,
                  label: tr('点击查看完整图片'),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => _showFullImage(snapshot.data!),
                      child: Tooltip(
                        message: tr('点击查看完整图片'),
                        excludeFromSemantics: true,
                        child: image,
                      ),
                    ),
                  ),
                )
              : image;
          return framedHeight == null
              ? preview
              : notePreviewFrame(context, height: framedHeight, child: preview);
        }
        final status = snapshot.connectionState == ConnectionState.done
            ? tr('预览暂不可用')
            : tr('正在加载摘录');
        if (framedHeight != null) {
          final loading = snapshot.connectionState == ConnectionState.waiting;
          final message = Semantics(
            liveRegion: true,
            child: Text(
              loading ? tr('正在加载摘录') : tr('预览暂不可用'),
              style: CNTypography.bodySecondary.copyWith(
                color: CNPalette.of(context).textSecondary,
              ),
            ),
          );
          return loading
              ? notePreviewFrame(
                  context,
                  height: framedHeight,
                  child: Center(child: message),
                )
              : message;
        }
        return Center(
          child: Text(status, style: Theme.of(context).textTheme.bodySmall),
        );
      },
    );
  }

  void _rememberPreviewRatio(AnnotationId id, Uint8List bytes) {
    final ratio = noteThumbnailAspectRatio(bytes);
    if (ratio == null || _previewRatios[id] == ratio) return;
    _previewRatios[id] = ratio;
    if (_previewRelayoutTimer?.isActive == true) return;
    _previewRelayoutTimer = Timer(const Duration(milliseconds: 48), () {
      _previewRelayoutTimer = null;
      if (mounted) setState(() {});
    });
  }

  Future<void> _showFullImage(Uint8List bytes) => showDialog<void>(
    context: context,
    builder: (context) {
      final mac = CNTheme.usesDesktopControls(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final maxCacheWidth = (1000 * dpr * 2).ceil().clamp(1000, 3200);
      final close = IconButton(
        tooltip: tr('关闭完整图片'),
        onPressed: () => Navigator.pop(context),
        style: mac ? CNCompactWindowToolbar.buttonStyle(context) : null,
        icon: Icon(CupertinoIcons.xmark, size: mac ? 14 : 18),
      );
      return Dialog(
        child: SizedBox(
          width: 1000,
          height: (MediaQuery.sizeOf(context).height - 80).clamp(200, 1000),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: mac
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(0, 8, 8, 4),
                        child: CNLiquidGlass(radius: 15, child: close),
                      )
                    : close,
              ),
              Expanded(
                child: InteractiveViewer(
                  minScale: .1,
                  maxScale: 8,
                  child: Center(
                    child: Image(
                      image: ResizeImage(
                        MemoryImage(bytes),
                        width: maxCacheWidth,
                        height: maxCacheWidth,
                        policy: ResizeImagePolicy.fit,
                        allowUpscaling: false,
                      ),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _filters({bool heading = true, VoidCallback? onClose}) {
    final available = {..._tags, ..._recentTags}.toList()..sort();
    final pages = _reference == null
        ? const <NoteFilterPage>[]
        : _referencePages(_reference!);
    return ColoredBox(
      color: heading ? CNPalette.of(context).sidebar : Colors.transparent,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('筛选笔记'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: CNPalette.of(context).textPrimary,
                      ),
                    ),
                  ),
                  if (onClose != null)
                    IconButton(
                      key: const ValueKey('notes-filters-close'),
                      tooltip: tr('关闭筛选栏'),
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onClose,
                      icon: const Icon(CupertinoIcons.xmark, size: 14),
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            NotePopup<_Scope>(
              label: tr('来源范围'),
              value: _scope,
              options: {
                _Scope.all: tr('全部'),
                _Scope.series: tr('当前作品'),
                _Scope.volume: tr('当前卷'),
                _Scope.page: tr('当前页'),
              },
              onSelected: (value) => _change(() {
                if (_scope != value) _pinnedRange = null;
                _scope = value;
              }),
            ),
            if (_scope != _Scope.all) ...[
              const SizedBox(height: 16),
              if (_entries.isNotEmpty)
                NotePopup<String>(
                  label: tr('参考出处'),
                  value: _reference?.value ?? '',
                  options: {
                    if (_reference == null) '': tr('请选择参考出处'),
                    for (final e in _entries)
                      e.document.id.value:
                          '${e.series.title} / ${e.publication.title}',
                  },
                  onSelected: (value) {
                    if (value.isEmpty) return;
                    _change(
                      () => _setReference(
                        _entries.firstWhere(
                          (e) => e.document.id.value == value,
                        ),
                      ),
                    );
                  },
                ),
              if (_scope == _Scope.page) ...[
                const SizedBox(height: 12),
                if (pages.isNotEmpty)
                  NotePopup<String>(
                    label: tr('页面'),
                    value: _referencePage?.value ?? '',
                    options: {
                      if (!pages.any(
                        (page) => page.id == _referencePage?.value,
                      ))
                        _referencePage?.value ?? '': tr('请选择页面'),
                      for (final page in pages) page.id: page.label,
                    },
                    onSelected: (value) {
                      if (pages.any((page) => page.id == value)) {
                        _change(() {
                          _pinnedRange = null;
                          _referencePage = PageId(value);
                        });
                      }
                    },
                  )
                else
                  Text(
                    tr('在笔记详情的更多操作中选择「仅看此页的笔记」。'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ],
            const SizedBox(height: 18),
            NotePopup<String>(
              label: tr('整理状态'),
              value: _reviewStatus?.name ?? 'all',
              options: {
                'all': tr('全部状态'),
                'inbox': tr('待整理'),
                'organized': tr('已整理'),
              },
              onSelected: (value) => _change(
                () => _reviewStatus = value == 'all'
                    ? null
                    : AnnotationReviewStatus.values.byName(value),
              ),
            ),
            const SizedBox(height: 18),
            NotePopup<String>(
              label: tr('内容类型'),
              value: _kind?.name ?? 'all',
              options: {
                'all': tr('全部类型'),
                'region': tr('区域摘录'),
                'pageNote': tr('整页笔记与点批注'),
                if (_kind == AnnotationKind.bookmark)
                  'bookmark': tr('旧视图的页面书签'),
              },
              onSelected: (value) => _change(
                () => _kind = value == 'all'
                    ? null
                    : AnnotationKind.values.byName(value),
              ),
            ),
            const SizedBox(height: 18),
            NotePopup<AnnotationSort>(
              label: tr('排序'),
              value: _sort,
              options: {
                AnnotationSort.updatedAt: tr('最近更新'),
                AnnotationSort.createdAt: tr('最近创建'),
                AnnotationSort.readingOrder: tr('作品内阅读顺序'),
              },
              onSelected: (value) => _change(() => _sort = value),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1),
            ),
            NotePopup<AnnotationTagMatch>(
              label: tr('标签匹配方式'),
              value: _tagMatch,
              options: {
                AnnotationTagMatch.all: tr('同时包含所有标签'),
                AnnotationTagMatch.any: tr('包含任意标签'),
              },
              onSelected: (value) => _change(() => _tagMatch = value),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _filterTags,
              style: const TextStyle(fontSize: 12),
              onSubmitted: (_) => _addFilterTags(),
              decoration: noteFieldDecoration(
                context,
                hintText: tr('输入标签筛选'),
                suffixIcon: IconButton(
                  tooltip: tr('添加筛选标签'),
                  onPressed: _addFilterTags,
                  icon: const Icon(CupertinoIcons.plus, size: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final tag in available)
                  FilterChip(
                    label: Text(tag, style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    ),
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    selectedColor: CNPalette.of(
                      context,
                    ).accent.withValues(alpha: .16),
                    side: BorderSide(
                      color: CNPalette.of(context).separator,
                      width: .5,
                    ),
                    labelStyle: TextStyle(
                      color: CNPalette.of(context).textPrimary,
                    ),
                    selected: _tags.contains(tag),
                    onSelected: (selected) => _change(() {
                      if (selected) {
                        _tags.add(tag);
                      } else {
                        _tags.remove(tag);
                      }
                    }),
                  ),
              ],
            ),
            if (available.isEmpty)
              Text(
                tr('添加标签后可在这里筛选。'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _clearFilters,
              child: Text(tr('清除筛选'), style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  void _clearFilters() => _change(() {
    _debounce?.cancel();
    _tags.clear();
    _scope = _Scope.all;
    _pinnedRange = null;
    _activeViewId = null;
    _kind = null;
    _reviewStatus = null;
    _sort = AnnotationSort.updatedAt;
    _tagMatch = AnnotationTagMatch.all;
    _query = '';
    _search.clear();
  });

  List<NoteGalleryItem> get _selectionOrder =>
      _preferences.value.noteGalleryGroupByWork
      ? groupNoteGalleryItems(
          _items,
          seriesIdentityFor: (item) =>
              _sources.seriesIdentityFor(item.note.documentId),
        ).expand((group) => group.items).toList()
      : _items;

  void _toggleChecked(
    NoteGalleryItem item, {
    bool? checked,
    bool extend = false,
  }) {
    _focus.requestFocus();
    setState(() {
      _selectionMode = true;
      final order = _selectionOrder;
      final anchor = order.indexWhere(
        (item) => item.note.id == _selectionAnchor,
      );
      final target = order.indexWhere(
        (candidate) => candidate.note.id == item.note.id,
      );
      if (extend && anchor >= 0 && target >= 0) {
        final first = anchor < target ? anchor : target;
        final last = anchor > target ? anchor : target;
        for (final selected in order.sublist(first, last + 1)) {
          _checked[selected.note.id] = selected.note;
        }
      } else if (checked ?? !_checked.containsKey(item.note.id)) {
        _checked[item.note.id] = item.note;
      } else {
        _checked.remove(item.note.id);
      }
      if (!extend || anchor < 0) _selectionAnchor = item.note.id;
    });
  }

  void _resetSelection() {
    _checked.clear();
    _selectionMode = false;
    _selectionAnchor = null;
  }

  void _clearSelection() => setState(_resetSelection);

  void _selectPage() {
    _focus.requestFocus();
    setState(() {
      _selectionMode = true;
      for (final item in _items) {
        _checked[item.note.id] = item.note;
      }
      _selectionAnchor = _selectionOrder.firstOrNull?.note.id;
    });
  }

  void _selectAllResults() {
    _focus.requestFocus();
    setState(() {
      _selectionMode = true;
      for (final note in widget.store.query(
        _filter(offset: 0, limit: _total),
      )) {
        _checked[note.id] = note;
      }
    });
  }

  void _activateCard(NoteGalleryItem item, bool wide) {
    final keyboard = HardwareKeyboard.instance;
    if (_selectionMode ||
        keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isShiftPressed) {
      _toggleChecked(item, extend: keyboard.isShiftPressed);
    } else {
      unawaited(_select(item, wide));
    }
  }

  Widget _result(
    NoteGalleryItem item,
    bool wide,
    NoteGalleryTileMetrics metrics,
  ) {
    final colors = Theme.of(context).colorScheme;
    final palette = CNPalette.of(context);
    final metadata = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: palette.textSecondary);
    final highlighted =
        _checked.containsKey(item.note.id) ||
        _selected?.note.id == item.note.id;
    final check = Checkbox(
      key: ValueKey('check-${item.note.id.value}'),
      semanticLabel: trf('选择 {title}', {'title': noteTitle(item.note)}),
      side: BorderSide(color: palette.textSecondary, width: 1.5),
      value: _checked.containsKey(item.note.id),
      onChanged: (value) => _toggleChecked(
        item,
        checked: value,
        extend: HardwareKeyboard.instance.isShiftPressed,
      ),
    );
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          noteTitle(item.note),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          item.entry.series.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: metadata,
        ),
        Text(
          _caption(item),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: metadata,
        ),
        if (!item.sourceAvailable)
          Text(
            tr('原作不可用 · 摘录已独立保留'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metadata,
          ),
        if (item.note.tags.isNotEmpty)
          Text(
            item.note.tags.join('、'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.primary),
          ),
      ],
    );
    return NoteCardHover(
      builder: (context, showActions) => Material(
        key: ValueKey('note-card-${item.note.id.value}'),
        color: highlighted ? palette.selected : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: CNRadius.item),
        child: InkWell(
          borderRadius: CNRadius.item,
          hoverColor: palette.hover.withValues(alpha: .45),
          focusColor: palette.accent.withValues(alpha: .14),
          onTap: () => _activateCard(item, wide),
          onLongPress: () => _toggleChecked(item),
          onSecondaryTapDown: (details) =>
              _imageMenu(item, details.globalPosition),
          child: metrics.isList
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      if (_selectionMode) check else const SizedBox(width: 8),
                      ClipRRect(
                        borderRadius: CNRadius.card,
                        child: SizedBox(
                          width: metrics.previewHeight,
                          height: metrics.previewHeight,
                          child: ColoredBox(
                            color: colors.surfaceContainerLow,
                            child: _preview(item),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: caption),
                      Visibility(
                        visible:
                            showActions || _selected?.note.id == item.note.id,
                        maintainState: true,
                        maintainAnimation: true,
                        maintainSize: true,
                        child: _copyButton(item),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: metrics.previewHeight,
                        child: ClipRRect(
                          borderRadius: CNRadius.card,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: ColoredBox(
                                  color: colors.surfaceContainerLow,
                                  child: _preview(item),
                                ),
                              ),
                              if (_selectionMode)
                                Positioned(top: 0, left: 0, child: check),
                              Positioned(
                                top: 3,
                                right: 3,
                                child: Visibility(
                                  visible:
                                      showActions ||
                                      _selected?.note.id == item.note.id,
                                  maintainState: true,
                                  maintainAnimation: true,
                                  maintainSize: true,
                                  child: _copyButton(item),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      caption,
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _copyButton(NoteGalleryItem item) =>
      item.note.kind == AnnotationKind.bookmark
      ? const SizedBox.shrink()
      : IconButton(
          key: ValueKey('copy-${item.note.id.value}'),
          tooltip: tr('复制图片'),
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surface.withValues(alpha: .92),
          ),
          onPressed: !NoteImageClipboard.supported || _copying != null
              ? null
              : () => _copyImage(item),
          icon: const Icon(CupertinoIcons.doc_on_doc, size: 15),
        );

  double _noteCardFooterExtent(NoteGalleryItem item, double width) {
    final textWidth = width > 16 ? width - 16 : 1.0;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final bodySmall =
        Theme.of(context).textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    final cacheKey = (
      item.note.id,
      item.note.updatedAt,
      item.entry.series.title,
      item.sourceAvailable,
      item.note.tags.length,
      textWidth.round(),
      scaler,
      direction,
      bodySmall.fontSize,
    );
    if (_footerExtentCache[cacheKey] case final cached?) return cached;
    double measure(String text, TextStyle style, {int maxLines = 1}) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: maxLines,
      )..layout(maxWidth: textWidth);
      final measured = painter.height;
      painter.dispose();
      return measured;
    }

    final titleStyle = const TextStyle(
      fontSize: 14,
      height: 1.4,
      fontWeight: FontWeight.w500,
    );
    var height = 16.0 + 10.0;
    height += measure(noteTitle(item.note), titleStyle, maxLines: 2);
    height += 6;
    height += measure(item.entry.series.title, bodySmall);
    height += measure(_caption(item), bodySmall);
    if (!item.sourceAvailable) {
      height += measure(tr('原作不可用 · 摘录已独立保留'), bodySmall);
    }
    if (item.note.tags.isNotEmpty) {
      height += measure(
        item.note.tags.join('、'),
        const TextStyle(fontSize: 11),
      );
    }
    if (_footerExtentCache.length >= 256) _footerExtentCache.clear();
    _footerExtentCache[cacheKey] = height;
    return height;
  }

  Widget _selectionToolbar() => Container(
    key: const ValueKey('notes-selection-toolbar'),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    decoration: BoxDecoration(
      color: CNPalette.of(context).accent.withValues(alpha: .06),
      border: Border(
        bottom: BorderSide(color: CNPalette.of(context).separator),
      ),
    ),
    child: Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          trf('已选 {count} 则', {'count': _checked.length}),
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        CNPopupMenuButton<_SelectionAction>(
          key: const ValueKey('notes-select-range'),
          tooltip: tr('选择范围'),
          enabled: _items.isNotEmpty,
          child: _toolbarMenuLabel(tr('选择范围')),
          onSelected: (action) {
            switch (action) {
              case _SelectionAction.page:
                _selectPage();
              case _SelectionAction.invertPage:
                _invertPageSelection();
              case _SelectionAction.all:
                _selectAllResults();
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _SelectionAction.page,
              child: Text(tr('选择本页')),
            ),
            PopupMenuItem(
              value: _SelectionAction.invertPage,
              child: Text(tr('反选本页')),
            ),
            if (_total > _pageSize)
              PopupMenuItem(
                value: _SelectionAction.all,
                enabled: _checked.length < _total,
                child: Text(trf('选择当前结果的全部 {count} 则', {'count': _total})),
              ),
          ],
        ),
        if (_checked.isNotEmpty) ...[
          if (!_trash) ...[
            CNPopupMenuButton<_OrganizationAction>(
              tooltip: tr('整理已选笔记'),
              child: _toolbarMenuLabel(tr('整理')),
              onSelected: (action) async {
                switch (action) {
                  case _OrganizationAction.add:
                    await _batch(NoteTagOperation.add);
                  case _OrganizationAction.remove:
                    await _batch(NoteTagOperation.remove);
                  case _OrganizationAction.replace:
                    await _batch(NoteTagOperation.replace);
                  case _OrganizationAction.inbox:
                    await _batchStatus(AnnotationReviewStatus.inbox);
                  case _OrganizationAction.organized:
                    await _batchStatus(AnnotationReviewStatus.organized);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _OrganizationAction.add,
                  child: Text(tr('添加标签…')),
                ),
                PopupMenuItem(
                  value: _OrganizationAction.remove,
                  child: Text(tr('移除标签…')),
                ),
                PopupMenuItem(
                  value: _OrganizationAction.replace,
                  child: Text(tr('替换全部标签…')),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: _OrganizationAction.inbox,
                  child: Text(tr('标为待整理')),
                ),
                PopupMenuItem(
                  value: _OrganizationAction.organized,
                  child: Text(tr('标为已整理')),
                ),
              ],
            ),
            _exportMenu(inSelection: true),
            TextButton(onPressed: _deleteSelected, child: Text(tr('移入回收站…'))),
          ] else ...[
            TextButton(
              onPressed: () => _restoreNotes(_checked.values.toList()),
              child: Text(tr('恢复所选')),
            ),
            TextButton(
              onPressed: () => _permanentDelete(_checked.values.toList()),
              child: Text(tr('永久删除所选…')),
            ),
          ],
        ],
        TextButton(onPressed: _clearSelection, child: Text(tr('完成选择'))),
      ],
    ),
  );

  Widget _toolbarMenuLabel(String label) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        const SizedBox(width: 5),
        const Icon(CupertinoIcons.chevron_down, size: 10),
      ],
    ),
  );

  Widget _results(bool wide) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_selectionMode) _selectionToolbar(),
      Expanded(
        child: _items.isEmpty
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(CNSpace.lg),
                  child: CNEmptyState(
                    title: _kind == AnnotationKind.bookmark
                        ? _bookmarkLocation
                        : _hasSearchFilters
                        ? tr('没有找到匹配的笔记')
                        : _trash
                        ? tr('回收站为空')
                        : tr('还没有笔记'),
                    description:
                        !_trash &&
                            !_hasSearchFilters &&
                            _kind != AnnotationKind.bookmark
                        ? tr('阅读时框选画面，收藏你的想法。')
                        : null,
                  ),
                ),
              )
            : ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: RawScrollbar(
                  key: const ValueKey('notes-results-scrollbar'),
                  controller: _scroll,
                  thumbVisibility: true,
                  interactive: true,
                  scrollbarOrientation: ScrollbarOrientation.right,
                  crossAxisMargin: 0,
                  mainAxisMargin: 4,
                  thickness: 6,
                  radius: const Radius.circular(3),
                  child: NoteGalleryLayoutView(
                    items: _items,
                    layout: _preferences.value.noteGalleryLayout,
                    groupByWork: _preferences.value.noteGalleryGroupByWork,
                    cardWidth: _preferences.value.noteGalleryCardWidth,
                    controller: _scroll,
                    cardFooterExtent: 112,
                    footerExtentFor: _noteCardFooterExtent,
                    aspectRatioFor: (item) => _previewRatios[item.note.id],
                    seriesIdentityFor: (item) =>
                        _sources.seriesIdentityFor(item.note.documentId),
                    groupHeaderBuilder: (context, group) => Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    group.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                trf('本页 {count} 则', {
                                  'count': group.items.length,
                                }),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => _showSeries(group.items.first),
                                child: Text(tr('仅看这个作品')),
                              ),
                              if (_selectionMode)
                                TextButton(
                                  onPressed: () {
                                    _focus.requestFocus();
                                    setState(() {
                                      _selectionMode = true;
                                      for (final item in group.items) {
                                        _checked[item.note.id] = item.note;
                                      }
                                    });
                                  },
                                  child: Text(tr('选择本组')),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    itemBuilder: (context, item, metrics) =>
                        _result(item, wide, metrics),
                  ),
                ),
              ),
      ),
      if (_total > _pageSize)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: tr('上一页结果'),
                onPressed: _page == 0 ? null : () => _changePage(-1),
                icon: const Icon(CupertinoIcons.chevron_left, size: 18),
              ),
              Text('${_page + 1} / ${(_total / _pageSize).ceil()}'),
              IconButton(
                tooltip: tr('下一页结果'),
                onPressed: (_page + 1) * _pageSize >= _total
                    ? null
                    : () => _changePage(1),
                icon: const Icon(CupertinoIcons.chevron_right, size: 18),
              ),
            ],
          ),
        ),
    ],
  );

  void _changePage(int delta) => setState(() {
    _page += delta;
    _reload(reset: false);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  });

  void _addFilterTags() => _change(() {
    _tags.addAll(parseNoteTags(_filterTags.text));
    _filterTags.clear();
  });

  List<NoteFilterPage> _referencePages(DocumentId id) {
    final pages = widget.catalog.pagesForDocument(id);
    return [
      for (final page in pages)
        NoteFilterPage(
          id: page.id.value,
          label: trf('第 {page} 页', {'page': page.pageIndex + 1}),
        ),
      if (_pinnedRange
          case (
            scope: NoteViewScope.page,
            identity: DocumentId document,
            page: final page?,
          )
          when document == id &&
              !_pinnedRangeUnavailable &&
              !pages.any((item) => item.id == page))
        NoteFilterPage(id: page.value, label: tr('已保存页面')),
    ];
  }

  Future<void> _showFilters() async {
    if (_reviewing) {
      if (!await _confirmContinue() || !mounted) return;
      setState(() {
        _finishReviewForFilterChange();
        _reload(reset: false);
      });
    }
    if (CNNativeForms.available) {
      await showNativeNoteFilters(
        values: NoteFilterValues(
          scope: _scope.name,
          kind: _kind?.name ?? 'all',
          reviewStatus: _reviewStatus?.name ?? 'all',
          sort: _sort.name,
          tagMatch: _tagMatch.name,
          reference: _reference?.value,
          page: _referencePage?.value,
          tags: _tags.toList(),
        ),
        sources: [
          for (final entry in _entries)
            NoteFilterSource(
              id: entry.document.id.value,
              title: '${entry.series.title} / ${entry.publication.title}',
              pages: _referencePages(entry.document.id),
            ),
        ],
        recentTags: _recentTags,
        onClear: _clearFilters,
        onChanged: (values) {
          if (!mounted) return;
          _change(() {
            if (values.scope != _scope.name ||
                values.reference != _reference?.value ||
                values.page != _referencePage?.value) {
              _pinnedRange = null;
            }
            _scope = _Scope.values.byName(values.scope);
            _kind = values.kind == 'all'
                ? null
                : AnnotationKind.values.byName(values.kind);
            _reviewStatus = values.reviewStatus == 'all'
                ? null
                : AnnotationReviewStatus.values.byName(values.reviewStatus);
            _sort = AnnotationSort.values.byName(values.sort);
            _tagMatch = AnnotationTagMatch.values.byName(values.tagMatch);
            _reference = values.reference == null
                ? null
                : DocumentId(values.reference!);
            _referencePage = values.page == null ? null : PageId(values.page!);
            _tags
              ..clear()
              ..addAll(values.tags);
          });
        },
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, local) {
          _filtersRefresh = local;
          return NoteSheet(
            title: tr('筛选笔记'),
            width: 400,
            height: (MediaQuery.sizeOf(context).height - 80).clamp(220, 690),
            content: _filters(heading: false),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('完成')),
              ),
            ],
          );
        },
      ),
    );
    _filtersRefresh = null;
  }

  List<Annotation> _allNotes({
    AnnotationDeletion deletion = AnnotationDeletion.all,
    Iterable<AnnotationKind> kinds = const [],
  }) {
    final count = widget.store.count(
      AnnotationQuery(
        deletion: deletion,
        kinds: kinds,
        visibility: _sources.visibility,
      ),
    );
    if (count == 0) return const [];
    return widget.store.query(
      AnnotationQuery(
        deletion: deletion,
        kinds: kinds,
        visibility: _sources.visibility,
        limit: count,
      ),
    );
  }

  Future<void> _maintain(_Maintenance action) async {
    if (action == _Maintenance.vocabulary) {
      if (!_maintaining && !_exporting) {
        await widget.onOpenVocabulary?.call();
      }
      return;
    }
    if (_maintaining ||
        _exporting ||
        _publishing ||
        !await confirmLeave() ||
        !mounted) {
      return;
    }
    // A second command may have started while the draft confirmation awaited.
    if (_maintaining || _exporting || _publishing) return;
    if (_reviewing) _closeDetail();
    if (action == _Maintenance.tags) {
      await _manageTags();
      return;
    }
    if (action == _Maintenance.cleanTrash) {
      final cutoff = DateTime.now().subtract(const Duration(days: 30));
      final expired = _allNotes(
        deletion: AnnotationDeletion.deleted,
        kinds: _workspaceKinds,
      ).where((note) => !note.deletedAt!.isAfter(cutoff)).toList();
      if (expired.isEmpty) {
        _message(tr('没有满 30 天的已删除笔记'));
        return;
      }
      await _permanentDelete(expired);
      return;
    }
    final attachments = widget.attachments;
    if (attachments == null) {
      _message(tr('当前资料目录尚未就绪'), kind: CNNoticeKind.warning);
      return;
    }
    setState(() => _maintaining = true);
    try {
      if (action == _Maintenance.attachments) {
        // An orphan check requires the complete inventory, including notes
        // whose attachments are not visible in this workspace.
        if (widget.privacy case final privacy?
            when privacy.unavailable || privacy.hiddenSeriesIds.isNotEmpty) {
          _message(tr('当前资料库的完整附件清单不可用'));
          return;
        }
        await _manageAttachments(attachments);
        return;
      }
      await _maintainNoteBackup(action, attachments);
    } catch (error) {
      if (mounted) {
        await _exportNotice(
          tr('笔记维护未完成'),
          error is FormatException
              ? error.message.toString()
              : tr('操作失败，已有笔记未覆盖。请检查备份完整性和存储权限后重试。'),
        );
      }
    } finally {
      if (mounted) setState(() => _maintaining = false);
    }
  }

  Future<void> _maintainNoteBackup(
    _Maintenance action,
    NoteAttachments attachments,
  ) async {
    final useFiles = usesMobileFileTransfer;
    Directory? stage;
    DirectoryAccess? access;
    IPadImportedBackup? imported;
    try {
      final String directory;
      if (action == _Maintenance.backup && useFiles) {
        stage = await createMobileTransferStage('manjian-note-backup-');
        directory = stage.path;
      } else if (usesAndroidDocuments) {
        imported = await mobileFileTransfer.importBackup(notesOnly: true);
        if (imported == null) return;
        directory = imported.path;
      } else {
        access = await DirectoryAccess.pick(
          confirmButtonText: action == _Maintenance.backup
              ? tr('备份至此目录')
              : tr('选择笔记备份目录'),
        );
        if (access == null) return;
        directory = access.path;
      }
      if (!mounted) return;
      final backup = NoteBackup(
        store: widget.store,
        attachments: attachments,
        catalog: widget.catalog,
      );
      if (action == _Maintenance.backup) {
        final result = await backup.create(
          directory,
          readVisibility: () => _sources.visibility,
        );
        if (!mounted) return;
        if (useFiles &&
            !await mobileFileTransfer.exportDirectory(result.directory)) {
          if (mounted) _message(tr('已取消备份导出'));
          return;
        }
        if (mounted) {
          final backupLines = [
            trf('已备份 {count} 则笔记（含回收站）、图片与出处。', {'count': result.noteCount}),
            useFiles ? tr('已存到你选择的位置。') : result.directory,
            if (result.warnings.isNotEmpty)
              trf('{count} 则附件异常，文字已保留。', {'count': result.warnings.length}),
          ];
          await _exportNotice(tr('笔记独立备份完成'), backupLines.join('\n'));
        }
      } else {
        if (!await cnConfirm(
              context,
              title: tr('恢复独立笔记备份？'),
              message: tr('仅添加新笔记与图片，不替换书库。相同笔记会跳过，冲突会报告并保留已有内容。'),
              confirm: tr('恢复笔记'),
            ) ||
            !mounted) {
          return;
        }
        final result = await backup.restore(directory);
        if (!mounted) return;
        setState(() {
          _selected = null;
          _reload();
        });
        final existing = result.conflicts.toSet()
          ..removeAll(result.deletionConflicts);
        final restoreLines = [
          trf('新增 {created} 则，跳过 {skipped} 则，冲突 {conflicts} 则。', {
            'created': result.created,
            'skipped': result.skipped,
            'conflicts': result.conflicts.length,
          }),
          if (existing.isNotEmpty)
            trf('保留已有笔记：{ids}', {'ids': existing.join('、')}),
          if (result.deletionConflicts.isNotEmpty)
            trf('已永久删除，未恢复：{ids}', {'ids': result.deletionConflicts.join('、')}),
          ...result.warnings,
        ];
        await _exportNotice(tr('笔记恢复完成'), restoreLines.join('\n'));
      }
    } finally {
      try {
        await access?.close();
        await imported?.close();
      } finally {
        if (stage != null && await stage.exists()) {
          await stage.delete(recursive: true);
        }
      }
    }
  }

  Future<void> _manageAttachments(NoteAttachments attachments) async {
    final allNotes = _allNotes();
    final stats = await attachments.statistics(allNotes);
    final workspaceCount = allNotes
        .where((note) => _workspaceKinds.contains(note.kind))
        .length;
    if (!mounted) return;
    String size(num bytes) =>
        '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB';
    final collect = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(tr('笔记附件管理')),
        scrollable: false,
        content: SingleChildScrollView(
          child: Text(
            trf(
              '笔记总数（含回收站）：{total}\n持久图片：{images}\n图片占用：{totalSize}\n平均大小：{averageSize}\n'
              '缺失：{missing} · 损坏：{corrupt} · 出处不匹配：{mismatch}\n'
              '无引用附件：{orphans}（{orphanSize}）\n\n'
              '回收仅处理超过 24 小时且未被任何笔记或回收站引用的受管图片。损坏附件可在详情中验证来源后修复。',
              {
                'total': workspaceCount,
                'images': stats.imageCount,
                'totalSize': size(stats.totalBytes),
                'averageSize': size(stats.averageBytes),
                'missing': stats.missingCount,
                'corrupt': stats.corruptCount,
                'mismatch': stats.anchorMismatchCount,
                'orphans': stats.orphanCount,
                'orphanSize': size(stats.orphanBytes),
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
          FilledButton(
            onPressed: stats.orphanCount == 0
                ? null
                : () => Navigator.pop(context, true),
            child: Text(tr('回收无引用附件…')),
          ),
        ],
      ),
    );
    if (collect != true || !mounted) return;
    if (!await cnConfirm(
          context,
          title: tr('回收无引用的笔记附件？'),
          message: tr('只清理超过 24 小时、且当前笔记与回收站均未引用的图片。此操作不可撤销。'),
          confirm: tr('回收附件'),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    final count = await attachments.collectOrphans(currentNotes: _allNotes);
    if (mounted) {
      _message(
        trf('已回收 {count} 个无引用附件', {'count': count}),
        kind: CNNoticeKind.success,
      );
    }
  }

  Future<void> _manageTags() async {
    final counts = _service.tagCounts(
      kinds: _workspaceKinds,
      visibility: _sources.visibility,
    );
    if (counts.isEmpty) {
      _message(tr('还没有标签'));
      return;
    }
    try {
      final values = await showDialog<List<String>>(
        context: context,
        builder: (context) => NoteTagManager(counts: counts),
      );
      if (values == null || !mounted) return;
      final sources = parseNoteTags(values[0]);
      if (sources.isEmpty || sources.any((tag) => !counts.containsKey(tag))) {
        _message(tr('请选择存在的原标签'), kind: CNNoticeKind.warning);
        return;
      }
      final changed = _service.mergeTags(
        sources,
        values[1],
        kinds: _workspaceKinds,
        visibility: _sources.visibility,
      );
      final selectedSource = _tags.any(sources.contains);
      _tags.removeAll(sources);
      if (selectedSource) _tags.add(values[1].trim());
      setState(() {
        _selected = null;
        _reload();
      });
      _message(
        trf('已更新 {count} 则笔记的标签', {'count': changed.length}),
        kind: CNNoticeKind.success,
      );
    } catch (_) {
      if (mounted) {
        _message(tr('标签未修改。目标标签需要 1–64 字。'), kind: CNNoticeKind.warning);
      }
    }
  }

  Future<void> _toggleTrash() async {
    if (!_reviewing && (!await _discard() || !mounted)) return;
    await _change(() {
      _trash = !_trash;
      _selected = null;
    });
  }

  SavedNoteView? get _activeView =>
      _savedViews.views.where((view) => view.id == _activeViewId).firstOrNull;

  NoteViewFilter get _currentViewFilter => NoteViewFilter(
    range: _viewRange,
    kind: _kind,
    reviewStatus: _reviewStatus,
    tagMatch: _tagMatch,
    sort: _sort,
    tags: _tags,
    text: _search.text,
  );

  Future<void> _openSavedView(SavedNoteView view) async {
    if (!await _confirmContinue() || !mounted) return;
    final filter = view.filter;
    setState(() {
      _finishReviewForFilterChange();
      _debounce?.cancel();
      _activeViewId = view.id;
      _pinnedRange = filter.range;
      _scope = filter.range.scope;
      _kind = filter.kind;
      _reviewStatus = filter.reviewStatus;
      _tagMatch = filter.tagMatch;
      _sort = filter.sort;
      _tags
        ..clear()
        ..addAll(filter.tags);
      _query = filter.text;
      _search.text = filter.text;
      _filterTags.clear();
      _reload();
    });
    _filtersRefresh?.call(() {});
  }

  Future<String?> _viewName(
    String title,
    String action, {
    String initial = '',
    String? fieldLabel,
    int maxLength = 80,
  }) async {
    final label = fieldLabel ?? tr('视图名称');
    var name = initial;
    if (CNNativeForms.available) {
      var message = '';
      while (mounted) {
        final result = await CNNativeForms.show(
          title: title,
          message: message,
          submit: action,
          fields: [
            {
              'id': 'name',
              'label': label,
              'value': name,
              'required': true,
              'maxLength': maxLength,
            },
          ],
        );
        if (result == null || !mounted) return null;
        name = result['name'] as String? ?? '';
        if (name.trim().isNotEmpty && name.characters.length <= maxLength) {
          return name;
        }
        message = name.trim().isEmpty
            ? trf('请输入{field}。', {'field': label})
            : trf('{field}最多 {max} 个字符。', {'field': label, 'max': maxLength});
      }
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          void submit() {
            if (name.trim().isNotEmpty) Navigator.pop(context, name);
          }

          return NoteSheet(
            title: title,
            width: 400,
            content: Padding(
              padding: const EdgeInsets.all(24),
              child: TextFormField(
                initialValue: initial,
                autofocus: true,
                inputFormatters: [LengthLimitingTextInputFormatter(maxLength)],
                onChanged: (value) => refresh(() => name = value),
                onFieldSubmitted: (_) => submit(),
                decoration: noteFieldDecoration(context, hintText: label),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('取消')),
              ),
              FilledButton(
                onPressed: name.trim().isEmpty ? null : submit,
                child: Text(action),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _savedViewAction(
    ({_SavedViewAction action, SavedNoteView? view}) choice,
  ) async {
    final (action: action, view: view) = choice;
    if (action == _SavedViewAction.open) {
      await _openSavedView(view!);
      return;
    }
    final filter = _currentViewFilter;
    if ((action == _SavedViewAction.save ||
            action == _SavedViewAction.copy ||
            action == _SavedViewAction.update) &&
        ((filter.range.scope != NoteViewScope.all &&
                filter.range.identity == null) ||
            (filter.range.scope == NoteViewScope.page &&
                filter.range.page == null))) {
      _message(tr('请选择具体的参考出处和页面后再保存。'), kind: CNNoticeKind.warning);
      return;
    }
    try {
      switch (action) {
        case _SavedViewAction.open:
          return;
        case _SavedViewAction.save:
        case _SavedViewAction.copy:
          final name = await _viewName(
            action == _SavedViewAction.copy ? tr('另存为视图') : tr('保存当前筛选'),
            tr('保存'),
          );
          if (name == null || !mounted) return;
          final created = _savedViews.create(name, filter);
          setState(() => _markViewSaved(created.id, filter));
        case _SavedViewAction.update:
          _savedViews.update(view!, filter: filter);
          setState(() => _markViewSaved(view.id, filter));
        case _SavedViewAction.rename:
          final name = await _viewName(
            tr('重命名视图'),
            tr('重命名'),
            initial: view!.name,
          );
          if (name == null || !mounted) return;
          _savedViews.update(view, name: name);
          setState(() {});
        case _SavedViewAction.delete:
          if (!await cnConfirm(
                context,
                title: tr('删除视图？'),
                message: tr('仅移除筛选配置，笔记和图片仍会保留。'),
                confirm: tr('删除视图'),
                destructive: true,
              ) ||
              !mounted) {
            return;
          }
          _savedViews.delete(view!);
          setState(() => _activeViewId = null);
      }
    } catch (_) {
      if (mounted) {
        _message(tr('未能保存视图配置，请检查资料库后重试。'), kind: CNNoticeKind.error);
      }
    }
  }

  void _markViewSaved(String id, NoteViewFilter filter) {
    _activeViewId = id;
    _pinnedRange = filter.range;
    _debounce?.cancel();
    _query = filter.text;
    _reload(reset: false);
  }

  Widget _savedViewMenu(ButtonStyle style) {
    final label = tr('已保存视图');
    final active = _activeView;
    final modified =
        active != null && !_currentViewFilter.sameAs(active.filter);
    final icon = CNSystemSymbol(
      active == null ? 'bookmark' : 'bookmark.fill',
      fallback: active == null
          ? CupertinoIcons.bookmark
          : CupertinoIcons.bookmark_fill,
      size: CNTheme.usesTouchLayout(context) ? 22 : 19,
    );
    return CNPopupMenuButton<({_SavedViewAction action, SavedNoteView? view})>(
      tooltip: label,
      style: style,
      borderRadius: CNRadius.control,
      onSelected: _savedViewAction,
      itemBuilder: (_) => [
        if (_savedViews.loadFailed)
          PopupMenuItem(enabled: false, child: Text(tr('视图配置暂不可读取')))
        else ...[
          for (final view in _savedViews.views)
            CNCheckedMenuItem(
              value: (action: _SavedViewAction.open, view: view),
              checked: view.id == _activeViewId,
              child: Text(
                view.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (_savedViews.views.isNotEmpty) const PopupMenuDivider(),
          if (active == null)
            PopupMenuItem(
              value: const (action: _SavedViewAction.save, view: null),
              child: Text(tr('保存当前筛选…')),
            )
          else ...[
            PopupMenuItem(
              value: (action: _SavedViewAction.update, view: active),
              enabled: modified,
              child: Text(tr('更新此视图')),
            ),
            PopupMenuItem(
              value: const (action: _SavedViewAction.copy, view: null),
              child: Text(tr('另存为…')),
            ),
            PopupMenuItem(
              value: (action: _SavedViewAction.rename, view: active),
              child: Text(tr('重命名视图…')),
            ),
            PopupMenuItem(
              value: (action: _SavedViewAction.delete, view: active),
              child: Text(tr('删除视图…')),
            ),
          ],
        ],
      ],
      icon: Semantics(
        label: label,
        selected: active != null,
        value: active == null
            ? null
            : modified
            ? trf('{name}，已修改', {'name': active.name})
            : active.name,
        child: modified
            ? Badge(backgroundColor: CNPalette.of(context).accent, child: icon)
            : icon,
      ),
    );
  }

  Widget _workspaceSearch() => KeyedSubtree(
    key: _searchKey,
    child: ValueListenableBuilder(
      valueListenable: _search,
      builder: (context, value, _) => TextField(
        key: const ValueKey('note-search'),
        controller: _search,
        style: const TextStyle(fontSize: 13),
        textAlignVertical: TextAlignVertical.center,
        textInputAction: TextInputAction.search,
        onChanged: (value) {
          _debounce?.cancel();
          _debounce = Timer(
            const Duration(milliseconds: 180),
            () => _change(() => _query = value),
          );
        },
        decoration: cnSearchDecoration(
          context,
          hint: tr('搜索笔记、漫画或标签'),
          compact: true,
          onClear: value.text.isEmpty
              ? null
              : () {
                  _debounce?.cancel();
                  _search.clear();
                  _change(() => _query = '');
                },
        ),
      ),
    ),
  );

  void _beginSelection() {
    _focus.requestFocus();
    setState(() => _selectionMode = true);
  }

  void _invertPageSelection() {
    _focus.requestFocus();
    setState(() {
      _selectionMode = true;
      for (final item in _items) {
        if (_checked.containsKey(item.note.id)) {
          _checked.remove(item.note.id);
        } else {
          _checked[item.note.id] = item.note;
        }
      }
    });
  }

  Future<void> _showDisplay() => showDialog<void>(
    context: context,
    builder: (context) => CNDialog(
      title: Text(tr('显示')),
      maxWidth: 380,
      content: ListenableBuilder(
        listenable: _preferences,
        builder: (context, _) {
          final display = _preferences.value;
          return SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NotePopup<NoteGalleryLayout>(
                  label: tr('笔记布局'),
                  value: display.noteGalleryLayout,
                  options: {
                    for (final layout in NoteGalleryLayout.values)
                      layout: layout.label,
                  },
                  onSelected: _setLayout,
                ),
                const SizedBox(height: 8),
                CNSwitchListTile(
                  key: const ValueKey('notes-group-by-work'),
                  value: display.noteGalleryGroupByWork,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(tr('按作品分组')),
                  onChanged: (_) => _toggleWorkGrouping(),
                ),
                Row(
                  children: [
                    Expanded(child: Text(tr('卡片大小'))),
                    NoteThumbnailScale(
                      value: display.noteGalleryCardWidth,
                      onChanged: _setCardWidth,
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('完成')),
        ),
      ],
    ),
  );

  String _exportScope(int count) {
    if (_checked.isNotEmpty) return trf('已选 {count} 则笔记', {'count': count});
    return _hasSearchFilters
        ? trf('当前筛选的全部 {count} 则笔记', {'count': count})
        : trf('全部 {count} 则笔记', {'count': count});
  }

  Widget _exportMenu({bool inSelection = false, ButtonStyle? style}) {
    final count = _checked.isNotEmpty ? _checked.length : _total;
    final scope = _exportScope(count);
    final compactSheet =
        CNTheme.usesTouchLayout(context) &&
        CNBreakpoints.isCompactViewport(MediaQuery.sizeOf(context));
    return CNPopupMenuButton<_ExportFormat>(
      key: const ValueKey('notes-export-menu'),
      tooltip: compactSheet
          ? trf('导出 · {scope}', {'scope': scope})
          : tr('导出笔记'),
      style: style ?? CNCompactWindowToolbar.buttonStyle(context),
      enabled:
          !_trash && !_exporting && !_maintaining && !_publishing && count > 0,
      icon: inSelection
          ? null
          : CNSystemSymbol(
              'square.and.arrow.up',
              fallback: CupertinoIcons.square_arrow_up,
              size: CNTheme.usesTouchLayout(context) ? 22 : 19,
            ),
      onSelected: _export,
      itemBuilder: (_) => [
        if (!compactSheet)
          PopupMenuItem(
            enabled: false,
            child: Text(scope, style: Theme.of(context).textTheme.labelMedium),
          ),
        if (!usesAndroidDocuments)
          PopupMenuItem(
            value: _ExportFormat.obsidian,
            child: Text(tr('增量导出到 Obsidian…')),
          ),
        if (!usesMobileFileTransfer)
          PopupMenuItem(
            value: _ExportFormat.eagle,
            child: Text(tr('导入到 Eagle…')),
          ),
        if (!usesAndroidDocuments && widget.publications != null)
          PopupMenuItem(
            value: _ExportFormat.publication,
            child: Text(tr('追加到作品随记…')),
          ),
        if (!usesAndroidDocuments) const PopupMenuDivider(),
        PopupMenuItem(
          value: _ExportFormat.markdown,
          child: Text(tr('导出 Markdown 与原图快照…')),
        ),
        PopupMenuItem(
          value: _ExportFormat.html,
          child: Text(tr('导出 HTML 图文快照…')),
        ),
      ],
      child: inSelection ? _toolbarMenuLabel(tr('导出')) : null,
    );
  }

  List<Widget> _workspaceActions({
    required bool wideFilters,
    required ButtonStyle style,
  }) {
    final palette = CNPalette.of(context);
    final iconSize = CNTheme.usesTouchLayout(context) ? 22.0 : 19.0;
    return [
      if (!_selectionMode)
        IconButton(
          key: const ValueKey('notes-multi-select'),
          tooltip: tr('选择笔记'),
          style: style,
          onPressed: _beginSelection,
          icon: CNSystemSymbol(
            'checklist',
            fallback: CupertinoIcons.checkmark_square,
            size: iconSize,
          ),
        ),
      IconButton(
        key: const ValueKey('notes-view-menu'),
        tooltip: tr('显示'),
        style: style,
        icon: widget.phone
            ? const CNSystemSymbol(
                'rectangle.grid.2x2',
                fallback: CupertinoIcons.rectangle_grid_2x2,
                size: 22,
              )
            : NoteLayoutGlyph(layout: _preferences.value.noteGalleryLayout),
        onPressed: _showDisplay,
      ),
      IconButton(
        key: const ValueKey('notes-filter-action'),
        tooltip: wideFilters
            ? (_wideFiltersOpen ? tr('关闭筛选栏') : tr('打开筛选栏'))
            : tr('筛选'),
        style: style,
        onPressed: wideFilters
            ? () => setState(() => _wideFiltersOpen = !_wideFiltersOpen)
            : _showFilters,
        isSelected: wideFilters && _wideFiltersOpen,
        icon: CNSystemSymbol(
          'line.3.horizontal.decrease',
          fallback: CupertinoIcons.line_horizontal_3_decrease,
          size: iconSize,
        ),
        selectedIcon: CNSystemSymbol(
          'line.3.horizontal.decrease',
          fallback: CupertinoIcons.line_horizontal_3_decrease,
          color: palette.accent,
          size: iconSize,
        ),
      ),
      if (widget.pageTools == null && !widget.phone)
        Container(
          width: 1,
          height: 16,
          margin: const EdgeInsets.symmetric(horizontal: 5),
          color: palette.separator,
        ),
      IconButton(
        tooltip: _trash ? tr('返回笔记') : tr('回收站'),
        style: style,
        onPressed: _toggleTrash,
        icon: CNSystemSymbol(
          _trash ? 'chevron.left' : 'trash',
          fallback: _trash ? CupertinoIcons.chevron_left : CupertinoIcons.trash,
          size: iconSize,
        ),
      ),
      if (!_trash && !_selectionMode) _exportMenu(style: style),
      CNPopupMenuButton<_Maintenance>(
        tooltip: _trash ? tr('回收站管理') : tr('笔记管理'),
        style: style,
        enabled: !_maintaining && !_exporting,
        icon: CNSystemSymbol(
          'ellipsis',
          fallback: CupertinoIcons.ellipsis,
          size: iconSize,
        ),
        onSelected: _maintain,
        itemBuilder: (_) => _trash
            ? [
                PopupMenuItem(
                  value: _Maintenance.cleanTrash,
                  child: Text(tr('清理已满 30 天的笔记…')),
                ),
              ]
            : [
                PopupMenuItem(
                  value: _Maintenance.tags,
                  child: Text(tr('标签管理…')),
                ),
                PopupMenuItem(
                  value: _Maintenance.attachments,
                  enabled: widget.attachments != null,
                  child: Text(tr('附件管理…')),
                ),
                if (widget.onOpenVocabulary != null)
                  PopupMenuItem(
                    value: _Maintenance.vocabulary,
                    child: Text(tr('生词本…')),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: _Maintenance.backup,
                  enabled: widget.attachments != null,
                  child: Text(tr('独立备份全部笔记…')),
                ),
                PopupMenuItem(
                  value: _Maintenance.restore,
                  enabled: widget.attachments != null,
                  child: Text(tr('恢复笔记备份…')),
                ),
              ],
      ),
    ];
  }

  Widget _toolbar(double width) {
    final buildTools = widget.pageTools;
    // The combined iPad buttons need more room alongside the notes search.
    final inlineActions = width >= (buildTools == null ? 512 : 720);
    final wideFilters = width >= CNBreakpoints.filtersPane;
    final inlineWindowsHeading =
        wideFilters &&
        widget.showHeading &&
        !widget.phone &&
        buildTools == null &&
        Theme.of(context).platform == TargetPlatform.windows &&
        MediaQuery.textScalerOf(context).scale(18) <= 22.5;
    final style = widget.phone
        ? LibraryPageTools.buttonStyle(context)
        : buildTools == null
        ? CNCompactWindowToolbar.buttonStyle(context)
        : LibraryPageTools.buttonStyle(context);
    final actions = [
      if (!_trash && !widget.phone) _savedViewMenu(style),
      ..._workspaceActions(wideFilters: wideFilters, style: style),
    ];
    final showHeading = widget.showHeading || _trash;
    final count = _workspaceCount;
    final heading = [
      Semantics(
        header: true,
        child: Text(
          _trash
              ? tr('笔记回收站')
              : widget.phone
              ? tr('笔记')
              : tr('笔记工作区'),
          key: const ValueKey('notes-workspace-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleLarge!.copyWith(
            fontSize: widget.phone ? 34 : 18,
            height: 1.25,
            letterSpacing: 0,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      Text(
        count.label,
        key: const ValueKey('notes-workspace-count'),
        semanticsLabel: count.semanticsLabel,
        style: TextStyle(
          fontSize: 12,
          color: CNPalette.of(context).textSecondary,
        ),
      ),
    ];
    const actionsKey = ValueKey('notes-workspace-actions');
    final controls = widget.phone
        ? CNGlassCapsule(
            key: actionsKey,
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          )
        : buildTools == null
        ? CNMacControlGroup(
            liveGlass: inlineActions,
            child: Row(
              key: actionsKey,
              mainAxisSize: MainAxisSize.min,
              children: actions,
            ),
          )
        : KeyedSubtree(
            key: _pageToolsKey,
            child: KeyedSubtree(key: actionsKey, child: buildTools(actions)),
          );
    final search = widget.phone && !_trash
        ? Row(
            spacing: 8,
            children: [
              Expanded(child: _workspaceSearch()),
              CNGlassCapsule(child: _savedViewMenu(style)),
            ],
          )
        : _workspaceSearch();
    return Padding(
      key: const ValueKey('notes-workspace-header'),
      padding: widget.phone
          ? const EdgeInsets.fromLTRB(20, 10, 20, 10)
          : const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (inlineWindowsHeading)
            Row(
              spacing: 12,
              children: [
                ...heading,
                Expanded(child: search),
                controls,
              ],
            )
          else ...[
            if (showHeading) ...[
              Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: heading,
              ),
              const SizedBox(height: 10),
            ],
            if (inlineActions)
              Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 12),
                  controls,
                ],
              )
            else ...[
              search,
              const SizedBox(height: 8),
              // Scroll only when the window is narrower than the actions.
              if (buildTools == null)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: controls,
                )
              else
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: controls,
                ),
            ],
          ],
          if (_viewRange.scope != _Scope.all)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: InputChip(
                  key: const ValueKey('notes-active-source-scope'),
                  label: Text(
                    _scopeLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  deleteButtonTooltipMessage: tr('移除来源筛选'),
                  onDeleted: () => _change(() {
                    _scope = _Scope.all;
                    _pinnedRange = null;
                  }),
                ),
              ),
            ),
          if (_exporting)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
                  if (_publishingAndroidExport)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 8),
                      child: Text(tr('正在保存…')),
                    )
                  else
                    TextButton(
                      onPressed: _cancelExport
                          ? null
                          : () => setState(() => _cancelExport = true),
                      child: Text(_cancelExport ? tr('正在取消…') : tr('取消导出')),
                    ),
                ],
              ),
            ),
          if (_pinnedRangeUnavailable)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                tr('已保存视图的来源范围暂不可用。可修改来源范围后更新视图。'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _keyboard(Widget child) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent || _editingText || _detailRoute != null) {
        return KeyEventResult.ignored;
      }
      final command =
          HardwareKeyboard.instance.isMetaPressed ||
          HardwareKeyboard.instance.isControlPressed;
      if (command &&
          event.logicalKey == LogicalKeyboardKey.keyA &&
          !_reviewing) {
        _selectPage();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape &&
          (_selectionMode || _checked.isNotEmpty)) {
        _clearSelection();
        return KeyEventResult.handled;
      }
      if ((event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace) &&
          _checked.isNotEmpty) {
        if (_trash) {
          unawaited(_permanentDelete(_checked.values.toList()));
        } else {
          unawaited(_deleteSelected());
        }
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.f2 && !_trash) {
        final note = _checked.length == 1
            ? _checked.values.single
            : _checked.isEmpty
            ? _selected?.note
            : null;
        if (note != null) {
          unawaited(_renameNote(note));
          return KeyEventResult.handled;
        }
      }
      if (event.logicalKey == LogicalKeyboardKey.keyC &&
          (HardwareKeyboard.instance.isMetaPressed ||
              HardwareKeyboard.instance.isControlPressed) &&
          !_editingText &&
          _copyCandidate != null &&
          NoteImageClipboard.supported) {
        _copySelected();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final windowCount = widget.windowCount;
      if (windowCount != null &&
          windowCount.value != (_trash ? null : _workspaceCount)) {
        // The title bar is a sibling of the gallery in the desktop shell.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.windowCount == windowCount) {
            windowCount.value = _trash ? null : _workspaceCount;
          }
        });
      }
      final wide = constraints.maxWidth >= CNBreakpoints.detailPane,
          filters = constraints.maxWidth >= CNBreakpoints.filtersPane;
      final showFilters = filters && _wideFiltersOpen;
      return _keyboard(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(constraints.maxWidth),
            const Divider(height: 1),
            Expanded(
              child: _reviewing && _inlineDetail
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 740),
                        child: _detail(close: () => _closeDetail(inline: true)),
                      ),
                    )
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (showFilters) ...[
                                SizedBox(
                                  width: 236,
                                  child: _filters(
                                    onClose: () => setState(
                                      () => _wideFiltersOpen = false,
                                    ),
                                  ),
                                ),
                                const VerticalDivider(width: 1),
                              ],
                              Expanded(child: _results(wide)),
                              if (wide && _inlineDetail && _selected != null)
                                const SizedBox(width: 351),
                            ],
                          ),
                        ),
                        if (_inlineDetail && _selected != null && !wide)
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _requestDetailClose(
                                () => _closeDetail(inline: true),
                              ),
                              child: ColoredBox(
                                color: Colors.black.withValues(alpha: .28),
                              ),
                            ),
                          ),
                        if (_inlineDetail && _selected != null)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            right: 0,
                            width: constraints.maxWidth.clamp(0, 351),
                            child: Material(
                              elevation: wide ? 0 : 12,
                              color: CNPalette.of(context).canvas,
                              child: Row(
                                children: [
                                  const VerticalDivider(width: 1),
                                  Expanded(
                                    child: _detail(
                                      close: () => _closeDetail(inline: true),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _previewRelayoutTimer?.cancel();
    _preferences.removeListener(_displayChanged);
    widget.privacy?.removeListener(_privacyChanged);
    if (widget.preferences == null) _preferences.dispose();
    _search.dispose();
    _filterTags.dispose();
    _scroll.dispose();
    _focus.dispose();
    _reviewFocus.dispose();
    _clearDetailImage();
    _thumbnails.dispose();
    super.dispose();
  }

  List<NoteGalleryItem> _exportItems() {
    if (_checked.isNotEmpty) {
      final notes = widget.store.query(
        AnnotationQuery(
          visibility: _sources.visibility,
          annotationIds: _checked.keys,
          kinds: _workspaceKinds,
          limit: _checked.length,
        ),
      );
      return notes.map(_item).toList();
    }
    final count = widget.store.count(_filter());
    if (count == 0) return [];
    return widget.store
        .query(_filter(offset: 0, limit: count))
        .map(_item)
        .toList();
  }

  Future<ResolvedAnnotationImage> _resolveImage(Annotation note) =>
      resolveNoteExportImage(
        note,
        attachments: widget.attachments,
        lookup: (id) => _sources.registeredEntryFor(id),
        openDocument: widget.openDocument,
      );

  Future<void> _publishWorkNote() async {
    final publications = widget.publications;
    if (publications == null ||
        _publishing ||
        _exporting ||
        _maintaining ||
        _trash ||
        !await _confirmContinue() ||
        !mounted) {
      return;
    }
    if (_publishing || _exporting || _maintaining || _trash) return;

    final items = _exportItems();
    if (items.isEmpty) {
      _message(tr('当前范围没有可发布的摘录。'));
      return;
    }
    final scopes = {
      for (final item in items)
        _sources.seriesIdentityFor(item.note.documentId) ??
            item.note.documentId,
    };
    if (scopes.length != 1) {
      _message(tr('所选摘录来自多个作品，请缩小范围后分次发布。'), kind: CNNoticeKind.warning);
      return;
    }
    final scope = scopes.single;
    final scopeKey =
        '${scope is SeriesId ? 'series' : 'document'}:${scope.value}';
    setState(() => _publishing = true);
    try {
      final result = await showNotePublication(
        context,
        service: NotePublicationService(
          store: publications,
          resolveImage: _resolveImage,
        ),
        scopeKey: scopeKey,
        scopeTitle: items.first.entry.series.title,
        exportScope: _exportScope(items.length),
        annotations: items.map((item) => item.note).toList(),
        sourceTitles: {
          for (final item in items) item.note.documentId.value: item.source,
        },
        linkedPath: publications.targetForScope(scopeKey)?.path,
      );
      if (result == null || !mounted) return;
      final summary = result.added == 0
          ? tr('没有新增摘录')
          : trf('已追加 {count} 则摘录', {'count': result.added});
      _message(
        result.recordPending
            ? trf('{summary}。发布记录待核对，下次发布会重新核对。', {'summary': summary})
            : summary,
        kind: result.recordPending
            ? CNNoticeKind.warning
            : result.added == 0
            ? CNNoticeKind.info
            : CNNoticeKind.success,
      );
    } catch (error) {
      if (mounted) {
        _message(notePublicationError(error), kind: CNNoticeKind.error);
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  Future<void> _export(_ExportFormat format) async {
    if (_trash || _exporting || _maintaining || _publishing) return;
    if (format == _ExportFormat.publication) {
      if (!usesAndroidDocuments) await _publishWorkNote();
      return;
    }
    final items = _exportItems();
    if (items.isEmpty) return;
    final scope = _exportScope(items.length);
    if (format == _ExportFormat.eagle) {
      await _exportEagle(items, scope);
      return;
    }
    if (format == _ExportFormat.obsidian) {
      if (!usesAndroidDocuments) await _exportObsidian(items);
      return;
    }
    final useFiles = usesMobileFileTransfer;
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    try {
      final destination = useFiles
          ? null
          : await getDirectoryPath(
              confirmButtonText: trf('导出 {count} 则笔记', {'count': items.length}),
            );
      if (!mounted || (!useFiles && destination == null)) return;
      final notes = items.map((i) => i.note).toList();
      final titles = {
        for (final item in items) item.note.documentId.value: item.source,
      };
      final stage = useFiles
          ? await createMobileTransferStage('manjian-notes-export-')
          : null;
      final String path;
      try {
        final output = stage?.path ?? destination!;
        bool isCancelled() => !mounted || _cancelExport;
        final String directory;
        if (format == _ExportFormat.html) {
          final result =
              await NoteHtmlExportService(resolveImage: _resolveImage).export(
                destination: output,
                title: tr('漫笺笔记'),
                annotations: notes,
                sourceTitles: titles,
                isCancelled: isCancelled,
              );
          directory = result.directory;
          path = result.htmlPath;
        } else {
          final result =
              await AnnotationExportService(resolveImage: _resolveImage).export(
                destination: output,
                title: tr('漫笺笔记'),
                annotations: notes,
                sourceTitles: titles,
                isCancelled: isCancelled,
              );
          directory = result.directory;
          path = directory;
        }
        if (useFiles) {
          if (isCancelled()) throw const AnnotationExportCancelled();
          if (usesAndroidDocuments) {
            setState(() => _publishingAndroidExport = true);
          }
          if (!await mobileFileTransfer.exportDirectory(directory)) {
            throw const AnnotationExportCancelled();
          }
        }
      } finally {
        if (stage != null) await stage.delete(recursive: true);
      }
      if (mounted) {
        _message(
          trf('已导出 {count} 则笔记', {'count': items.length}),
          detail: useFiles ? tr('已存到所选位置') : path,
          kind: CNNoticeKind.success,
        );
      }
    } on AnnotationExportCancelled {
      if (mounted) _message(tr('已取消导出'));
    } catch (_) {
      if (mounted) {
        _message(tr('导出未完成。请确认来源可读取及目标文件夹可写，然后重试。'), kind: CNNoticeKind.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _publishingAndroidExport = false;
        });
      }
    }
  }

  Future<void> _exportObsidian(List<NoteGalleryItem> items) async {
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    DirectoryAccess? access;
    var exported = false;
    try {
      access = await DirectoryAccess.pick(
        confirmButtonText: trf('核对 {count} 则并增量导出', {'count': items.length}),
      );
      if (!mounted || access == null) return;
      final result = await AnnotationExportService(resolveImage: _resolveImage)
          .exportIncrementally(
            destination: access.path,
            title: tr('漫笺笔记'),
            annotations: [for (final item in items) item.note],
            sourceTitles: {
              for (final item in items) item.note.documentId.value: item.source,
            },
            isCancelled: () => !mounted || _cancelExport,
          );
      exported = true;
      if (!mounted) return;
      final added = result.added;
      _message(
        trf('Obsidian：新增 {added} 则，跳过已有 {skipped} 则', {
          'added': added?.annotationCount ?? 0,
          'skipped': result.alreadyPresent,
        }),
        detail: added?.directory,
        kind: added == null ? CNNoticeKind.info : CNNoticeKind.success,
      );
    } on AnnotationExportCancelled {
      if (mounted) _message(tr('已取消导出'));
    } catch (_) {
      if (mounted) {
        _message(
          tr('Obsidian 导出未完成。请确认来源可读取及所选文件夹可写，然后重试。'),
          kind: CNNoticeKind.error,
        );
      }
    } finally {
      try {
        try {
          await access?.close();
        } catch (_) {
          // Native release is idempotent. Retry one transient channel failure
          // without turning an already saved export into a reported failure.
          try {
            await access?.close();
          } catch (_) {
            if (mounted) {
              _message(
                exported
                    ? tr('Obsidian 笔记已导出，但系统文件夹访问未能释放。请退出漫笺后重新打开。')
                    : tr('系统文件夹访问未能释放。请退出漫笺后重新打开，再重试导出。'),
                kind: CNNoticeKind.warning,
              );
            }
          }
        }
      } finally {
        if (mounted) setState(() => _exporting = false);
      }
    }
  }

  Future<void> _exportEagle(List<NoteGalleryItem> items, String scope) async {
    if (usesMobileFileTransfer) {
      _message(tr('Eagle 导入需要在电脑端使用；可在此设备导出 Markdown 或 HTML 图文快照。'));
      return;
    }
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    final service = EagleExportService(resolveImage: _resolveImage);
    try {
      final target = await service.connect();
      if (!mounted || _cancelExport) return;
      final choice = await _chooseEagleFolder(target, scope);
      if (choice == null || !mounted || _cancelExport) return;
      final result = await service.export(
        annotations: items.map((i) => i.note).toList(),
        sourceTitles: {
          for (final item in items) item.note.documentId.value: item.source,
        },
        target: target,
        folderId: choice.isEmpty ? null : choice,
        isCancelled: () => !mounted || _cancelExport,
      );
      if (!mounted) return;
      final summary = trf('导入 {imported} 张，已有 {present} 张，跳过 {bookmarks} 个书签', {
        'imported': result.imported,
        'present': result.alreadyPresent,
        'bookmarks': result.skippedBookmarks,
      });
      if (result.complete) {
        _message(
          trf('Eagle：{summary}', {'summary': summary}),
          kind: CNNoticeKind.success,
        );
      } else {
        await _showEagleResult(result, summary);
      }
    } on EagleApiException catch (error) {
      if (mounted) {
        if (_cancelExport) {
          _message(tr('已取消 Eagle 导入'));
        } else {
          await _exportNotice(tr('无法导入 Eagle'), error.message);
        }
      }
    } catch (_) {
      if (mounted) {
        if (_cancelExport) {
          _message(tr('已取消 Eagle 导入'));
        } else {
          await _exportNotice(
            tr('Eagle 导入未完成'),
            tr('请检查 Eagle 当前资料库和图片来源后重试。已导入的项目会在重试时跳过。'),
          );
        }
      }
    } finally {
      service.close();
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<String?> _chooseEagleFolder(
    EagleConnection target,
    String scope,
  ) async {
    final message = [
      target.libraryName,
      if (target.libraryPath != null) target.libraryPath!,
      trf('{scope}。已在该库中的图片和页面书签会跳过。', {'scope': scope}),
    ].join('\n');
    final options = {
      '': tr('不指定文件夹'),
      for (final folder in target.folders) folder.id: folder.path,
    };
    if (CNNativeForms.available) {
      final values = await CNNativeForms.show(
        title: tr('导入到 Eagle'),
        message: message,
        submit: tr('开始导入'),
        fields: [
          {
            'id': 'folder',
            'label': tr('目标文件夹'),
            'value': '',
            'options': [
              for (final e in options.entries)
                {'value': e.key, 'label': e.value},
            ],
          },
        ],
      );
      return values?['folder'] as String?;
    }
    var selected = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => CNDialog(
          title: Text(tr('导入到 Eagle')),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(message),
                const SizedBox(height: 16),
                NotePopup<String>(
                  label: tr('目标文件夹'),
                  value: selected,
                  options: options,
                  onSelected: (value) => refresh(() => selected = value),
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
              onPressed: () => Navigator.pop(context, selected),
              child: Text(tr('开始导入')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportNotice(String title, String message) async {
    if (CNNativeForms.available) {
      await cnAlert<void>(
        context,
        title: title,
        message: message,
        actions: [
          CNAlertAction(label: tr('好'), isDefault: true, isCancel: true),
        ],
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(title),
          content: SelectableText(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('好')),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _showEagleResult(EagleExportResult result, String summary) =>
      _exportNotice(
        result.cancelled ? tr('已停止 Eagle 导入') : tr('部分图片未导入 Eagle'),
        [
          summary,
          trf('失败 {failures} 则，未处理 {remaining} 则。已导入的项目会保留，重试时跳过。', {
            'failures': result.failures.length,
            'remaining': result.remaining,
          }),
          if (result.failures.isNotEmpty) result.failures.first.message,
        ].join('\n'),
      );

  Future<void> _copyImage(NoteGalleryItem item) async {
    if (_copying != null || item.note.kind == AnnotationKind.bookmark) return;
    setState(() => _copying = item.note.id);
    try {
      final bytes = await _thumbnails.loadFull(item);
      if (bytes == null) throw StateError('image unavailable');
      await const NoteImageClipboard().copy(bytes);
      if (mounted) _message(tr('已复制完整图片'), kind: CNNoticeKind.success);
    } catch (_) {
      if (mounted) _message(tr('图片未复制。请确认截图可读取后重试。'), kind: CNNoticeKind.error);
    } finally {
      if (mounted) setState(() => _copying = null);
    }
  }

  void _copySelected() {
    if (_editingText) return;
    final item = _copyCandidate;
    if (item != null && NoteImageClipboard.supported) {
      unawaited(_copyImage(item));
    }
  }

  NoteGalleryItem? get _copyCandidate => _checked.length == 1
      ? _item(_checked.values.single)
      : _checked.isEmpty
      ? _selected
      : null;

  bool get _editingText {
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  Future<void> _renameNote(Annotation note) async {
    if (!await _confirmContinue() || !mounted) return;
    final name = await _viewName(
      tr('重命名笔记'),
      tr('保存'),
      initial: noteTitle(_noteById(note.id) ?? note),
      fieldLabel: tr('笔记名称'),
      maxLength: 200,
    );
    if (name == null || !mounted) return;
    try {
      final renamed = _service.rename(note, name);
      setState(() {
        if (_checked.containsKey(note.id)) _checked[note.id] = renamed;
        if (_selected?.note.id == note.id) {
          _selected = _item(renamed);
          _editorKey = GlobalKey();
        }
        _reload(reset: false);
      });
      _message(tr('已重命名'), kind: CNNoticeKind.success);
    } catch (_) {
      if (mounted) {
        _message(tr('名称未保存，请确认笔记仍在工作区后重试。'), kind: CNNoticeKind.error);
      }
    }
  }

  Future<void> _copyNoteText(String text, String message) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) _message(message, kind: CNNoticeKind.success);
    } catch (_) {
      if (mounted) _message(tr('未能复制，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _copyText(NoteGalleryItem item) {
    final note = _noteById(item.note.id) ?? item.note;
    return _copyNoteText(
      [
        noteTitle(note),
        if (note.body.isNotEmpty && note.body != noteTitle(note)) note.body,
        item.source,
        _caption(item),
        if (note.point case final point?)
          trf('页面归一化坐标：{coordinates}', {
            'coordinates': notePointCoordinates(point),
          }),
      ].join('\n'),
      tr('已复制笔记文字'),
    );
  }

  Future<void> _copySourceLink(NoteGalleryItem item) => _copyNoteText(
    NoteSourceLink.fromAnnotation(item.note).uri.toString(),
    tr('已复制回源链接'),
  );

  Future<void> _showSeries(NoteGalleryItem item) async {
    if (!await _confirmContinue() || !mounted) return;
    await _change(() {
      _debounce?.cancel();
      _query = _search.text;
      _selected = null;
      _inlineDetail = false;
      _clearDetailImage();
      _setReference(item.entry, item.note);
      _scope = _Scope.series;
    });
  }

  String _scopeLabel() {
    final entry = _referenceEntry;
    final reference = _reference;
    return switch (_viewRange.scope) {
      _Scope.all => tr('全部'),
      _Scope.series => trf('作品 · {title}', {
        'title': entry?.series.title ?? tr('暂不可用'),
      }),
      _Scope.volume => trf('卷册 · {title}', {
        'title': entry?.publication.title ?? tr('暂不可用'),
      }),
      _Scope.page => [
        tr('页面'),
        ?entry?.publication.title,
        if (reference != null)
          _referencePages(reference)
                  .where((page) => page.id == _referencePage?.value)
                  .firstOrNull
                  ?.label ??
              tr('暂不可用')
        else
          tr('暂不可用'),
      ].join(' · '),
    };
  }

  Future<void> _imageMenu(NoteGalleryItem item, Offset position) async {
    final wide =
        (context.findRenderObject()! as RenderBox).size.width >=
        CNBreakpoints.detailPane;
    final notes = _checked.containsKey(item.note.id)
        ? _checked.values.toList()
        : [item.note];
    final multiple = notes.length > 1;
    final count = notes.length;
    final items = <PopupMenuEntry<String>>[
      if (multiple)
        PopupMenuItem(
          enabled: false,
          child: Text(trf('已选 {count} 则笔记', {'count': count})),
        )
      else ...[
        PopupMenuItem(value: 'detail', child: Text(tr('查看笔记'))),
        if (!_trash)
          PopupMenuItem(
            value: 'read',
            enabled: item.sourceAvailable,
            child: Text(tr('回到漫画')),
          ),
        PopupMenuItem(
          value: 'select',
          child: Text(
            _checked.containsKey(item.note.id) ? tr('取消选择此笔记') : tr('选择此笔记'),
          ),
        ),
        const PopupMenuDivider(),
        if (NoteImageClipboard.supported &&
            item.note.kind != AnnotationKind.bookmark)
          PopupMenuItem(value: 'copy', child: Text(tr('复制图片'))),
        PopupMenuItem(value: 'text', child: Text(tr('复制笔记文字'))),
        PopupMenuItem(value: 'link', child: Text(tr('复制回源链接'))),
        const PopupMenuDivider(),
      ],
      if (_trash) ...[
        PopupMenuItem(
          value: 'restore',
          child: Text(
            multiple ? trf('恢复已选 {count} 则笔记', {'count': count}) : tr('恢复笔记'),
          ),
        ),
        PopupMenuItem(
          value: 'permanentDelete',
          child: Text(
            multiple
                ? trf('永久删除已选 {count} 则笔记…', {'count': count})
                : tr('永久删除…'),
          ),
        ),
      ] else ...[
        if (!multiple) PopupMenuItem(value: 'rename', child: Text(tr('重命名…'))),
        PopupMenuItem(
          value: 'tags',
          child: Text(
            multiple
                ? trf('为已选 {count} 则添加标签…', {'count': count})
                : tr('添加标签…'),
          ),
        ),
        if (multiple ||
            item.note.reviewStatus != AnnotationReviewStatus.organized)
          PopupMenuItem(
            value: 'organized',
            child: Text(
              multiple
                  ? trf('将已选 {count} 则标为已整理', {'count': count})
                  : tr('标为已整理'),
            ),
          ),
        if (multiple || item.note.reviewStatus != AnnotationReviewStatus.inbox)
          PopupMenuItem(
            value: 'inbox',
            child: Text(
              multiple
                  ? trf('将已选 {count} 则标为待整理', {'count': count})
                  : tr('标为待整理'),
            ),
          ),
        if (!multiple)
          PopupMenuItem(value: 'series', child: Text(tr('仅看这个作品'))),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            multiple
                ? trf('将已选 {count} 则移入回收站…', {'count': count})
                : tr('移入回收站…'),
          ),
        ),
      ],
    ];
    String? action;
    try {
      action = await cnShowMenu<String>(
        context: context,
        globalPosition: position,
        semanticLabel: tr('笔记操作'),
        items: items,
      );
    } finally {
      if (mounted) {
        _focus.unfocus(disposition: UnfocusDisposition.scope);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) FocusScope.of(context).requestFocus(_focus);
        });
      }
    }
    if (!mounted) return;
    switch (action) {
      case 'copy':
        await _copyImage(item);
      case 'detail':
        await _select(item, wide);
      case 'read':
        if (await _confirmContinue() && mounted) {
          await widget.onRead(item.entry, item.note);
        }
      case 'rename':
        await _renameNote(item.note);
      case 'select':
        _toggleChecked(item);
      case 'text':
        await _copyText(item);
      case 'link':
        await _copySourceLink(item);
      case 'tags':
        await _batch(NoteTagOperation.add, notes: notes);
      case 'organized':
        await _batchStatus(AnnotationReviewStatus.organized, notes: notes);
      case 'inbox':
        await _batchStatus(AnnotationReviewStatus.inbox, notes: notes);
      case 'series':
        await _showSeries(item);
      case 'delete':
        await _deleteNotes(notes);
      case 'restore':
        await _restoreNotes(notes);
      case 'permanentDelete':
        await _permanentDelete(notes);
    }
  }
}

class _BatchTags extends StatefulWidget {
  const _BatchTags({
    required this.operation,
    required this.count,
    required this.recentTags,
  });
  final NoteTagOperation operation;
  final int count;
  final List<String> recentTags;
  @override
  State<_BatchTags> createState() => _BatchTagsState();
}

class _BatchTagsState extends State<_BatchTags> {
  final _input = TextEditingController();
  bool _emptyError = false;
  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
  }

  void _onInputChanged() {
    if (_emptyError && parseNoteTags(_input.text).isNotEmpty) {
      setState(() => _emptyError = false);
    }
  }

  @override
  void dispose() {
    _input.removeListener(_onInputChanged);
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final tags = parseNoteTags(_input.text);
    if (widget.operation != NoteTagOperation.replace && tags.isEmpty) {
      setState(() => _emptyError = true);
      return;
    }
    Navigator.pop(context, tags);
  }

  @override
  Widget build(BuildContext context) {
    final label = switch (widget.operation) {
      NoteTagOperation.add => tr('添加标签'),
      NoteTagOperation.remove => tr('移除标签'),
      NoteTagOperation.replace => tr('替换全部标签'),
    };
    return NoteSheet(
      title: label,
      subtitle: trf('修改已选的 {count} 则笔记', {'count': widget.count}),
      content: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.operation == NoteTagOperation.replace)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(tr('这会清空所选笔记原有的全部标签，并替换为下方标签。')),
              ),
            NoteTagField(controller: _input, suggestions: widget.recentTags),
            if (_emptyError)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('请输入至少一个标签'),
                  style: TextStyle(
                    fontSize: 12,
                    color: CNPalette.of(context).destructive,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _submit, child: Text(label)),
      ],
    );
  }
}
