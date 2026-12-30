import 'library_macos_chrome.dart';
import '../discovery/metadata_identity.dart';
import '../editorial/editorial_quick_access.dart';
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'library_file_locations.dart';
import 'private_series_detail_screen.dart' show privateSeriesActions;
import 'remote_file_relocation.dart';
import 'edition_tags.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_one_click_enrich_dialog.dart';
import '../discovery/series_metadata_panel.dart'
    show SeriesCredits, SeriesMetadataAction, SeriesMetadataPanel;
import '../discovery/wikipedia_publication_panel.dart';
import 'series_detail_header.dart';
import 'series_portrait_dock.dart';
import 'series_cinematic_hero.dart';
import 'series_workspace_shell.dart';
import 'series_workspace_notes.dart';
import 'series_workspace_metadata.dart';
import 'series_volume_rail.dart';
import 'series_chapter_panel.dart';
import 'series_resource_overview.dart';
import 'series_resource_overview_panel.dart';
import 'series_volume_actions.dart';
import 'series_volume_groups.dart';
import 'publication_section.dart';
import 'publication_status.dart';
import 'series_volume_editions.dart';
import 'series_edition_choices.dart';
import 'series_reading_editions.dart';
import 'series_resume_resolver.dart';
import 'series_volume_selection.dart';
import 'series_cover.dart';
import 'series_background_picker.dart';
import 'series_background_selection.dart';
import 'series_backdrop.dart';
import 'library_storage.dart';
import 'media_library_filter.dart' show seriesPublicationDate;
import '../settings/app_preferences.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';
import 'book_metadata.dart';
import 'dart:math' as math;
import 'dart:async';
import '../covers/cover_cache.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/download_queue.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;

import 'series_volume_sort.dart';
import 'series_volume_layout.dart';
import 'volume_display_name.dart';
import 'series_volume_row.dart';
import 'series_window_toolbar.dart';
import 'standalone_comic_detail.dart';
import 'windows_library_window_chrome.dart';

class SeriesDetailScreen extends StatelessWidget {
  final bool phone;
  final ComicDiscovery? discovery;
  final Widget? relatedLinks;
  final Widget? personalActivity;
  final WidgetBuilder? readingActivityBuilder;
  final AnnotationStore annotationStore;
  final Set<DocumentId> annotationDocumentIds;
  final ValueChanged<Annotation> onOpenAnnotation;
  final Listenable? annotationChanges;
  final SeriesWorkspacePage initialPage;
  final AppPreferencesStore appPreferences;
  final CoverCache? covers;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final Future<ComicDocument> Function(DocumentId) openMetadataDocument;
  final Future<ComicInfo?> Function(DocumentId) loadMetadata;
  final bool Function(DocumentId)? hasEditedFileMetadata;
  final Future<List<BookFilePath>> Function(LibraryEntry)? loadFilePaths;
  const SeriesDetailScreen({
    super.key,
    this.windowsChrome,
    this.phone = false,
    this.onBrowseAuthor,
    required this.openMetadataDocument,
    required this.loadMetadata,
    this.hasEditedFileMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onRenameVolumes,
    this.onEditEditorial,
    this.onCropVolumes,
    this.onShowChapters,
    this.onShowReadingChapters,
    this.wantToRead = false,
    this.onToggleWantToRead,
    this.onMoveToPrivacySpace,
    this.onLockPrivacySpace,
    this.onRemoveFromPrivacySpace,
    this.discovery,
    this.relatedLinks,
    this.personalActivity,
    this.readingActivityBuilder,
    required this.annotationStore,
    required this.annotationDocumentIds,
    required this.onOpenAnnotation,
    this.annotationChanges,
    this.initialPage = SeriesWorkspacePage.reading,
    this.onSendToKindle,
    this.downloadAction,
    this.onReviewVolume,
    this.onRemarkVolume,
    this.onFolderSettingsVolume,
    required this.appPreferences,
    this.covers,
    this.offline,
    this.downloadQueue,
    required this.summary,
    required this.seriesDocuments,
    required this.filteredDocuments,
    required this.fileAvailability,
    required this.sort,
    required this.onSort,
    required this.volumeGroupAnchor,
    required this.onVolumeGroupChanged,
    required this.editionFilter,
    required this.editionCatalog,
    this.linkedReading,
    required this.onResetReadingEdition,
    required this.onEditionFilterChanged,
    required this.hiddenVersionPublications,
    required this.onOpen,
    this.onOpenFromBeginning,
    this.onContinue,
    required this.shelves,
    required this.seriesShelves,
    required this.onToggleShelf,
    required this.onCreateShelf,
    required this.onEdit,
    this.onChooseSeriesCover,
    this.onCropSeriesCover,
    this.onResetSeriesCover,
    this.background,
    this.onManageSeriesBackground,
    this.onCropBookCover,
    this.onResetBookCover,
    required this.onMove,
    this.onMoveVolumes,
    this.onMergeSeries,
    required this.onEdition,
    this.onBatchEdition,
    required this.onBookShelves,
    required this.onToggleRead,
    this.onMarkVolumesRead,
    this.onMarkVolumesUnread,
    this.fullSeries = false,
    this.coverRefresh = 0,
    this.repairingCovers = false,
    this.onRepairCovers,
    this.fillingMangaTag = false,
    this.onFillMangaTag,
    this.fillingDirectoryEditions = false,
    this.onFillDirectoryEditions,
    this.storageScope,
    required this.storage,
    this.onUpload,
    this.onRemoveLocal,
    this.onRemoveDownload,
    this.onQueueVolumes,
    this.onRemoveVolumes,
    this.onDeleteLocalVolumes,
    this.canQueueVolume,
    this.canRemoveVolume,
    this.canDeleteLocalVolume,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
  }) : assert(
         (onLockPrivacySpace == null) == (onRemoveFromPrivacySpace == null),
       );

  final WindowsLibraryWindowChrome? windowsChrome;
  final ValueChanged<String>? onBrowseAuthor;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final VoidCallback? onMoveToPrivacySpace;
  final VoidCallback? onLockPrivacySpace, onRemoveFromPrivacySpace;
  final SeriesSummary summary;
  final List<LibraryEntry> seriesDocuments;
  final List<LibraryEntry> filteredDocuments;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final SeriesVolumeSort sort;
  final ValueChanged<SeriesVolumeSort> onSort;
  final DocumentId? volumeGroupAnchor;
  final ValueChanged<DocumentId> onVolumeGroupChanged;
  final SeriesEditionFilter editionFilter;
  final SeriesEditionCatalog editionCatalog;
  final ({SeriesSummary summary, SeriesEditionFilter group, bool fallback})?
  linkedReading;
  final VoidCallback onResetReadingEdition;
  final ValueChanged<SeriesEditionFilter> onEditionFilterChanged;
  final Set<PublicationId> hiddenVersionPublications;
  final VoidCallback onEdit;
  final VoidCallback? onChooseSeriesCover,
      onCropSeriesCover,
      onResetSeriesCover;
  final ValueChanged<LibraryEntry>? onCropBookCover, onResetBookCover;
  final ValueListenable<SeriesBackgroundSelection>? background;
  final void Function(SeriesBackgroundPreviewBuilder, Size, Size?)?
  onManageSeriesBackground;
  final ValueChanged<LibraryEntry>? onRenameVolume;
  final ValueChanged<LibraryEntry>? onEditEditorial;
  final Future<bool> Function(List<LibraryEntry>)? onRenameVolumes,
      onCropVolumes;
  final ValueChanged<LibraryEntry>? onSendToKindle, onReviewVolume;
  final VoidCallback? Function(LibraryEntry)? downloadAction;
  final ValueChanged<LibraryEntry>? onRemarkVolume;
  final ValueChanged<LibraryEntry>? onFolderSettingsVolume;
  final ValueChanged<LibraryEntry>? onMove;
  final Future<bool> Function(List<LibraryEntry>)? onMoveVolumes;
  final VoidCallback? onMergeSeries;
  final ValueChanged<LibraryEntry> onEdition;
  final ValueChanged<Set<DocumentId>>? onBatchEdition;
  final ValueChanged<LibraryEntry> onBookShelves;
  final ValueChanged<LibraryEntry> onToggleRead;
  final bool Function(List<LibraryEntry>)? onMarkVolumesRead,
      onMarkVolumesUnread;
  final ValueChanged<LibraryEntry> onOpen;
  final ValueChanged<LibraryEntry>? onOpenFromBeginning;
  final ValueChanged<LibraryEntry?>? onShowChapters;
  final void Function(LibraryEntry?, SeriesSummary)? onShowReadingChapters;
  final VoidCallback? onContinue;
  final List<Shelf> shelves;
  final Set<ShelfId> seriesShelves;
  final ValueChanged<ShelfId> onToggleShelf;
  final VoidCallback onCreateShelf;
  final bool fullSeries, repairingCovers;
  final int coverRefresh;
  final bool fillingMangaTag, fillingDirectoryEditions;
  final VoidCallback? onRepairCovers, onFillMangaTag, onFillDirectoryEditions;
  final String? storageScope;
  final LibraryStorage storage;
  final void Function(LibraryEntry, DocumentReplica)? onUpload;
  final ValueChanged<LibraryEntry>? onRemoveLocal, onRemoveDownload;
  final Future<bool> Function(List<LibraryEntry>)? onQueueVolumes,
      onRemoveVolumes,
      onDeleteLocalVolumes;
  final bool Function(LibraryEntry)? canQueueVolume,
      canRemoveVolume,
      canDeleteLocalVolume;
  final ValueChanged<LibraryEntry>? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;

  bool get _cinematic =>
      appPreferences.value.seriesDetailStyle == SeriesDetailStyle.cinematic;
  bool get _privateWorkspace => onLockPrivacySpace != null;

  SeriesVolumeLayout _volumeLayout(bool readingHome) {
    return readingHome
        ? appPreferences.value.seriesCinematicVolumeLayout
        : appPreferences.value.seriesVolumeLayout;
  }

  @override
  Widget build(BuildContext context) {
    final chrome = windowsChrome;
    if (chrome == null) return _buildDetail(context, null);
    return ValueListenableBuilder(
      valueListenable: chrome.metrics,
      builder: (context, metrics, _) => _buildDetail(context, metrics),
    );
  }

  Widget _buildDetail(
    BuildContext context,
    WindowsLibraryTitlebarMetrics? windowsTitlebar,
  ) {
    final entry = _standaloneEntry(context);
    if (entry == null) return _buildSeriesDetail(context, windowsTitlebar);
    final model = discovery;
    final resume = resolveSeriesResume(summary);
    return StandaloneComicDetail(
      windowsChrome: windowsChrome,
      windowsTitlebar: windowsTitlebar,
      entry: entry,
      loadMetadata: loadMetadata,
      buildSeriesDetail: (context) =>
          _buildSeriesDetail(context, windowsTitlebar),
      covers: covers,
      coverRefresh: coverRefresh,
      onRead:
          onContinue ??
          () => resume == null ? onOpen(entry) : _openResume(resume),
      onShowChapters: _readingChaptersAction(summary),
      hasResume: onContinue != null || resume?.canContinue == true,
      readingActionLabel: resume?.actionLabel,
      additionalAction: model == null || _privateWorkspace
          ? null
          : SeriesOneClickEnrichButton(model: model, series: entry.series),
      wantToRead: wantToRead,
      onToggleWantToRead: onToggleWantToRead,
      onFileDetails: (context) => showBookMetadata(
        context,
        entry,
        openDocument: openMetadataDocument,
        loadMetadata: loadMetadata,
        loadFilePaths: loadFilePaths == null
            ? null
            : () => loadFilePaths!(entry),
        covers: covers,
        onEditEditorial: onEditEditorial == null
            ? null
            : () => onEditEditorial!(entry),
      ),
      onEdit: onEdit,
      onMatch: model == null || model.busy
          ? null
          : (context) => SeriesMetadataAction.match.run(
              context,
              model: model,
              seriesId: entry.series.id.value,
              title: entry.series.title,
            ),
      showMatch: model != null,
    );
  }

  VoidCallback? _readingChaptersAction(SeriesSummary? scope) {
    final showChapters = onShowReadingChapters;
    return scope != null &&
            showChapters != null &&
            scope.documents.any(supportsSeriesChapters)
        ? () => showChapters(null, scope)
        : null;
  }

  LibraryEntry? _standaloneEntry(BuildContext context) {
    // Scoped series summaries can contain only a subset of the real files.
    if (!CNTheme.usesDesktopControls(context) ||
        _privateWorkspace ||
        initialPage != SeriesWorkspacePage.reading ||
        seriesDocuments.length != 1 ||
        summary.publications.length != 1 ||
        summary.documents.length != 1) {
      return null;
    }
    final entry = summary.documents.single;
    final series = summary.series;
    final publication = entry.publication;
    final document = entry.document;
    final id = document.id;
    if (publication.type != PublicationType.volume ||
        volumeNumber(entry) != null ||
        document.isReflowableEpub ||
        document.format == DocumentFormat.mobi ||
        document.needsPreparation ||
        document.fingerprint?.isNotEmpty != true ||
        !storage.imported.contains(id) ||
        !storage.availableLocal.contains(id) ||
        storage.remote.contains(id) ||
        entry.isSyncedOnly ||
        fileAvailability(entry) != LibraryFileAvailability.readable) {
      return null;
    }
    if (publication.hasDisplayTitle ||
        publication.title.trim() != series.title.trim() ||
        publication.releaseDate != null ||
        series.coverUri != null ||
        publication.coverUri != null ||
        series.publicationStatus != PublicationStatus.unknown ||
        [
          series.sortTitle,
          series.originalTitle,
          series.author,
          series.description,
          entry.edition,
          entry.editionPublisher,
          publication.fullTitle,
        ].any((text) => text?.trim().isNotEmpty == true) ||
        discovery?.store.metadata(series.id.value) != null ||
        discovery?.wikipedia?.reference(series.id.value) != null ||
        hasEditedFileMetadata?.call(id) == true) {
      return null;
    }
    return entry;
  }

  Widget _buildSeriesDetail(
    BuildContext context,
    WindowsLibraryTitlebarMetrics? windowsTitlebar,
  ) {
    final cinematic = _cinematic;
    final readingSource = linkedReading?.summary ?? summary;
    final seriesSections = _byPublicationSection(readingSource.documents);
    final primarySection =
        PublicationSection.values
            .where(seriesSections.containsKey)
            .firstOrNull ??
        PublicationSection.main;
    final primaryDocuments = seriesSections[primarySection] ?? const [];
    final primarySummary = primarySeriesReadingScope(readingSource);
    final readingStatusEditions = cinematic
        ? const <SeriesResourceEdition>[]
        : SeriesResourceOverview(
            seriesDocuments,
            availableLocalDocuments: storage.availableLocal,
          ).primaryReadingEditions;
    final readingEditions = linkedReading != null
        ? const <SeriesReadingEdition>[]
        : seriesReadingEditions(
            seriesSections[PublicationSection.main] ?? const [],
          );
    final preferredReadingEdition =
        appPreferences.value.seriesReadingEditions[summary.series.id.value];
    final readingEdition = selectSeriesReadingEdition(
      readingEditions,
      preferredKey: preferredReadingEdition,
    );
    final readingSummary =
        ((cinematic || preferredReadingEdition != null)
            ? readingEdition?.summary
            : null) ??
        summarizeSeries(primaryDocuments).singleOrNull ??
        primarySummary;
    final resume = resolveSeriesResume(readingSummary);
    final linkedGroup = linkedReading?.group;
    final editionLabel =
        linkedGroup?.label ??
        (readingEdition?.isUnlabelled == false ? readingEdition?.label : null);
    final readingDocuments = readingSummary.documents
        .map((entry) => entry.document.id)
        .toSet();
    final readingPublications = readingSummary.documents
        .map((entry) => entry.publication.id)
        .toSet();
    final readingHiddenPublications = {
      for (final entry in summary.documents)
        if (!readingDocuments.contains(entry.document.id) &&
            readingPublications.contains(entry.publication.id))
          entry.publication.id,
    };
    final explicitCover = seriesCoverDocumentId(summary.series.coverUri);
    final readingArtworkSummary =
        explicitCover != null &&
            !readingSummary.documents.any(
              (entry) => entry.document.id.value == explicitCover,
            ) &&
            summary.documents.any(
              (entry) => entry.document.id.value == explicitCover,
            )
        ? summary
        : readingSummary;
    Size? workspaceViewport;
    late SeriesBackgroundPreviewBuilder Function(Size) buildBackgroundPreview;
    double desktopArtworkOpening(Size viewport) {
      if (!usesDesktopLibraryChrome(context) ||
          viewport.width < 760 ||
          viewport.height < 580) {
        return 0;
      }
      final artworkWidth =
          viewport.width - 2 * SeriesBackdrop.desktopArtworkInset;
      final artworkHeight = math.min(
        artworkWidth / 4.35,
        viewport.height * .46,
      );
      return artworkHeight - SeriesBackdrop.desktopArtworkTail;
    }

    final manageBackground = onManageSeriesBackground == null
        ? null
        : () {
            final viewport =
                workspaceViewport ?? context.size ?? MediaQuery.sizeOf(context);
            final opening = desktopArtworkOpening(viewport);
            onManageSeriesBackground!(
              buildBackgroundPreview(viewport),
              viewport,
              opening == 0
                  ? null
                  : Size(
                      viewport.width - 2 * SeriesBackdrop.desktopArtworkInset,
                      opening + SeriesBackdrop.desktopArtworkTail,
                    ),
            );
          };
    final coverCommands = [
      if (onChooseSeriesCover case final choose?)
        LibraryMenuCommand(tr('选择系列封面…'), CupertinoIcons.photo, choose),
      if (onCropSeriesCover case final crop?)
        LibraryMenuCommand(tr('裁剪系列封面…'), CupertinoIcons.crop, crop),
      if (onResetSeriesCover case final reset?)
        LibraryMenuCommand(
          tr('恢复自动封面'),
          CupertinoIcons.arrow_counterclockwise,
          reset,
        ),
      if (manageBackground case final manage? when !cinematic)
        LibraryMenuCommand(
          tr('作品背景…'),
          CupertinoIcons.photo_on_rectangle,
          manage,
        ),
    ];
    void showCoverActions() => showLibraryActionPanel(
      context,
      title: onManageSeriesBackground == null ? tr('系列封面') : tr('封面与背景'),
      commands: coverCommands,
    );

    final editCommand = LibraryMenuCommand(
      tr('编辑系列…'),
      CupertinoIcons.pencil,
      onEdit,
    );
    final mergeCommand = onMergeSeries == null
        ? null
        : LibraryMenuCommand(
            tr('合并系列…'),
            CupertinoIcons.arrow_merge,
            onMergeSeries,
          );
    final moveCommand = onMoveToPrivacySpace == null
        ? null
        : LibraryMenuCommand(
            tr('移入隐私空间…'),
            CupertinoIcons.lock,
            onMoveToPrivacySpace,
          );
    final sourceCommands = [
      if (discovery case final model?)
        for (final action in SeriesMetadataAction.available(
          model,
          summary.series.id.value,
        ))
          LibraryMenuCommand(
            action.labelFor(model, summary.series.id.value),
            switch (action) {
              SeriesMetadataAction.match ||
              SeriesMetadataAction.rematch => CupertinoIcons.search,
              SeriesMetadataAction.refresh => CupertinoIcons.arrow_clockwise,
              SeriesMetadataAction.restoreDescription =>
                CupertinoIcons.doc_text,
              SeriesMetadataAction.unlink => CupertinoIcons.xmark_circle,
            },
            model.busy
                ? null
                : () => action.run(
                    context,
                    model: model,
                    seriesId: summary.series.id.value,
                    title: summary.series.title,
                  ),
            destructive: action == SeriesMetadataAction.unlink,
          ),
    ];
    List<PopupMenuEntry<LibraryMenuCommand>> sourceMenuItems(
      BuildContext menuContext,
    ) => [for (final command in sourceCommands) command.item(menuContext)];

    List<PopupMenuEntry<LibraryMenuCommand>> workMenuItems(
      BuildContext menuContext,
    ) => [
      editCommand.item(menuContext),
      if (mergeCommand case final command?) command.item(menuContext),
      if (moveCommand case final command?) command.item(menuContext),
      if (manageBackground case final manage?)
        LibraryMenuCommand(
          tr('作品背景…'),
          CupertinoIcons.photo_on_rectangle,
          manage,
        ).item(menuContext),
      if (summary.documents.isEmpty && coverCommands.isNotEmpty)
        LibraryMenuCommand(
          tr('系列封面…'),
          CupertinoIcons.photo,
          showCoverActions,
        ).item(menuContext),
      if (discovery case final model? when summary.hasPublicationStatus) ...[
        LibraryMenuCommand(
          tr('出版参考…'),
          CupertinoIcons.book,
          () => showSeriesPublicationReferenceDialog(
            context,
            model: model,
            seriesId: summary.series.id.value,
          ),
        ).item(menuContext),
        if (sourceCommands.isNotEmpty) const PopupMenuDivider(),
      ],
      ...sourceMenuItems(menuContext),
    ];

    List<PopupMenuEntry<LibraryMenuCommand>> linkMenuItems(
      BuildContext menuContext,
    ) => [
      for (final command in seriesResourceLinkCommands(context, summary.series))
        command.item(menuContext),
    ];

    Future<void> showContextMenu(Offset position) async {
      final command = await showLibraryContextMenu(context, position, [
        ...workMenuItems(context),
        const PopupMenuDivider(),
        ...linkMenuItems(context),
      ]);
      if (context.mounted) command?.run?.call();
    }

    final compactToolbar = CNCompactWindowToolbar.usesCompactLayout(context);
    final mac = usesDesktopLibraryChrome(context);
    final iPad = CNTheme.usesTouchLayout(context);
    final androidTablet =
        iPad && Theme.of(context).platform == TargetPlatform.android;
    final iPadWorkspace = iPad && cinematic && !phone;
    final inlineWorkspaceActions = iPadWorkspace && !_privateWorkspace;
    final volumeCaptionLayout = appPreferences.value.seriesVolumeCaptionLayout;
    final adaptiveGalleryCaption =
        !iPad && volumeCaptionLayout == SeriesVolumeCaptionLayout.adaptive;
    final palette = CNPalette.of(context);
    final showLabels =
        MediaQuery.sizeOf(context).width >= 580 &&
        MediaQuery.textScalerOf(context).scale(12) <= 16;
    final buttonStyle = mac
        ? macLibraryIconStyle(context)
        : iPad
        ? seriesVolumeTouchStyle(context)
        : CNCompactWindowToolbar.buttonStyle(context);
    Widget actionMenu(
      String label,
      String symbol,
      IconData icon,
      PopupMenuItemBuilder<LibraryMenuCommand> items, {
      bool iconOnly = false,
    }) {
      final labeled = showLabels && !iconOnly && !phone;
      final glyph = CNSystemSymbol(
        symbol,
        fallback: icon,
        size: phone ? 23 : 20,
        color: phone ? palette.textPrimary : palette.textSecondary,
      );
      return CNPopupMenuButton<LibraryMenuCommand>(
        tooltip: label,
        icon: labeled ? null : glyph,
        style: buttonStyle,
        padding: EdgeInsets.zero,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        position: PopupMenuPosition.under,
        itemBuilder: items,
        onSelected: (command) => command.run?.call(),
        child: labeled
            ? Container(
                constraints: BoxConstraints(minHeight: iPad ? 44 : 30),
                padding: EdgeInsets.symmetric(horizontal: iPad ? 9 : 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    glyph,
                    Text(
                      label,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              )
            : null,
      );
    }

    const posterColumnPadding = EdgeInsetsDirectional.fromSTEB(20, 16, 16, 16);
    bool usesPortrait(SeriesBackgroundSelection? selection) =>
        mac &&
        !phone &&
        selection?.mode != SeriesBackgroundMode.image &&
        readingArtworkSummary.publications.isNotEmpty;

    double? desktopPosterWidth(
      Size viewport,
      SeriesBackgroundSelection? selection,
    ) => usesPortrait(selection) && viewport.width >= 980
        ? (viewport.width * .32).clamp(320.0, 456.0)
        : null;

    Widget? readingSynopsis({bool compactPreview = false}) {
      final description = summary.series.description?.trim() ?? '';
      if (description.isEmpty ||
          appPreferences.value.seriesDescriptionPosition ==
              SeriesInfoPosition.hidden) {
        return null;
      }
      return SeriesSynopsis(
        description: description,
        previewLines: compactPreview ? 2 : (phone ? 3 : 4),
        showTitle: false,
        compactPreview: compactPreview,
      );
    }

    Widget detailHeader(
      BuildContext context, {
      required bool cinematic,
      required bool compact,
      SeriesReadingLayout layout = SeriesReadingLayout.vertical,
      SeriesDetailHeaderSection section = SeriesDetailHeaderSection.all,
      bool includeSynopsis = true,
    }) {
      final horizontal = layout == SeriesReadingLayout.horizontal;
      final posterInformation =
          section == SeriesDetailHeaderSection.posterInformation;
      final headerSummary = cinematic ? readingSummary : primarySummary;
      final readingMetadata = cinematic
          ? _readingMetadata(
              context,
              readingSummary,
              primarySection,
              compact: horizontal || posterInformation,
              showResourceCounts: !horizontal,
            )
          : null;
      return SeriesDetailHeader(
        headlineSize: posterInformation
            ? 26
            : cinematic
            ? (compact
                  ? 28
                  : horizontal
                  ? 34
                  : 36)
            : null,
        metadataSummary: readingMetadata?.summary,
        showPublicationStatusInTitle: !cinematic,
        iconOnlySecondaryActions: cinematic,
        synopsis: includeSynopsis && cinematic && !phone
            ? readingSynopsis(compactPreview: horizontal || posterInformation)
            : null,
        synopsisTags: readingMetadata?.synopsisTags,
        readingEditionLabel: horizontal ? editionLabel : null,
        readingContext: cinematic && !posterInformation
            ? _lastRead(
                context,
                readingSummary,
                editionLabel: horizontal ? null : editionLabel,
              )
            : null,
        wantToRead: wantToRead,
        onToggleWantToRead: onToggleWantToRead,
        summary: headerSummary,
        onContinue: !cinematic && onContinue != null
            ? onContinue
            : resume == null
            ? null
            : () => _openResume(resume),
        readingTarget: resume?.entry,
        readingActionLabel: resume?.actionLabel,
        readingPositionLabel:
            resume?.nextVolumeLabel ??
            (resume?.canContinue == false ? tr('上次阅读已结束') : null),
        additionalAction: !cinematic && !_privateWorkspace && discovery != null
            ? SeriesOneClickEnrichButton(
                model: discovery!,
                series: headerSummary.series,
              )
            : null,
        onStart: readingSummary.publications.isEmpty
            ? null
            : () => onOpen(firstSeriesEntry(readingSummary)),
        fileAvailability: fileAvailability,
        discovery: discovery,
        onContextMenu: showContextMenu,
        buildShelfMenu: (compact) => _shelfMenu(context, compact: compact),
        layout: layout,
        section: section,
      );
    }

    Widget posterColumn(Widget controls, {bool cachedOnly = false}) =>
        SeriesPosterColumn(
          summary: readingArtworkSummary,
          controls: controls,
          covers: covers,
          coverRefresh: coverRefresh,
          cachedOnly: cachedOnly,
        );

    Widget posterInformation(
      BuildContext context, {
      bool includeSynopsis = true,
    }) => Padding(
      padding: EdgeInsetsDirectional.only(
        end: inlineWorkspaceActions ? 44 + CNSpace.xs : 0,
      ),
      child: detailHeader(
        context,
        cinematic: true,
        compact: false,
        section: SeriesDetailHeaderSection.posterInformation,
        includeSynopsis: includeSynopsis,
      ),
    );

    Widget portraitDock(
      BuildContext context,
      ValueChanged<SeriesWorkspacePage>? onSelected, {
      SeriesVolumeSelectionControls? selection,
    }) {
      final editions = {
        for (final entry in readingSummary.publications)
          entry.publication.id: entry,
      };
      final entries = [
        for (final entry in primarySummary.publications)
          editions[entry.publication.id] ?? entry,
      ];
      final current =
          resume?.entry ??
          (readingSummary.publications.isEmpty
              ? null
              : firstSeriesEntry(readingSummary));
      final page = current?.progress?.pageIndex;
      final pageCount = current?.document.pageCount ?? 0;
      final unit = current?.document.isReflowableEpub == true
          ? tr('节')
          : tr('页');
      final position =
          resume?.nextVolumeLabel ??
          (resume?.canContinue == false ? tr('上次阅读已结束') : null) ??
          (page != null && current != null
              ? '${volumeDisplayName(current)} · ${page + 1}${pageCount > 0 ? ' / $pageCount' : ' $unit'}'
              : pageCount > 0
              ? trf('未开始阅读 · 共 {count} {unit}', {
                  'count': pageCount,
                  'unit': unit,
                })
              : tr('未开始阅读'));
      final volumes = entries.where(
        (entry) => entry.publication.type == PublicationType.volume,
      );
      var totalPages = 0;
      var pagesRead = 0.0;
      for (final entry in entries) {
        final count = entry.document.pageCount;
        if (count <= 0) continue;
        totalPages += count;
        if (entry.isRead) {
          pagesRead += count;
        } else if (entry.isReading) {
          pagesRead += count * entry.progressFraction;
        }
      }
      final unread = entries.where((entry) => !entry.isRead).toList();
      final toggleSelection = selection?.onToggle;
      final selectingVolumes = selection?.active == true;
      final selectionBusy = selectingVolumes && toggleSelection == null;
      void markRead(List<LibraryEntry> entries) {
        if (onMarkVolumesRead case final mark?) {
          mark(entries);
        } else {
          for (final entry in entries) {
            if (!entry.isRead) onToggleRead(entry);
          }
        }
      }

      final artworkCommands = [
        ...coverCommands,
        if (manageBackground case final manage? when cinematic)
          LibraryMenuCommand(
            tr('作品背景…'),
            CupertinoIcons.photo_on_rectangle,
            manage,
          ),
      ];
      final unavailable =
          current != null &&
          fileAvailability(current) != LibraryFileAvailability.readable;
      final noteQuery = AnnotationQuery(
        documentIds: annotationDocumentIds,
        kinds: const [AnnotationKind.pageNote, AnnotationKind.region],
      );
      final notes = onSelected == null
          ? null
          : () => onSelected(SeriesWorkspacePage.activity);
      return ListenableBuilder(
        listenable: Listenable.merge([
          ?annotationChanges,
          if (annotationStore case final Listenable changes
              when !identical(changes, annotationChanges))
            changes,
        ]),
        builder: (context, _) => SeriesPortraitDock(
          primaryLabel: unavailable
              ? tr('暂不可读')
              : resume?.actionLabel ?? tr('开始阅读'),
          onPrimary: current == null
              ? null
              : () => resume == null ? onOpen(current) : _openResume(resume),
          primaryUnavailable: unavailable,
          wantToRead: wantToRead,
          onToggleWantToRead: onToggleWantToRead,
          inShelf: seriesShelves.isNotEmpty,
          buildShelves: _shelfItems,
          onNotes: notes,
          buildArtworkMenu: artworkCommands.isEmpty
              ? null
              : (context) => [
                  for (final command in artworkCommands)
                    PopupMenuItem(
                      value: command.run,
                      enabled: command.run != null,
                      child: Text(command.label),
                    ),
                ],
          selectingVolumes: selectingVolumes,
          buildReadingMenu: current == null && toggleSelection == null
              ? null
              : (context) => [
                  if (current != null) ...[
                    PopupMenuItem(
                      enabled: !selectionBusy,
                      value: () => onToggleRead(current),
                      child: Text(
                        current.isRead ? tr('标记本卷为未读') : tr('标记本卷为已读'),
                      ),
                    ),
                    PopupMenuItem(
                      enabled: !selectionBusy && unread.isNotEmpty,
                      value: () => markRead(unread),
                      child: Text(tr('标记全部为已读')),
                    ),
                  ],
                  if (toggleSelection != null || selectingVolumes) ...[
                    if (current != null) const PopupMenuDivider(),
                    PopupMenuItem(
                      enabled: toggleSelection != null,
                      value: toggleSelection,
                      child: Text(selectingVolumes ? tr('退出多选') : tr('多选卷册')),
                    ),
                  ],
                ],
          positionLabel: position,
          readingContext:
              _lastRead(context, readingSummary, editionLabel: editionLabel) ??
              const SizedBox.shrink(),
          progressFraction:
              resume?.state == SeriesResumeState.inProgress && pageCount > 0
              ? current?.progressFraction
              : null,
          overallProgress: totalPages == 0 ? 0 : pagesRead / totalPages,
          readVolumes: volumes.where((entry) => entry.isRead).length,
          totalVolumes: volumes.length,
          noteCount: annotationStore.count(noteQuery),
        ),
      );
    }

    Widget compactPortraitHeader(
      BuildContext context,
      double width, {
      bool cachedOnly = false,
    }) {
      final coverWidth = (width * .18).clamp(64.0, 126.0);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CNSpace.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CNSpace.md,
            children: [
              SeriesPortraitCover(
                summary: readingArtworkSummary,
                width: coverWidth,
                covers: covers,
                coverRefresh: coverRefresh,
                cachedOnly: cachedOnly,
              ),
              Expanded(
                child: posterInformation(context, includeSynopsis: false),
              ),
            ],
          ),
          ?readingSynopsis(compactPreview: true),
        ],
      );
    }

    Widget readingHero(
      BuildContext context,
      Size viewport, {
      required double opening,
      bool cachedOnly = false,
    }) {
      final layout = !phone && opening > 0
          ? SeriesReadingLayout.horizontal
          : SeriesReadingLayout.vertical;
      return SeriesCinematicHero(
        summary: readingArtworkSummary,
        covers: covers,
        coverRefresh: coverRefresh,
        header: detailHeader(
          context,
          cinematic: true,
          compact: viewport.width < 650,
          layout: layout,
        ),
        synopsis: phone ? readingSynopsis() : null,
        cachedOnly: cachedOnly,
        trailingInset: inlineWorkspaceActions ? 44 + CNSpace.xs : 0,
        layout: layout,
      );
    }

    double artworkOpening(
      Size viewport,
      SeriesBackgroundSelection? selection, {
      Uint8List? bytes,
    }) {
      if (selection?.mode != SeriesBackgroundMode.image ||
          (selection?.uri == null && bytes == null)) {
        return 0;
      }
      return phone
          ? math.min(132, math.min(viewport.width * .30, viewport.height * .24))
          : desktopArtworkOpening(viewport);
    }

    Widget readingPage(
      SeriesBackgroundSelection? selection,
      Widget child, {
      Uint8List? bytes,
      bool cachedOnly = false,
      bool posterLayout = false,
      bool portraitStyle = false,
      double opening = 0,
      ScrollController? scrollController,
    }) => SeriesReadingBackdrop(
      summary: readingArtworkSummary,
      covers: covers,
      coverRefresh: coverRefresh,
      backgroundSelection: selection,
      backgroundBytes: bytes,
      phone: phone,
      cachedOnly: cachedOnly,
      posterLayout: posterLayout,
      portraitStyle: portraitStyle,
      artworkOpening: opening,
      scrollController: scrollController,
      child: child,
    );

    buildBackgroundPreview = (viewport) => (previewContext, selection, bytes) {
      final opening = artworkOpening(viewport, selection, bytes: bytes);
      final portrait = usesPortrait(selection);
      final posterWidth = desktopPosterWidth(viewport, selection);
      return SizedBox.fromSize(
        size: viewport,
        child: readingPage(
          selection,
          posterWidth != null
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: posterWidth,
                      child: Padding(
                        padding: posterColumnPadding,
                        child: posterColumn(
                          portraitDock(previewContext, null),
                          cachedOnly: true,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          0,
                          16,
                          20,
                          0,
                        ),
                        child: posterInformation(previewContext),
                      ),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: portrait
                      ? SeriesWorkspaceLayout.pagePadding(viewport.width)
                      : EdgeInsets.only(top: opening),
                  child: portrait
                      ? compactPortraitHeader(
                          previewContext,
                          viewport.width,
                          cachedOnly: true,
                        )
                      : readingHero(
                          previewContext,
                          viewport,
                          opening: opening,
                          cachedOnly: true,
                        ),
                ),
          bytes: bytes,
          cachedOnly: true,
          posterLayout: posterWidth != null,
          portraitStyle: portrait,
          opening: opening,
        ),
      );
    };

    final actions = _privateWorkspace
        ? privateSeriesActions(
            context,
            onRemove: onRemoveFromPrivacySpace!,
            onLock: onLockPrivacySpace!,
          )
        : cinematic
        ? [
            actionMenu(
              tr('更多操作'),
              'ellipsis',
              CupertinoIcons.ellipsis,
              (menuContext) => [
                editCommand.item(menuContext),
                if (mergeCommand case final command?) command.item(menuContext),
                if (moveCommand case final command?) command.item(menuContext),
                if (manageBackground case final manage?)
                  LibraryMenuCommand(
                    tr('作品背景…'),
                    CupertinoIcons.photo_on_rectangle,
                    manage,
                  ).item(menuContext),
                ...linkMenuItems(menuContext),
                const PopupMenuDivider(),
                for (final layout in SeriesVolumeLayout.values)
                  if (layout.galleryCoverWidth != null)
                    CNCheckedMenuItem(
                      checked:
                          appPreferences.value.seriesCinematicVolumeLayout ==
                          layout,
                      value: LibraryMenuCommand(
                        layout.label,
                        CupertinoIcons.square_grid_2x2,
                        () => _saveDisplaySetting(
                          context,
                          () => appPreferences.setSeriesCinematicVolumeLayout(
                            layout,
                          ),
                        ),
                      ),
                      child: Text(layout.label),
                    ),
                if (!iPad) ...[
                  const PopupMenuDivider(),
                  for (final layout in SeriesVolumeCaptionLayout.values)
                    CNCheckedMenuItem(
                      checked: volumeCaptionLayout == layout,
                      value: LibraryMenuCommand(
                        layout.label,
                        CupertinoIcons.text_alignleft,
                        () => _saveDisplaySetting(
                          context,
                          () => appPreferences.setSeriesVolumeCaptionLayout(
                            layout,
                          ),
                        ),
                      ),
                      child: Text(layout.label),
                    ),
                ],
                const PopupMenuDivider(),
                LibraryMenuCommand(
                  tr('经典详情'),
                  CupertinoIcons.sidebar_left,
                  () => _saveDisplaySetting(
                    context,
                    () => appPreferences.setSeriesDetailStyle(
                      SeriesDetailStyle.classic,
                    ),
                  ),
                ).item(menuContext),
              ],
              iconOnly: true,
            ),
          ]
        : [
            actionMenu(
              tr('作品资料'),
              'info.circle',
              CupertinoIcons.info_circle,
              workMenuItems,
              iconOnly: true,
            ),
            actionMenu(
              tr('复制链接'),
              'link',
              CupertinoIcons.link,
              linkMenuItems,
              iconOnly: true,
            ),
          ];
    final workspaceMenu = inlineWorkspaceActions
        ? Material(
            color: palette.surfaceElevated,
            borderRadius: CNRadius.control,
            child: actions.single,
          )
        : null;
    Widget sectionVolumePage({
      required bool readingHome,
      required bool workspace,
      required Map<PublicationSection, List<LibraryEntry>> sections,
      required PublicationSection? section,
      required ValueChanged<PublicationSection> selectSection,
      ValueChanged<SeriesWorkspacePage>? onSelected,
    }) {
      final documents = [...?sections[section]]
        ..sort((a, b) => compareSeriesVolumes(sort, a, b));
      final showSections = sections.length > 1;
      final sectionSelector = showSections
          ? _publicationSectionSelector(
              context,
              sections: sections.keys,
              selected: section!,
              onSelected: selectSection,
            )
          : null;
      final showReadingEditions =
          readingHome &&
          (section == null || section == PublicationSection.main);
      final scopeKey = (
        readingHome ? linkedGroup ?? readingEdition?.key : editionFilter,
        section,
      );
      final chapterSummary = readingHome
          ? summarizeSeries(documents).singleOrNull
          : null;
      final preferences = appPreferences.value;
      final cinematic = readingHome;
      final volumeLimit = readingHome
          ? preferences.seriesReadingRailSize.volumeLimit(
              preferences.seriesVolumesPerPage,
            )
          : preferences.seriesVolumesPerPage;
      final groups = volumeLimit == null
          ? const <SeriesVolumeGroup>[]
          : groupSeriesVolumes(
              documents,
              byNumber: sort.byNumber,
              groupSize: volumeLimit,
            );
      final savedGroup = volumeGroupAnchor == null
          ? -1
          : groups.indexWhere(
              (group) => group.entries.any(
                (entry) => entry.document.id == volumeGroupAnchor,
              ),
            );
      final activeGroup = savedGroup < 0 ? 0 : savedGroup;
      final visibleDocuments = groups.isEmpty
          ? documents
          : groups[activeGroup].entries;
      final documentOrder = {
        for (final (index, entry) in visibleDocuments.indexed)
          entry.document.id: index,
      };
      return LayoutBuilder(
        builder: (context, constraints) {
          final fullWidthGallery =
              workspace &&
              preferences.seriesVolumeLayout.galleryCoverWidth != null;
          final fullWidthResources =
              fullWidthGallery ||
              (workspace &&
                  preferences.seriesVolumeLayout ==
                      SeriesVolumeLayout.adaptive);
          final width = cinematic || fullWidthResources
              ? constraints.maxWidth
              : math.min(
                  constraints.maxWidth,
                  workspace ? SeriesWorkspaceLayout.maxContentWidth : 960.0,
                );
          final readingViewport = constraints.biggest;
          final compact = width < 650;
          final railWidth = iPad
              ? (width * .21).clamp(124.0, 164.0)
              : (width * .25).clamp(152.0, 208.0);
          final railInset = iPad ? CNSpace.sm : CNSpace.md;
          final contentInset = workspace
              ? SeriesWorkspaceLayout.horizontalInset(width)
              : compact
              ? 16.0
              : (iPad ? 20.0 : 24.0);
          final description = summary.series.description?.trim() ?? '';
          final headerContent = detailHeader(
            context,
            cinematic: cinematic,
            compact: compact,
          );
          final header = SliverToBoxAdapter(child: headerContent);
          final editionChoices = SliverToBoxAdapter(
            child: SeriesEditionChoices(
              catalog: editionCatalog,
              selected: editionFilter,
              onChanged: onEditionFilterChanged,
            ),
          );
          final singleEdition = editionFilter.isExact
              ? editionFilter
              : editionCatalog.groups.singleOrNull;
          late final resources = SliverToBoxAdapter(
            key: const ValueKey('series-resource-overview-section'),
            child: SeriesResourceOverviewPanel(
              key: ValueKey(summary.series.id),
              scope: SeriesResourceEdition.fromEntries(
                storageScope == null && singleEdition?.isUntagged == false
                    ? singleEdition!.label
                    : null,
                filteredDocuments,
                storage.availableLocal,
              ),
              scopeLabel: editionFilter.isAll
                  ? singleEdition?.label ?? editionFilter.label
                  : editionFilter.label,
            ),
          );
          final synopsis = SliverToBoxAdapter(
            key: const ValueKey('series-description'),
            child: Padding(
              padding: EdgeInsets.only(
                top: iPad ? 12 : 16,
                bottom: iPad ? 4 : 8,
              ),
              child: SeriesSynopsis(description: description),
            ),
          );
          final coverRail = SeriesDetailCoverRail(
            onBrowseAuthor: onBrowseAuthor,
            summary: summary,
            compact: compact,
            showCover: !cinematic,
            showSources: !cinematic,
            readingEditions: readingStatusEditions,
            covers: covers,
            key: ValueKey(coverRefresh),
            discovery: discovery,
            appPreferences: appPreferences,
            relatedLinks: relatedLinks,
            activity: personalActivity,
            onManageCover: coverCommands.isEmpty ? null : showCoverActions,
          );
          final rail = SliverToBoxAdapter(
            child: compact
                ? coverRail
                : Padding(
                    padding: EdgeInsetsDirectional.only(end: railInset),
                    child: coverRail,
                  ),
          );
          Widget volumeSelection(
            Widget Function(BuildContext, SeriesVolumeSelectionControls)
            builder, {
            bool portraitBatch = false,
          }) => SeriesVolumeSelection(
            key: ValueKey((summary.series.id, scopeKey)),
            documents: documents,
            selectAllLabel: showSections
                ? tr('全选本栏')
                : editionFilter.isAll
                ? tr('全选')
                : tr('全选筛选结果'),
            onRename: onRenameVolumes,
            onCrop: onCropVolumes,
            onQueue: onQueueVolumes,
            onRemove: onRemoveVolumes,
            canQueue: canQueueVolume,
            canRemove: canRemoveVolume,
            onMarkRead: portraitBatch ? onMarkVolumesRead : null,
            onMarkUnread: onMarkVolumesUnread,
            onMove: onMoveVolumes,
            onDeleteLocal: onDeleteLocalVolumes,
            canDeleteLocal: canDeleteLocalVolume,
            builder: builder,
          );
          Widget volumeSlivers(
            BuildContext context,
            SeriesVolumeSelectionControls selection, {
            bool posterGrid = false,
            bool widePortrait = false,
            bool spreadFittingItems = false,
          }) {
            return SliverMainAxisGroup(
              slivers: [
                if (!workspace && !readingHome) editionChoices,
                SliverToBoxAdapter(
                  child: _volumeListHeading(
                    context,
                    groups,
                    activeGroup,
                    selection,
                    hasVolumes: documents.isNotEmpty,
                    readingHome: readingHome,
                    section: section,
                    showSections: showSections,
                    publicationSections: readingHome ? sectionSelector : null,
                    showReadingEditions: showReadingEditions,
                    readingEditions: readingEditions,
                    readingEdition: readingEdition,
                    preferredReadingEdition: preferredReadingEdition,
                    linkedGroup: linkedGroup,
                    onShowReadingDirectory: _readingChaptersAction(
                      chapterSummary,
                    ),
                    onManageResources: onSelected == null
                        ? null
                        : () => onSelected(SeriesWorkspacePage.resources),
                  ),
                ),
                if (!readingHome && sectionSelector != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(
                        top: CNSpace.xs,
                        bottom: CNSpace.md,
                      ),
                      child: sectionSelector,
                    ),
                  ),
                if (documents.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            readingHome || summary.documents.isEmpty
                                ? tr('这部作品暂无登记文件。')
                                : editionFilter.isInverted
                                ? tr('反选后暂无卷册。')
                                : editionFilter.tags.length > 1
                                ? tr('没有同时符合所选标签的卷册。')
                                : trf('「{label}」中暂无文件。', {
                                    'label': editionFilter.label,
                                  }),
                          ),
                          if (!readingHome && !editionFilter.isAll)
                            TextButton(
                              onPressed: () => onEditionFilterChanged(
                                const SeriesEditionFilter.all(),
                              ),
                              child: Text(tr('显示全部版本')),
                            ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      if (cinematic) {
                        final target = _volumeLayout(
                          readingHome,
                        ).galleryCoverWidth!;
                        final previewWidth = 104 + (target - 104) * .55;
                        final gap = posterGrid ? 15.0 : CNSpace.sm;
                        final extent = constraints.crossAxisExtent;
                        final scale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        final columns = posterGrid
                            ? ((extent + gap) /
                                      (112 * scale.clamp(1.0, 1.6) + gap))
                                  .floor()
                                  .clamp(1, widePortrait ? 6 : 5)
                            : 1;
                        final cardWidth = posterGrid
                            ? (extent - (columns - 1) * gap) / columns
                            : math.min(
                                extent,
                                iPad ? previewWidth * .9 : previewWidth,
                              );
                        final cardHeight =
                            cardWidth / CNLayout.posterAspectRatio +
                            (iPad
                                ? iPadGalleryCaptionHeight(context)
                                : adaptiveGalleryCaption
                                ? adaptiveCinematicGalleryCaptionHeight(
                                    context,
                                    posterGrid
                                        ? math.max(1, cardWidth - 12)
                                        : cardWidth,
                                    visibleDocuments.map(
                                      (entry) => volumeDisplayName(
                                        entry,
                                        includeVolumeTitle: true,
                                      ),
                                    ),
                                  )
                                : cinematicGalleryCaptionHeight(context));
                        Widget readingTile(BuildContext context, int index) =>
                            _volumeTile(
                              context,
                              visibleDocuments[index],
                              selection,
                              readingHome: readingHome,
                              readingSummary: chapterSummary,
                              adaptiveGalleryCaption: adaptiveGalleryCaption,
                              compactPortraitCard: posterGrid,
                              hasHiddenReadingVersions:
                                  readingHiddenPublications.contains(
                                    visibleDocuments[index].publication.id,
                                  ),
                            );
                        if (posterGrid) {
                          return SliverGrid.builder(
                            key: const ValueKey('series-reading-volume-grid'),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: gap,
                                  mainAxisSpacing: gap,
                                  mainAxisExtent: cardHeight,
                                ),
                            itemCount: visibleDocuments.length,
                            findChildIndexCallback: (key) =>
                                key is ValueKey<DocumentId>
                                ? documentOrder[key.value]
                                : null,
                            itemBuilder: readingTile,
                          );
                        }
                        return SliverToBoxAdapter(
                          child: SeriesVolumeRail(
                            key: ValueKey((
                              summary.series.id,
                              scopeKey,
                              visibleDocuments.first.document.id,
                            )),
                            itemCount: visibleDocuments.length,
                            spreadFittingItems: spreadFittingItems,
                            itemWidth: cardWidth,
                            itemHeight: cardHeight,
                            itemBuilder: readingTile,
                          ),
                        );
                      }
                      if (preferences.seriesVolumeLayout.galleryCoverWidth
                          case final target?) {
                        final gap = iPad ? 10.0 : 12.0;
                        final targetWidth = iPad ? target * .88 : target;
                        final extent = constraints.crossAxisExtent;
                        final maximumCoverWidth = targetWidth * 1.15;
                        final preferredColumns =
                            ((extent + gap) / (targetWidth + gap)).floor();
                        // Add a column when filling the row would stretch
                        // the selected cover size too far.
                        final minimumColumns = fullWidthGallery
                            ? ((extent + gap) / (maximumCoverWidth + gap))
                                  .ceil()
                            : 1;
                        final columns = math.max(
                          preferredColumns,
                          minimumColumns,
                        );
                        final availableWidth =
                            (extent - gap * (columns - 1)) / columns;
                        final width = math.min(
                          maximumCoverWidth,
                          availableWidth,
                        );
                        final posterHeight = width / CNLayout.posterAspectRatio;
                        final trailing =
                            extent - width * columns - gap * (columns - 1);
                        return SliverPadding(
                          padding: EdgeInsets.only(
                            right: math.max(0, trailing),
                          ),
                          sliver: SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: gap,
                                  mainAxisSpacing: gap,
                                  mainAxisExtent:
                                      posterHeight +
                                      (iPad
                                          ? iPadGalleryCaptionHeight(context)
                                          : volumeGalleryTagHeight(context)),
                                ),
                            itemCount: visibleDocuments.length,
                            findChildIndexCallback: (key) =>
                                key is ValueKey<DocumentId>
                                ? documentOrder[key.value]
                                : null,
                            itemBuilder: (context, index) => _volumeTile(
                              context,
                              visibleDocuments[index],
                              selection,
                              readingHome: readingHome,
                            ),
                          ),
                        );
                      }
                      const columnGap = 12.0;
                      final extent = constraints.crossAxisExtent;
                      final textScale = math.max(
                        1.0,
                        MediaQuery.textScalerOf(context).scale(14) / 14,
                      );
                      final fittingColumns =
                          ((extent + columnGap) / (320 * textScale + columnGap))
                              .floor();
                      // Keep two cards in smaller windows while allowing more
                      // room per card when adding a third or fourth column.
                      final columns =
                          preferences.seriesVolumeLayout ==
                              SeriesVolumeLayout.adaptive
                          ? math.min(
                              4,
                              math.max(
                                fittingColumns,
                                extent >= 510 * textScale ? 2 : 1,
                              ),
                            )
                          : 1;
                      final columnGaps = {
                        for (var column = 1; column < columns; column++)
                          2 * column - 1: const FixedColumnWidth(columnGap),
                      };
                      Widget tile(int index) => _volumeTile(
                        context,
                        visibleDocuments[index],
                        selection,
                        readingHome: readingHome,
                      );
                      return SliverList.builder(
                        itemCount:
                            (visibleDocuments.length + columns - 1) ~/ columns,
                        findChildIndexCallback: (key) {
                          final index = key is ValueKey<DocumentId>
                              ? documentOrder[key.value]
                              : null;
                          return index != null && index % columns == 0
                              ? index ~/ columns
                              : null;
                        },
                        itemBuilder: (context, row) {
                          final first = row * columns;
                          if (columns == 1) return tile(first);
                          return Table(
                            key: _VolumeRowKey(
                              visibleDocuments[first].document.id,
                            ),
                            columnWidths: columnGaps,
                            defaultVerticalAlignment:
                                TableCellVerticalAlignment.intrinsicHeight,
                            children: [
                              TableRow(
                                children: [
                                  for (
                                    var column = 0;
                                    column < columns;
                                    column++
                                  ) ...[
                                    if (column > 0) const SizedBox.shrink(),
                                    if (first + column <
                                        visibleDocuments.length)
                                      tile(first + column)
                                    else
                                      const SizedBox.shrink(),
                                  ],
                                ],
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
              ],
            );
          }

          Widget volumes({bool spreadFittingItems = false}) => volumeSelection(
            (context, selection) => volumeSlivers(
              context,
              selection,
              spreadFittingItems: spreadFittingItems,
            ),
          );
          if (workspace && !readingHome) {
            return _SeriesDetailScrollView(
              builder: (scrollController) => Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: CustomScrollView(
                    key: const PageStorageKey('series-resources-scroll'),
                    controller: scrollController,
                    slivers: [
                      SliverPadding(
                        padding: SeriesWorkspaceLayout.pagePadding(width),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  bottom: CNSpace.lg,
                                ),
                                child: SeriesWorkspaceHeading(
                                  title: tr('卷册与资源'),
                                  trailing: workspaceMenu,
                                ),
                              ),
                            ),
                            editionChoices,
                            resources,
                            volumes(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          if (cinematic) {
            return _SeriesDetailScrollView(
              builder: (scrollController) {
                final viewportSize = readingViewport;
                Widget backdrop(SeriesBackgroundSelection? selection) {
                  final opening = artworkOpening(viewportSize, selection);
                  final portrait = usesPortrait(selection);
                  final posterWidth = desktopPosterWidth(
                    viewportSize,
                    selection,
                  );
                  final activity = SliverToBoxAdapter(
                    child: _readingActivity(
                      context,
                      onSelected,
                      portrait: portrait,
                    ),
                  );
                  if (portrait) {
                    return volumeSelection((context, controls) {
                      final wide = posterWidth != null;
                      final scroll = CustomScrollView(
                        key: const PageStorageKey('series-reading-scroll'),
                        controller: scrollController,
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsetsDirectional.fromSTEB(
                              wide ? 0 : contentInset,
                              16,
                              wide ? 20 : contentInset,
                              24,
                            ),
                            sliver: SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (wide)
                                        posterInformation(context)
                                      else ...[
                                        compactPortraitHeader(context, width),
                                        const SizedBox(height: CNSpace.md),
                                        portraitDock(
                                          context,
                                          onSelected,
                                          selection: controls,
                                        ),
                                      ],
                                      const SizedBox(height: 20),
                                    ],
                                  ),
                                ),
                                volumeSlivers(
                                  context,
                                  controls,
                                  posterGrid: true,
                                  widePortrait: wide,
                                ),
                                activity,
                              ],
                            ),
                          ),
                        ],
                      );
                      final content = wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: posterWidth,
                                  child: Padding(
                                    padding: posterColumnPadding,
                                    child: posterColumn(
                                      portraitDock(
                                        context,
                                        onSelected,
                                        selection: controls,
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: ScrollConfiguration(
                                    behavior: ScrollConfiguration.of(
                                      context,
                                    ).copyWith(scrollbars: false),
                                    child: scroll,
                                  ),
                                ),
                              ],
                            )
                          : scroll;
                      return readingPage(
                        selection,
                        content,
                        posterLayout: wide,
                        portraitStyle: true,
                      );
                    }, portraitBatch: true);
                  }
                  final scroll = CustomScrollView(
                    key: const PageStorageKey('series-reading-scroll'),
                    controller: scrollController,
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: opening)),
                      SliverToBoxAdapter(
                        child: readingHero(
                          context,
                          viewportSize,
                          opening: opening,
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          contentInset,
                          8,
                          contentInset,
                          32,
                        ),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            volumes(spreadFittingItems: !phone && opening > 0),
                            activity,
                          ],
                        ),
                      ),
                    ],
                  );
                  final viewport = workspaceMenu == null
                      ? scroll
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            scroll,
                            PositionedDirectional(
                              top: CNSpace.lg,
                              end: contentInset,
                              child: workspaceMenu,
                            ),
                          ],
                        );
                  return readingPage(
                    selection,
                    viewport,
                    opening: opening,
                    scrollController: phone || opening > 0
                        ? scrollController
                        : null,
                  );
                }

                return background == null
                    ? backdrop(null)
                    : ValueListenableBuilder<SeriesBackgroundSelection>(
                        valueListenable: background!,
                        builder: (_, selection, _) => backdrop(selection),
                      );
              },
            );
          }
          return _SeriesDetailScrollView(
            builder: (scrollController) => Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: width,
                child: CustomScrollView(
                  controller: scrollController,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        contentInset,
                        mac && compactToolbar
                            ? CNSpace.xl
                            : MediaQuery.paddingOf(context).top,
                        contentInset,
                        32,
                      ),
                      sliver: compact
                          ? SliverMainAxisGroup(
                              slivers: [
                                header,
                                SliverPadding(
                                  padding: EdgeInsets.only(top: iPad ? 10 : 16),
                                  sliver: rail,
                                ),
                                if (description.isNotEmpty &&
                                    preferences.seriesDescriptionPosition ==
                                        SeriesInfoPosition.aboveVolumes)
                                  synopsis,
                                if (preferences
                                        .seriesResourceOverviewPosition ==
                                    SeriesInfoPosition.aboveVolumes)
                                  resources,
                                volumes(),
                                if (description.isNotEmpty &&
                                    preferences.seriesDescriptionPosition ==
                                        SeriesInfoPosition.belowVolumes)
                                  synopsis,
                                if (preferences
                                        .seriesResourceOverviewPosition ==
                                    SeriesInfoPosition.belowVolumes)
                                  resources,
                              ],
                            )
                          : SliverCrossAxisGroup(
                              slivers: [
                                SliverConstrainedCrossAxis(
                                  maxExtent: railWidth + railInset,
                                  sliver: rail,
                                ),
                                SliverCrossAxisExpanded(
                                  flex: 1,
                                  sliver: SliverPadding(
                                    padding: EdgeInsets.only(
                                      left: iPad ? 14 : 20,
                                    ),
                                    sliver: SliverMainAxisGroup(
                                      slivers: [
                                        header,
                                        if (description.isNotEmpty &&
                                            preferences
                                                    .seriesDescriptionPosition ==
                                                SeriesInfoPosition.aboveVolumes)
                                          synopsis,
                                        if (preferences
                                                .seriesResourceOverviewPosition ==
                                            SeriesInfoPosition.aboveVolumes)
                                          resources,
                                        volumes(),
                                        if (description.isNotEmpty &&
                                            preferences
                                                    .seriesDescriptionPosition ==
                                                SeriesInfoPosition.belowVolumes)
                                          synopsis,
                                        if (preferences
                                                .seriesResourceOverviewPosition ==
                                            SeriesInfoPosition.belowVolumes)
                                          resources,
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    Widget volumePage({
      required bool readingHome,
      required bool workspace,
      ValueChanged<SeriesWorkspacePage>? onSelected,
    }) {
      final sections = readingHome
          ? {
              ...seriesSections,
              if (readingSummary.documents.isNotEmpty)
                primarySection: readingSummary.documents,
            }
          : _byPublicationSection(filteredDocuments);
      final anchor = volumeGroupAnchor;
      final anchorEntry = anchor == null
          ? null
          : summary.documents
                .where((entry) => entry.document.id == anchor)
                .firstOrNull;
      final initial = anchorEntry == null
          ? null
          : PublicationSection.forType(anchorEntry.publication.type);
      return _SeriesPublicationScope(
        sections: sections.keys.toSet(),
        initial: sections.containsKey(initial) ? initial : null,
        builder: (section, selectSection) => sectionVolumePage(
          readingHome: readingHome,
          workspace: workspace,
          sections: sections,
          section: section,
          selectSection: (next) {
            if (next == section) return;
            final first = sections[next]!.reduce(
              (a, b) => compareSeriesVolumes(sort, a, b) <= 0 ? a : b,
            );
            selectSection(next);
            onVolumeGroupChanged(first.document.id);
          },
          onSelected: onSelected,
        ),
      );
    }

    return Scaffold(
      primary: !compactToolbar,
      extendBodyBehindAppBar:
          windowsTitlebar == null &&
          !cinematic &&
          !iPad &&
          (!mac || !compactToolbar),
      appBar: inlineWorkspaceActions || (cinematic && phone)
          ? null
          : phone
          ? _phoneToolbar(context, palette, actions)
          : iPadWorkspace
          ? AppBar(
              title: Text(tr('隐私空间')),
              actions: [
                ...actions,
                const SizedBox(width: CNSpace.xs),
              ],
            )
          : compactToolbar
          ? SeriesWindowToolbar(
              windowsChrome: windowsChrome,
              windowsTitlebar: windowsTitlebar,
              onBack: () => Navigator.maybePop(context),
              actions: windowsTitlebar == null && mac && !cinematic
                  ? [
                      CNMacControlGroup(
                        liveGlass: false,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: actions,
                        ),
                      ),
                    ]
                  : actions,
            )
          : CNGlassAppBar(
              leadingBackground: false,
              compact: true,
              splitSurface: true,
              child: AppBar(
                backgroundColor: Colors.transparent,
                actions: actions,
                title: Text(
                  tr('作品详情'),
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
              ),
            ),
      body: cinematic
          ? SafeArea(
              top: inlineWorkspaceActions || phone,
              bottom: phone || androidTablet,
              child: SeriesWorkspaceShell(
                key: ValueKey(summary.series.id),
                phoneTitle: phone ? summary.series.title : null,
                phoneTrailing: phone
                    ? CNGlassCapsule(
                        child: _privateWorkspace
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: actions,
                              )
                            : actions.single,
                      )
                    : null,
                phoneWideTrailing: _privateWorkspace,
                initialPage: initialPage,
                backButton: inlineWorkspaceActions
                    ? IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).backButtonTooltip,
                        onPressed: () => Navigator.maybePop(context),
                        style: seriesVolumeTouchStyle(context),
                        icon: const CNSystemSymbol(
                          'chevron.backward',
                          fallback: CupertinoIcons.chevron_back,
                          size: 20,
                        ),
                      )
                    : null,
                pageBuilder: (context, page, onSelected) => LayoutBuilder(
                  builder: (context, constraints) {
                    workspaceViewport = constraints.biggest;
                    return switch (page) {
                      SeriesWorkspacePage.reading => volumePage(
                        readingHome: true,
                        workspace: true,
                        onSelected: onSelected,
                      ),
                      SeriesWorkspacePage.resources => volumePage(
                        readingHome: false,
                        workspace: true,
                        onSelected: onSelected,
                      ),
                      SeriesWorkspacePage.metadata => SeriesWorkspaceMetadata(
                        summary: summary,
                        onEdit: onEdit,
                        covers: covers,
                        discovery: discovery,
                        appPreferences: appPreferences,
                        relatedLinks: relatedLinks,
                        onBrowseAuthor: onBrowseAuthor,
                        onManageCover: coverCommands.isEmpty
                            ? null
                            : showCoverActions,
                        onManageBackground: manageBackground,
                        headingTrailing: workspaceMenu,
                        sourceActions: sourceCommands.isEmpty
                            ? null
                            : actionMenu(
                                tr('资料来源'),
                                'globe',
                                CupertinoIcons.globe,
                                sourceMenuItems,
                              ),
                        coverRefresh: coverRefresh,
                      ),
                      SeriesWorkspacePage.activity => _SeriesDetailScrollView(
                        builder: (scrollController) => SingleChildScrollView(
                          key: const PageStorageKey('series-activity-scroll'),
                          controller: scrollController,
                          child: Align(
                            alignment: AlignmentDirectional.topStart,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: SeriesWorkspaceLayout.maxContentWidth,
                              ),
                              child: Padding(
                                padding: SeriesWorkspaceLayout.pagePadding(
                                  constraints.maxWidth,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SeriesWorkspaceHeading(
                                      title: tr('笔记与记录'),
                                      trailing: workspaceMenu,
                                    ),
                                    const SizedBox(height: CNSpace.lg),
                                    SeriesWorkspaceNotes(
                                      store: annotationStore,
                                      documentIds: annotationDocumentIds,
                                      changes: annotationChanges,
                                      onOpen: onOpenAnnotation,
                                    ),
                                    if (personalActivity != null) ...[
                                      const SizedBox(height: CNSpace.xl),
                                      Text(
                                        tr('阅读与感受'),
                                        style: CNTypography.headline.copyWith(
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                      personalActivity!,
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    };
                  },
                ),
              ),
            )
          : summary.documents.isEmpty
          ? SafeArea(
              bottom: androidTablet,
              child: fullSeries
                  ? CNEmptyState(
                      title: summary.series.title,
                      description: tr('这部作品暂无登记文件。'),
                      action: relatedLinks,
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            trf('「{scope}」中已没有这部作品的文件。', {
                              'scope': storageScope != null
                                  ? tr(storageScope!)
                                  : tr('当前书架'),
                            }),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(tr('返回书架')),
                          ),
                        ],
                      ),
                    ),
            )
          : SafeArea(
              top: false,
              left: false,
              right: false,
              bottom: androidTablet,
              child: volumePage(readingHome: false, workspace: false),
            ),
    );
  }

  PreferredSizeWidget _phoneToolbar(
    BuildContext context,
    CNPalette palette,
    List<Widget> actions,
  ) => PreferredSize(
    preferredSize: const Size.fromHeight(60),
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: palette.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Material(
        color: palette.canvas,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 60,
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                PositionedDirectional(
                  start: 16,
                  child: CNGlassCapsule(
                    child: IconButton(
                      tooltip: tr('返回'),
                      onPressed: () => Navigator.maybePop(context),
                      style: seriesVolumeTouchStyle(context),
                      icon: const CNSystemSymbol(
                        'chevron.left',
                        fallback: CupertinoIcons.chevron_left,
                        size: 22,
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  end: 16,
                  child: CNGlassCapsule(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 72,
                  end: 28 + actions.length * 44.0,
                  child: Semantics(
                    header: true,
                    child: Text(
                      tr('作品详情'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CNTypography.title.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _publicationSectionSelector(
    BuildContext context, {
    required Iterable<PublicationSection> sections,
    required PublicationSection selected,
    required ValueChanged<PublicationSection> onSelected,
  }) {
    final touch = CNTheme.usesTouchLayout(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      child: CNSegmentedButton<PublicationSection>(
        key: const ValueKey('series-publication-sections'),
        selected: {selected},
        showSelectedIcon: false,
        onSelectionChanged: (values) => onSelected(values.single),
        segments: [
          for (final section in PublicationSection.values)
            if (sections.contains(section))
              ButtonSegment(
                value: section,
                label: ConstrainedBox(
                  key: ValueKey('series-publication-section-${section.name}'),
                  constraints: BoxConstraints(
                    minWidth: touch ? 32 : 24,
                    minHeight: touch ? 34 : 22,
                  ),
                  child: Align(
                    alignment: Alignment.center,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(section.label, maxLines: 1),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _readingActivity(
    BuildContext context,
    ValueChanged<SeriesWorkspacePage>? onSelected, {
    bool portrait = false,
  }) {
    final notes = SeriesWorkspaceNotes(
      store: annotationStore,
      documentIds: annotationDocumentIds,
      changes: annotationChanges,
      onOpen: onOpenAnnotation,
      compact: true,
      onShowAll: onSelected == null
          ? null
          : () => onSelected(SeriesWorkspacePage.activity),
    );
    final activity = readingActivityBuilder;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: CNPalette.of(context).separator,
              width: portrait ? .5 : 1,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 18),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (activity == null) return notes;
              final overview = Builder(builder: activity);
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              return constraints.maxWidth >= (portrait ? 550 : 740) * scale
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 32,
                      children: [
                        Expanded(child: overview),
                        Expanded(child: notes),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 24,
                      children: [overview, notes],
                    );
            },
          ),
        ),
      ),
    );
  }

  ({Widget summary, Widget? synopsisTags}) _readingMetadata(
    BuildContext context,
    SeriesSummary readingSummary,
    PublicationSection section, {
    required bool compact,
    required bool showResourceCounts,
  }) {
    final preferences = appPreferences.value;
    final model = discovery;
    final metadata = model?.store.metadata(summary.series.id.value);
    final year = seriesPublicationDate(
      metadata?['releaseDate'],
      summary.publications,
    )?.year;
    final publicationCount = readingSummary.publicationCount;
    final publicationUnit = switch (section) {
      PublicationSection.main => tr('卷'),
      PublicationSection.special => tr('篇特辑'),
      PublicationSection.artbook => tr('本画集'),
      PublicationSection.reference => tr('项资料'),
    };
    final fileCount = readingSummary.documents.length;
    final localFileCount = readingSummary.documents
        .where((entry) => storage.availableLocal.contains(entry.document.id))
        .length;
    final facts = [
      if (year != null) trf('{year} 年', {'year': year}),
      if (publicationCount > 0)
        trf('馆藏 {count} {unit}', {
          'count': publicationCount,
          'unit': publicationUnit,
        }),
      if (showResourceCounts && fileCount != publicationCount)
        trf('{count} 个资源', {'count': fileCount}),
      if (showResourceCounts && localFileCount > 0)
        trf('{count} 个本机可读', {'count': localFileCount}),
    ];
    final palette = CNPalette.of(context);
    final credits = model != null
        ? SeriesMetadataPanel(
            model: model,
            seriesId: summary.series.id.value,
            title: summary.series.title,
            author: summary.series.author,
            onBrowseAuthor: onBrowseAuthor,
            appPreferences: appPreferences,
            summaryOnly: true,
          )
        : summary.series.author?.trim().isNotEmpty == true
        ? SeriesCredits(
            author: summary.series.author,
            onBrowseAuthor: onBrowseAuthor,
            bottomPadding: compact ? 0 : CNSpace.xxs,
          )
        : null;
    final factsRow = facts.isNotEmpty || summary.hasPublicationStatus
        ? Wrap(
            key: const ValueKey('series-reading-facts'),
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (summary.hasPublicationStatus)
                PublicationStatusBadge(
                  status: summary.series.publicationStatus,
                  key: const ValueKey('series-publication-status-label'),
                ),
              for (final fact in facts)
                Text(
                  fact,
                  style: CNTypography.bodySecondary.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
            ],
          )
        : null;
    final personal = switch (bangumiSubjectId(metadata)) {
      final int id => model?.bangumiAccount?.cachedCollection(id)?.tags,
      _ => null,
    };
    Iterable<String> normalizedTags(Iterable<String> values) =>
        values.map((value) => value.trim()).where((value) => value.isNotEmpty);
    final personalTags = normalizedTags(personal ?? const []);
    final tags = <String>{
      ...personalTags,
      if (preferences.communityTagVisibility.shows(
        hasPersonalTags: personalTags.isNotEmpty,
      ))
        if (metadata?['tags'] case final List values)
          ...normalizedTags(values.whereType<String>()),
    };
    final tagsRow = tags.isEmpty
        ? null
        : Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [for (final tag in tags.take(5)) CNBadge(label: tag)],
          );
    return (
      summary: compact
          ? Wrap(
              spacing: CNSpace.md,
              runSpacing: CNSpace.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [?credits, ?factsRow],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [?credits, ?factsRow, ?tagsRow],
            ),
      synopsisTags: compact ? tagsRow : null,
    );
  }

  Widget? _lastRead(
    BuildContext context,
    SeriesSummary readingSummary, {
    String? editionLabel,
  }) {
    final entry = readingSummary.lastRead;
    final date = entry?.progress?.updatedAt.toLocal();
    if (entry == null || date == null) return null;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );
    final editionSuffix = editionLabel == null ? '' : ' · $editionLabel';
    final color = CNPalette.of(context).textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(CupertinoIcons.clock, size: 13, color: color),
        Flexible(
          child: Text(
            '${date.month}/${date.day} $time$editionSuffix',
            semanticsLabel: trf('上次阅读 {month} 月 {day} 日 {time}{edition}', {
              'month': date.month,
              'day': date.day,
              'time': time,
              'edition': editionSuffix,
            }),
            style: CNTypography.caption.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  void _openResume(SeriesResume resume) {
    final open = resume.startsAtBeginning
        ? onOpenFromBeginning ?? onOpen
        : onOpen;
    open(resume.entry);
  }

  void _saveDisplaySetting(BuildContext context, VoidCallback save) {
    try {
      save();
    } catch (_) {
      cnShowNotice(
        context,
        CNNotice(title: tr('显示设置未能保存，请检查本机存储权限后重试。'), kind: CNNoticeKind.error),
        replaceCurrent: true,
      );
    }
  }

  Widget _volumeTile(
    BuildContext context,
    LibraryEntry entry,
    SeriesVolumeSelectionControls selection, {
    required bool readingHome,
    SeriesSummary? readingSummary,
    bool adaptiveGalleryCaption = false,
    bool hasHiddenReadingVersions = false,
    bool compactPortraitCard = false,
  }) {
    final layout = _volumeLayout(readingHome);
    final id = entry.document.id;
    final imported = storage.imported.contains(id);
    final downloaded = storage.downloaded.contains(id);
    final importCopy = storage.managedImports[id];
    final fileSelection = selection.forEntry(entry);
    final showUpload =
        imported &&
        storage.availableLocal.contains(id) &&
        !downloaded &&
        !entry.isSyncedOnly &&
        entry.baiduUpload == null &&
        !storage.remote.contains(id);
    final row = SeriesVolumeRow(
      layout: layout,
      showGalleryTitle: readingHome,
      adaptiveGalleryCaption: adaptiveGalleryCaption,
      compactPortraitCard: compactPortraitCard,
      highlightCover:
          readingHome && id == readingSummary?.lastRead?.document.id,
      readingStyle: appPreferences.value.volumeReadingStyle,
      hasHiddenPublicationVersions:
          hasHiddenReadingVersions ||
          hiddenVersionPublications.contains(entry.publication.id),
      onFolderSettings: onFolderSettingsVolume == null
          ? null
          : () => onFolderSettingsVolume!(entry),
      onRemark: onRemarkVolume == null ? null : () => onRemarkVolume!(entry),
      onDownload: downloadAction?.call(entry),
      onSendToKindle: onSendToKindle == null
          ? null
          : () => onSendToKindle!(entry),
      onReview: onReviewVolume == null ? null : () => onReviewVolume!(entry),
      onRenameVolume: onRenameVolume == null
          ? null
          : () => onRenameVolume!(entry),
      onEditEditorial: onEditEditorial == null
          ? null
          : () => onEditEditorial!(entry),
      loadFilePaths: loadFilePaths == null ? null : () => loadFilePaths!(entry),
      onCropCover: onCropBookCover == null
          ? null
          : () => onCropBookCover!(entry),
      onResetCover: onResetBookCover == null
          ? null
          : () => onResetBookCover!(entry),
      openMetadataDocument: openMetadataDocument,
      loadMetadata: loadMetadata,
      entry: entry,
      availability: fileAvailability(entry),
      covers: covers,
      coverRefresh: coverRefresh,
      offline: offline,
      downloadQueue: downloadQueue,
      onOpen: () => onOpen(entry),
      selected: fileSelection.selected,
      onToggleSelection: fileSelection.onToggle,
      onShowChapters: !supportsSeriesChapters(entry)
          ? null
          : readingHome
          ? onShowReadingChapters == null || readingSummary == null
                ? null
                : () => onShowReadingChapters!(entry, readingSummary)
          : onShowChapters == null
          ? null
          : () => onShowChapters!(entry),
      onBookShelves: () => onBookShelves(entry),
      onToggleRead: () => onToggleRead(entry),
      onEdition: () => onEdition(entry),
      onMove: onMove == null ? null : () => onMove!(entry),
      imported: imported,
      downloaded: downloaded,
      showUpload: showUpload,
      onUpload:
          showUpload &&
              importCopy != null &&
              onUpload != null &&
              canSyncReadingProgress((
                format: entry.document.format.name,
                fingerprint: entry.document.fingerprint ?? '',
                pageCount: entry.document.pageCount,
              ))
          ? () => onUpload!(entry, importCopy)
          : null,
      onRemoveLocal: imported && onRemoveLocal != null
          ? () => onRemoveLocal!(entry)
          : null,
      onRemoveDownload: onRemoveDownload == null
          ? null
          : () => onRemoveDownload!(entry),
      onPermanentlyDelete: onPermanentlyDelete == null
          ? null
          : () => onPermanentlyDelete!(entry),
      remoteRelocationAction: remoteRelocationAction,
    );
    if (layout.galleryCoverWidth != null) {
      return KeyedSubtree(key: ValueKey(id), child: row);
    }
    return Padding(
      key: ValueKey(id),
      padding: const EdgeInsets.only(bottom: 6),
      child: row,
    );
  }

  Widget _volumeListHeading(
    BuildContext context,
    List<SeriesVolumeGroup> groups,
    int activeGroup,
    SeriesVolumeSelectionControls selection, {
    required bool hasVolumes,
    required bool readingHome,
    required PublicationSection? section,
    required bool showSections,
    required bool showReadingEditions,
    Widget? publicationSections,
    List<SeriesReadingEdition> readingEditions = const [],
    SeriesReadingEdition? readingEdition,
    String? preferredReadingEdition,
    SeriesEditionFilter? linkedGroup,
    VoidCallback? onShowReadingDirectory,
    VoidCallback? onManageResources,
  }) {
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final touch = CNTheme.usesTouchLayout(context);
    void selectGroup(int index) =>
        onVolumeGroupChanged(groups[index].entries.first.document.id);
    Widget groupMenu() => SeriesVolumeMenuButton<int>(
      key: const ValueKey('series-group-menu'),
      tooltip: tr('选择卷册范围'),
      symbol: 'number.square',
      icon: CupertinoIcons.number_square,
      initialValue: activeGroup,
      onSelected: selectGroup,
      itemBuilder: (_) => [
        for (final (index, group) in groups.indexed)
          CNCheckedMenuItem(
            value: index,
            checked: index == activeGroup,
            child: Text(group.label),
          ),
      ],
    );
    final heading = Semantics(
      header: true,
      child: Text(
        !showSections && section != null && section != PublicationSection.main
            ? section.label
            : readingHome
            ? tr('卷册')
            : tr('卷册列表'),
        key: const ValueKey('series-volume-list-heading'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: CNTypography.title.copyWith(
          fontSize: readingHome ? 19 : 17,
          color: palette.textPrimary,
        ),
      ),
    );

    if (readingHome) {
      final preferences = appPreferences.value;
      final railControls = Wrap(
        spacing: CNSpace.xs,
        runSpacing: CNSpace.xxs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          heading,
          if (selection.active) ?selection.toggleButton,
          ?publicationSections,
          if (linkedGroup != null)
            SeriesVolumeMenuButton<SeriesEditionFilter>(
              key: const ValueKey('series-reading-edition-menu'),
              tooltip: tr('切换阅读版本'),
              symbol: 'doc.on.doc',
              icon: CupertinoIcons.doc_on_doc,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: const SeriesEditionFilter.all(),
                  child: Text(
                    storageScope == '画集' ||
                            storageScope ==
                                '轻小说' // l10n-ignore
                        ? tr('恢复阅读首页原设置')
                        : tr('自动选择（优先台版）'),
                  ),
                ),
                const PopupMenuDivider(),
                for (final group in editionCatalog.groups)
                  CNCheckedMenuItem(
                    value: group,
                    checked: group == linkedGroup,
                    child: Text(
                      trf('{label} · {count} 个文件', {
                        'label': group.label,
                        'count': editionCatalog.counts[group],
                      }),
                    ),
                  ),
              ],
              onSelected: (group) => group.isAll
                  ? _saveDisplaySetting(context, onResetReadingEdition)
                  : onEditionFilterChanged(group),
            )
          else if (showReadingEditions && readingEditions.isNotEmpty)
            SeriesReadingEditionMenu(
              editions: readingEditions,
              selected: readingEdition,
              preferredKey: preferredReadingEdition,
              onChanged: (key) => _saveDisplaySetting(
                context,
                () => appPreferences.setSeriesReadingEdition(
                  summary.series.id.value,
                  key,
                ),
              ),
            ),
          if (hasVolumes)
            SeriesReadingRailMenu(
              key: const ValueKey('series-reading-rail-menu'),
              size: preferences.seriesReadingRailSize,
              groups: groups,
              activeGroup: activeGroup,
              onSizeSelected: (size) => _saveDisplaySetting(
                context,
                () => appPreferences.setSeriesReadingRailSize(size),
              ),
              onGroupSelected: selectGroup,
            ),
          if (onShowReadingDirectory != null)
            SeriesChaptersButton(
              onPressed: onShowReadingDirectory,
              showLabel: true,
            ),
        ],
      );
      final resourcesButton = onManageResources == null
          ? null
          : IconButton(
              key: const ValueKey('series-reading-all-volumes'),
              tooltip: tr('全部卷册'),
              onPressed: onManageResources,
              style: mac
                  ? macLibraryIconStyle(context, size: const Size.square(28))
                  : touch
                  ? seriesVolumeTouchStyle(context)
                  : CNCompactWindowToolbar.buttonStyle(context),
              icon: CNSystemSymbol(
                'square.grid.2x2',
                fallback: CupertinoIcons.square_grid_2x2,
                size: 16,
                color: palette.textSecondary,
              ),
            );
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (resourcesButton == null)
              railControls
            else
              LayoutBuilder(
                builder: (context, constraints) =>
                    constraints.maxWidth <
                        MediaQuery.textScalerOf(context).scale(170)
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [railControls, resourcesButton],
                      )
                    : Row(
                        crossAxisAlignment: touch
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Expanded(child: railControls),
                          resourcesButton,
                        ],
                      ),
              ),
            if (linkedGroup != null
                ? linkedReading!.fallback
                : showReadingEditions &&
                      preferredReadingEdition != null &&
                      readingEdition?.key != preferredReadingEdition)
              Text(
                trf('原选版本当前不可用，暂显示{label}。', {
                  'label':
                      linkedGroup?.label ?? readingEdition?.label ?? tr('可用版本'),
                }),
                key: const ValueKey('series-reading-edition-fallback'),
                style: CNTypography.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ?selection.actionBar,
          ],
        ),
      );
    }

    final preferences = appPreferences.value;
    final currentLayout = preferences.seriesVolumeLayout;
    final gallery = currentLayout.galleryCoverWidth != null;
    final editionOptions = editionCatalog.tagOptions(editionFilter);
    final VoidCallback? showChapters;
    if (showSections && section != null && onShowReadingChapters != null) {
      final sectionEntries = groups.expand((group) => group.entries);
      showChapters = sectionEntries.any(supportsSeriesChapters)
          ? () => onShowReadingChapters!(
              null,
              summarizeSeries(sectionEntries).single,
            )
          : null;
    } else {
      showChapters = onShowChapters == null
          ? null
          : () => onShowChapters!(null);
    }
    final editorial = EditorialAccessScope.maybeOf(context);
    final metadataEntries = editionFilter.isAll
        ? linkedReading?.summary.documents ?? filteredDocuments
        : filteredDocuments;
    final editionEntries = editorial?.supported != true
        ? const <LibraryEntry>[]
        : selectSeriesReadingEdition(
                seriesReadingEditions(
                  metadataEntries.where(
                    (entry) => section == null || section.includes(entry),
                  ),
                ),
                preferredKey: appPreferences
                    .value
                    .seriesReadingEditions[summary.series.id.value],
              )?.documents ??
              const <LibraryEntry>[];
    final isReadOnlyCloudSeries =
        editorial != null &&
        summary.documents.isNotEmpty &&
        summary.documents.every(
          (entry) => editorial.isReadOnlyMetadata(entry.document.id),
        );
    final metadataCommand =
        editorial != null &&
            editorial.supported &&
            !isReadOnlyCloudSeries &&
            summary.documents.isNotEmpty
        ? LibraryMenuCommand(tr('卷册资料…'), CupertinoIcons.doc_text, () {
            if (context.mounted) {
              unawaited(
                editorial.openSeries(
                  context,
                  summary.series.id,
                  editionEntries: editionEntries,
                ),
              );
            }
          })
        : null;
    final batchCommands = [
      if (editorial?.supported == true &&
          !isReadOnlyCloudSeries &&
          editionEntries.isNotEmpty)
        LibraryMenuCommand(
          tr('批量补全卷册资料…'),
          CupertinoIcons.doc_on_doc,
          () =>
              unawaited(editorial!.openBatchMetadata(context, editionEntries)),
        ),
      if (onBatchEdition case final batch?)
        LibraryMenuCommand(
          tr('批量设置版本…'),
          CupertinoIcons.doc_on_doc,
          () => batch({
            if (groups.isNotEmpty && (groups.length > 1 || showSections))
              for (final entry in groups[activeGroup].entries)
                entry.document.id,
          }),
        ),
      if (onFillDirectoryEditions != null)
        LibraryMenuCommand(
          fillingDirectoryEditions ? tr('正在识别目录版别…') : tr('从目录补齐全系列版别'),
          CupertinoIcons.folder,
          fillingDirectoryEditions ? null : onFillDirectoryEditions,
        ),
      if (onFillMangaTag != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          fillingMangaTag
              ? tr('正在读取全系列 MangaTag 侧车…')
              : tr('从 MangaTag 补齐全系列资料'),
          CupertinoIcons.doc_text,
          fillingMangaTag ? null : onFillMangaTag,
        ),
      if (onRepairCovers != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          repairingCovers ? tr('正在补齐全系列卷册封面…') : tr('补齐全系列卷册封面'),
          CupertinoIcons.arrow_clockwise,
          repairingCovers ? null : onRepairCovers,
        ),
    ];
    final hasManagement = metadataCommand != null || batchCommands.isNotEmpty;

    Widget batchTool() => SeriesVolumeMenuButton<LibraryMenuCommand>(
      key: const ValueKey('series-volume-batch-tools'),
      tooltip: tr('卷册管理'),
      symbol: 'wrench.and.screwdriver',
      icon: CupertinoIcons.wrench,
      itemBuilder: (context) => [
        if (metadataCommand != null) metadataCommand.item(context),
        if (metadataCommand != null && batchCommands.isNotEmpty)
          const PopupMenuDivider(),
        for (final command in batchCommands) command.item(context),
      ],
      onSelected: (command) => command.run?.call(),
    );

    Widget controls({required bool compact, required bool includeBatch}) {
      final gap = compact ? 1.0 : 4.0;
      final displayControls = [
        ?selection.toggleButton,
        if (includeBatch && hasManagement) batchTool(),
        IconButton(
          key: const ValueKey('series-volume-view-toggle'),
          tooltip: gallery ? tr('切换到卷册列表') : tr('切换到卷册画廊'),
          style: mac
              ? macLibraryIconStyle(context, size: const Size.square(32))
              : touch
              ? seriesVolumeTouchStyle(context)
              : CNCompactWindowToolbar.buttonStyle(context),
          onPressed: () => _saveDisplaySetting(
            context,
            appPreferences.toggleSeriesVolumeView,
          ),
          icon: CNSystemSymbol(
            gallery ? 'list.bullet' : 'square.grid.2x2',
            fallback: gallery
                ? CupertinoIcons.list_bullet
                : CupertinoIcons.square_grid_2x2,
            size: 20,
          ),
        ),
        SeriesVolumeMenuButton<Object>(
          key: const ValueKey('series-display-settings'),
          tooltip: tr('卷册显示设置'),
          symbol: 'slider.horizontal.3',
          icon: CupertinoIcons.slider_horizontal_3,
          onSelected: (value) => _saveDisplaySetting(context, () {
            if (value is SeriesVolumeLayout) {
              appPreferences.setSeriesVolumeLayout(value);
            } else if (value is SeriesDetailStyle) {
              appPreferences.setSeriesDetailStyle(value);
            } else if (value is int) {
              if (groups.isNotEmpty) {
                onVolumeGroupChanged(
                  groups[activeGroup].entries.first.document.id,
                );
              }
              appPreferences.setSeriesVolumesPerPage(value);
            }
          }),
          itemBuilder: (_) => [
            for (final style in SeriesDetailStyle.values)
              CNCheckedMenuItem(
                value: style,
                checked: preferences.seriesDetailStyle == style,
                child: Text(style.label),
              ),
            const PopupMenuDivider(),
            for (final layout in SeriesVolumeLayout.values)
              if ((layout.galleryCoverWidth != null) == gallery)
                CNCheckedMenuItem(
                  value: layout,
                  checked: currentLayout == layout,
                  child: Text(layout.label),
                ),
            const PopupMenuDivider(),
            for (final size in AppPreferences.seriesPageSizes)
              CNCheckedMenuItem(
                value: size,
                checked: preferences.seriesVolumesPerPage == size,
                child: Text(trf('每页 {count} 卷', {'count': size})),
              ),
          ],
        ),
      ];
      final pagingControls = [
        SeriesEditionFilterMenu(
          options: editionOptions,
          selected: editionFilter,
          onChanged: onEditionFilterChanged,
        ),
        if (groups.length > 1) ...[
          groupMenu(),
          IconButton(
            tooltip: tr('上一组卷册'),
            padding: EdgeInsets.zero,
            visualDensity: touch
                ? VisualDensity.standard
                : VisualDensity.compact,
            constraints: touch
                ? const BoxConstraints.tightFor(width: 44, height: 44)
                : const BoxConstraints.tightFor(width: 28, height: 32),
            style: mac
                ? macLibraryIconStyle(context, size: const Size(28, 32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    hoverColor: palette.hover,
                  ),
            onPressed: activeGroup > 0
                ? () => selectGroup(activeGroup - 1)
                : null,
            icon: const CNSystemSymbol(
              'chevron.left',
              fallback: CupertinoIcons.chevron_left,
              size: 19,
            ),
          ),
          IconButton(
            tooltip: tr('下一组卷册'),
            padding: EdgeInsets.zero,
            visualDensity: touch
                ? VisualDensity.standard
                : VisualDensity.compact,
            constraints: touch
                ? const BoxConstraints.tightFor(width: 44, height: 44)
                : const BoxConstraints.tightFor(width: 28, height: 32),
            style: mac
                ? macLibraryIconStyle(context, size: const Size(28, 32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    hoverColor: palette.hover,
                  ),
            onPressed: activeGroup < groups.length - 1
                ? () => selectGroup(activeGroup + 1)
                : null,
            icon: const CNSystemSymbol(
              'chevron.right',
              fallback: CupertinoIcons.chevron_right,
              size: 19,
            ),
          ),
        ],
      ];
      final actions = _privateWorkspace && showChapters == null
          ? null
          : SeriesVolumeActions<SeriesVolumeSort>(
              key: const ValueKey('series-volume-actions'),
              onSort: _privateWorkspace ? null : onSort,
              onShowChapters: showChapters,
              sortItems: (_) => [
                for (final value in SeriesVolumeSort.values)
                  CNCheckedMenuItem(
                    value: value,
                    checked: value == sort,
                    child: Text(value.label),
                  ),
              ],
            );
      final tools = Wrap(
        key: const ValueKey('series-volume-tools'),
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: mac ? CNSpace.sm : gap,
        runSpacing: mac ? 4 : gap,
        children: [
          if (mac) ...[
            for (final (index, items) in [
              if (actions != null) [actions],
              pagingControls,
              displayControls,
            ].indexed) ...[
              if (index > 0)
                Container(
                  width: 1,
                  height: 16,
                  color: palette.separator.withValues(alpha: .55),
                ),
              Row(mainAxisSize: MainAxisSize.min, children: items),
            ],
          ] else ...[
            ?actions,
            ...pagingControls,
            ...displayControls,
          ],
        ],
      );
      return mac ? CNMacControlGroup(radius: 13, child: tools) : tools;
    }

    final filterActionStyle = TextButton.styleFrom(
      minimumSize: Size(0, touch ? 44 : 26),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: CNTheme.withSystemFont(const TextStyle(fontSize: 11)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: CNSpace.md, bottom: CNSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (storageScope != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                trf('仅显示「{scope}」中的文件', {'scope': tr(storageScope!)}),
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 560;
              final batchInToolbar = constraints.maxWidth >= 400;
              final controlRow = controls(
                compact: compact,
                includeBatch: batchInToolbar,
              );
              const key = ValueKey('series-volume-toolbar');
              final toolbar = (mac || touch) && constraints.maxWidth < 360
                  ? Column(
                      key: key,
                      spacing: 6,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [heading, controlRow],
                    )
                  : Row(
                      key: key,
                      children: [
                        Expanded(child: heading),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(0, constraints.maxWidth - 52),
                          ),
                          child: controlRow,
                        ),
                      ],
                    );
              if (batchInToolbar || !hasManagement) {
                return toolbar;
              }
              return Column(
                children: [
                  toolbar,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: batchTool(),
                  ),
                ],
              );
            },
          ),
          if (!editionFilter.isAll && !editionFilter.isExact)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (editionFilter.isInverted)
                    Text(
                      tr('排除'),
                      style: CNTypography.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  if (editionFilter.isUntagged)
                    EditionTag(label: tr('未标注'))
                  else
                    for (final label in editionFilter.tags)
                      EditionTag(label: label),
                  TextButton(
                    key: const ValueKey('series-edition-invert'),
                    onPressed: () =>
                        onEditionFilterChanged(editionFilter.inverted()),
                    style: filterActionStyle,
                    child: Text(
                      editionFilter.isInverted ? tr('取消反选') : tr('反选版本'),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        onEditionFilterChanged(const SeriesEditionFilter.all()),
                    style: filterActionStyle,
                    child: Text(tr('清除筛选')),
                  ),
                ],
              ),
            ),
          ?selection.actionBar,
        ],
      ),
    );
  }

  Widget _shelfMenu(BuildContext context, {required bool compact}) {
    final palette = CNPalette.of(context);
    final inShelf = seriesShelves.isNotEmpty;
    return CNPopupMenuButton<VoidCallback>(
      position: PopupMenuPosition.under,
      tooltip: inShelf ? tr('已收藏到书架（点击管理）') : tr('收藏到书架'),
      icon: CNSystemSymbol(
        inShelf ? 'books.vertical.fill' : 'books.vertical',
        fallback: inShelf
            ? CupertinoIcons.collections_solid
            : CupertinoIcons.collections,
        size: 18,
        color: inShelf ? palette.accent : palette.textSecondary,
      ),
      style: SeriesDetailHeader.secondaryIconActionStyle(
        context,
        active: inShelf,
      ),
      borderRadius: CNRadius.pill,
      onSelected: (action) => action(),
      itemBuilder: _shelfItems,
    );
  }

  List<PopupMenuEntry<VoidCallback>> _shelfItems(BuildContext context) => [
    for (final shelf in shelves)
      CNCheckedMenuItem(
        value: () => onToggleShelf(shelf.id),
        checked: seriesShelves.contains(shelf.id),
        child: Text(shelf.title, overflow: TextOverflow.ellipsis),
      ),
    if (shelves.isNotEmpty) const PopupMenuDivider(height: 8),
    PopupMenuItem(
      value: onCreateShelf,
      height: CNTheme.usesTouchLayout(context) ? 44 : 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          const SizedBox(width: 22, child: Icon(CupertinoIcons.plus, size: 15)),
          Text(tr('新建书架…')),
        ],
      ),
    ),
  ];
}

Map<PublicationSection, List<LibraryEntry>> _byPublicationSection(
  Iterable<LibraryEntry> entries,
) {
  final sections = <PublicationSection, List<LibraryEntry>>{};
  for (final entry in entries) {
    final section = PublicationSection.forType(entry.publication.type);
    sections.putIfAbsent(section, () => []).add(entry);
  }
  return sections;
}

class _SeriesPublicationScope extends StatefulWidget {
  const _SeriesPublicationScope({
    required this.sections,
    required this.initial,
    required this.builder,
  });

  final Set<PublicationSection> sections;
  final PublicationSection? initial;
  final Widget Function(PublicationSection?, ValueChanged<PublicationSection>)
  builder;

  @override
  State<_SeriesPublicationScope> createState() =>
      _SeriesPublicationScopeState();
}

class _SeriesPublicationScopeState extends State<_SeriesPublicationScope> {
  late PublicationSection? _selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    final current = sections.contains(_selected)
        ? _selected
        : widget.initial ??
              PublicationSection.values.where(sections.contains).firstOrNull;
    return widget.builder(current, (next) => setState(() => _selected = next));
  }
}

class _SeriesDetailScrollView extends StatefulWidget {
  const _SeriesDetailScrollView({required this.builder});

  final Widget Function(ScrollController controller) builder;

  @override
  State<_SeriesDetailScrollView> createState() =>
      _SeriesDetailScrollViewState();
}

class _SeriesDetailScrollViewState extends State<_SeriesDetailScrollView> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final touch = CNTheme.usesTouchLayout(context);
    return RawScrollbar(
      key: const ValueKey('series-detail-scrollbar'),
      controller: _controller,
      thumbVisibility: !touch,
      interactive: true,
      scrollbarOrientation: ScrollbarOrientation.right,
      crossAxisMargin: 0,
      mainAxisMargin: 4,
      thickness: touch ? 4 : 6,
      radius: Radius.circular(touch ? 2 : 3),
      child: widget.builder(_controller),
    );
  }
}

class _VolumeRowKey extends ValueKey<DocumentId> {
  const _VolumeRowKey(super.value);
}
