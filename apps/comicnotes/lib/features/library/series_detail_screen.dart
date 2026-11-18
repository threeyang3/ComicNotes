part of 'library_screen.dart';

class _SeriesDetailScreen extends StatelessWidget {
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
  final Future<List<BookFilePath>> Function(LibraryEntry)? loadFilePaths;
  const _SeriesDetailScreen({
    this.onBrowseAuthor,
    required this.openMetadataDocument,
    required this.loadMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onRenameVolumes,
    this.onEditEditorial,
    this.onCropVolumes,
    this.onShowChapters,
    this.wantToRead = false,
    this.onToggleWantToRead,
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
    required this.filteredDocuments,
    required this.resourceOverview,
    required this.fileAvailability,
    required this.sort,
    required this.onSort,
    required this.volumeGroupAnchor,
    required this.onVolumeGroupChanged,
    required this.editionFilter,
    required this.onEditionFilterChanged,
    required this.hiddenVersionPublications,
    required this.onOpen,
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
    required this.onEdition,
    this.onBatchEdition,
    required this.onBookShelves,
    required this.onToggleRead,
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
    this.canQueueVolume,
    this.canRemoveVolume,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
  });

  final ValueChanged<String>? onBrowseAuthor;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final SeriesSummary summary;
  final List<LibraryEntry> filteredDocuments;
  final SeriesResourceOverview resourceOverview;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final _VolumeSort sort;
  final ValueChanged<_VolumeSort> onSort;
  final DocumentId? volumeGroupAnchor;
  final ValueChanged<DocumentId> onVolumeGroupChanged;
  final SeriesEditionFilter editionFilter;
  final ValueChanged<SeriesEditionFilter> onEditionFilterChanged;
  final Set<PublicationId> hiddenVersionPublications;
  final VoidCallback onEdit;
  final VoidCallback? onChooseSeriesCover,
      onCropSeriesCover,
      onResetSeriesCover;
  final ValueChanged<LibraryEntry>? onCropBookCover, onResetBookCover;
  final ValueListenable<SeriesBackgroundSelection>? background;
  final ValueChanged<SeriesBackgroundPreviewBuilder>? onManageSeriesBackground;
  final ValueChanged<LibraryEntry>? onRenameVolume;
  final ValueChanged<LibraryEntry>? onEditEditorial;
  final Future<bool> Function(List<LibraryEntry>)? onRenameVolumes,
      onCropVolumes;
  final ValueChanged<LibraryEntry>? onSendToKindle, onReviewVolume;
  final VoidCallback? Function(LibraryEntry)? downloadAction;
  final ValueChanged<LibraryEntry>? onRemarkVolume;
  final ValueChanged<LibraryEntry>? onFolderSettingsVolume;
  final ValueChanged<LibraryEntry> onMove;
  final ValueChanged<LibraryEntry> onEdition;
  final ValueChanged<Set<DocumentId>>? onBatchEdition;
  final ValueChanged<LibraryEntry> onBookShelves;
  final ValueChanged<LibraryEntry> onToggleRead;
  final ValueChanged<LibraryEntry> onOpen;
  final ValueChanged<LibraryEntry?>? onShowChapters;
  final VoidCallback? onContinue;
  final List<Shelf> shelves;
  final List<ShelfId> seriesShelves;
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
      onRemoveVolumes;
  final bool Function(LibraryEntry)? canQueueVolume, canRemoveVolume;
  final ValueChanged<LibraryEntry>? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;

  bool get _cinematic =>
      appPreferences.value.seriesDetailStyle == SeriesDetailStyle.cinematic;

  SeriesVolumeLayout _volumeLayout(bool readingHome) {
    return readingHome
        ? appPreferences.value.seriesCinematicVolumeLayout
        : appPreferences.value.seriesVolumeLayout;
  }

  @override
  Widget build(BuildContext context) {
    final cinematic = _cinematic;
    var backgroundPreviewWidth = math.min(
      MediaQuery.sizeOf(context).width,
      cinematic ? 1440.0 : 960.0,
    );
    late SeriesBackgroundPreviewBuilder backgroundPreview;
    void manageBackground() =>
        onManageSeriesBackground?.call(backgroundPreview);
    final coverCommands = [
      if (onChooseSeriesCover case final choose?)
        LibraryMenuCommand('选择系列封面…', CupertinoIcons.photo, choose),
      if (onCropSeriesCover case final crop?)
        LibraryMenuCommand('裁剪系列封面…', CupertinoIcons.crop, crop),
      if (onResetSeriesCover case final reset?)
        LibraryMenuCommand(
          '恢复自动封面',
          CupertinoIcons.arrow_counterclockwise,
          reset,
        ),
      if (onManageSeriesBackground != null)
        LibraryMenuCommand(
          '作品背景…',
          CupertinoIcons.photo_on_rectangle,
          manageBackground,
        ),
    ];
    void showCoverActions() => showLibraryActionPanel(
      context,
      title: onManageSeriesBackground == null ? '系列封面' : '封面与背景',
      commands: coverCommands,
    );

    List<PopupMenuEntry<LibraryMenuCommand>> workMenuItems(
      BuildContext menuContext,
    ) => [
      LibraryMenuCommand(
        '编辑系列…',
        CupertinoIcons.pencil,
        onEdit,
      ).item(menuContext),
      if (onManageSeriesBackground != null)
        LibraryMenuCommand(
          '作品背景…',
          CupertinoIcons.photo_on_rectangle,
          manageBackground,
        ).item(menuContext),
      if (summary.documents.isEmpty && coverCommands.isNotEmpty)
        LibraryMenuCommand(
          '系列封面…',
          CupertinoIcons.photo,
          showCoverActions,
        ).item(menuContext),
      if (discovery case final model?) ...[
        LibraryMenuCommand(
          '出版参考…',
          CupertinoIcons.book,
          () => showSeriesPublicationReferenceDialog(
            context,
            model: model,
            seriesId: summary.series.id.value,
          ),
        ).item(menuContext),
        const PopupMenuDivider(),
        for (final action in SeriesMetadataAction.available(
          model,
          summary.series.id.value,
        ))
          LibraryMenuCommand(
            action.label,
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
          ).item(menuContext),
      ],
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

    final compactToolbar = CNCompactWindowToolbar.available;
    final mac = usesMacLibraryChrome(context);
    final iPad = Theme.of(context).platform == TargetPlatform.iOS;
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
      IconData icon,
      PopupMenuItemBuilder<LibraryMenuCommand> items,
    ) {
      final glyph = Icon(
        icon,
        size: iPad ? 18 : 16,
        color: palette.textSecondary,
      );
      return CNPopupMenuButton<LibraryMenuCommand>(
        tooltip: label,
        icon: showLabels ? null : glyph,
        style: buttonStyle,
        padding: EdgeInsets.zero,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        position: PopupMenuPosition.under,
        itemBuilder: items,
        onSelected: (command) => command.run?.call(),
        child: showLabels
            ? Container(
                constraints: BoxConstraints(minHeight: iPad ? 44 : 30),
                padding: EdgeInsets.symmetric(horizontal: iPad ? 10 : 8),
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

    final actions = [
      actionMenu('作品资料', CupertinoIcons.info_circle, workMenuItems),
      actionMenu('复制链接', CupertinoIcons.link, linkMenuItems),
    ];
    Widget detailHeader(
      BuildContext context, {
      required double width,
      required bool cinematic,
    }) => SeriesDetailHeader(
      headlineSize: cinematic ? (width < 650 ? 26 : 30) : null,
      metadataSummary: cinematic
          ? discovery != null
                ? SeriesMetadataPanel(
                    model: discovery!,
                    seriesId: summary.series.id.value,
                    title: summary.series.title,
                    author: summary.series.author,
                    onBrowseAuthor: onBrowseAuthor,
                    appPreferences: appPreferences,
                    summaryOnly: true,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SeriesCredits(
                        author: summary.series.author,
                        onBrowseAuthor: onBrowseAuthor,
                      ),
                    ],
                  )
          : null,
      wantToRead: wantToRead,
      onToggleWantToRead: onToggleWantToRead,
      summary: summary,
      onContinue: onContinue,
      onStart: summary.publications.isEmpty
          ? null
          : () => onOpen(firstSeriesEntry(summary)),
      fileAvailability: fileAvailability,
      discovery: discovery,
      onContextMenu: showContextMenu,
      buildShelfMenu: (compact) => _shelfMenu(context, compact: compact),
    );

    Widget readingHero(
      BuildContext context, {
      required double width,
      SeriesBackgroundSelection? selection,
      Uint8List? bytes,
      bool cachedOnly = false,
    }) {
      final description = summary.series.description?.trim() ?? '';
      return SeriesCinematicHero(
        summary: summary,
        covers: covers,
        coverRefresh: coverRefresh,
        backgroundUri: selection?.uri,
        backgroundSelection: selection,
        backgroundBytes: bytes,
        cachedOnly: cachedOnly,
        header: detailHeader(context, width: width, cinematic: true),
        synopsis:
            description.isNotEmpty &&
                appPreferences.value.seriesDescriptionPosition !=
                    SeriesInfoPosition.hidden
            ? SeriesSynopsis(description: description)
            : null,
        onManageCover: coverCommands.isEmpty ? null : showCoverActions,
      );
    }

    backgroundPreview = (context, selection, bytes) => SizedBox(
      width: backgroundPreviewWidth,
      child: readingHero(
        context,
        width: backgroundPreviewWidth,
        selection: selection,
        bytes: bytes,
        cachedOnly: true,
      ),
    );

    Widget volumePage({
      required bool readingHome,
      required bool workspace,
      ValueChanged<SeriesWorkspacePage>? onSelected,
    }) {
      final documents = [...filteredDocuments]
        ..sort((a, b) => _compareSeriesVolumes(sort, a, b));
      final preferences = appPreferences.value;
      final cinematic = readingHome;
      final groups = groupSeriesVolumes(
        documents,
        byNumber: sort.byNumber,
        groupSize: preferences.seriesVolumesPerPage,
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
          final width = constraints.maxWidth.clamp(
            0.0,
            workspace ? 1440.0 : 960.0,
          );
          final compact = width < 650;
          final railWidth = iPad
              ? (width * .21).clamp(124.0, 164.0)
              : (width * .25).clamp(152.0, 208.0);
          final railInset = iPad ? 12.0 : 16.0;
          final contentInset = compact ? 16.0 : (iPad ? 20.0 : 24.0);
          backgroundPreviewWidth = width;
          final headerContent = detailHeader(
            context,
            width: width,
            cinematic: cinematic,
          );
          final header = SliverToBoxAdapter(child: headerContent);
          final resources = SliverToBoxAdapter(
            key: const ValueKey('series-resource-overview-section'),
            child: SeriesResourceOverviewPanel(
              key: ValueKey(summary.series.id),
              overview: resourceOverview,
            ),
          );
          final description = summary.series.description?.trim() ?? '';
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
            readingEditions: resourceOverview.editions,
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
                : DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(
                          color: CNPalette.of(context).separator,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.only(right: railInset),
                      child: coverRail,
                    ),
                  ),
          );
          final volumes = SeriesVolumeSelection(
            key: ValueKey((summary.series.id, editionFilter)),
            documents: documents,
            selectAllLabel: editionFilter.isAll ? '全选' : '全选筛选结果',
            onRename: onRenameVolumes,
            onCrop: onCropVolumes,
            onQueue: onQueueVolumes,
            onRemove: onRemoveVolumes,
            canQueue: canQueueVolume,
            canRemove: canRemoveVolume,
            builder: (context, selection) => SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: _volumeListHeading(
                    context,
                    groups,
                    activeGroup,
                    selection,
                    readingHome: readingHome,
                    onManageResources: onSelected == null
                        ? null
                        : () => onSelected(SeriesWorkspacePage.resources),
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
                            summary.documents.isEmpty
                                ? '这部作品暂无登记文件。'
                                : editionFilter.tags.length > 1
                                ? '没有同时符合所选标签的卷册。'
                                : '「${editionFilter.label}」中暂无文件。',
                          ),
                          if (!editionFilter.isAll)
                            TextButton(
                              onPressed: () => onEditionFilterChanged(
                                const SeriesEditionFilter.all(),
                              ),
                              child: const Text('显示全部版本'),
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
                        final cardWidth = math.min(
                          constraints.crossAxisExtent,
                          iPad ? target * .88 : target,
                        );
                        return SliverToBoxAdapter(
                          child: SeriesVolumeRail(
                            key: ValueKey((
                              summary.series.id,
                              editionFilter,
                              visibleDocuments.first.document.id,
                            )),
                            itemCount: visibleDocuments.length,
                            itemWidth: cardWidth,
                            itemHeight:
                                cardWidth / CNLayout.posterAspectRatio +
                                (iPad
                                    ? _iPadGalleryCaptionHeight(context)
                                    : _cinematicGalleryCaptionHeight(context)),
                            itemBuilder: (context, index) => _volumeTile(
                              context,
                              visibleDocuments[index],
                              selection,
                              readingHome: readingHome,
                            ),
                          ),
                        );
                      }
                      if (preferences.seriesVolumeLayout.galleryCoverWidth
                          case final target?) {
                        final gap = iPad ? 10.0 : 12.0;
                        final targetWidth = iPad ? target * .88 : target;
                        final columns = math.max(
                          1,
                          ((constraints.crossAxisExtent + gap) /
                                  (targetWidth + gap))
                              .floor(),
                        );
                        final width = math.min(
                          targetWidth * 1.15,
                          (constraints.crossAxisExtent - gap * (columns - 1)) /
                              columns,
                        );
                        final posterHeight = width / CNLayout.posterAspectRatio;
                        final trailing =
                            constraints.crossAxisExtent -
                            width * columns -
                            gap * (columns - 1);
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
                                          ? _iPadGalleryCaptionHeight(context)
                                          : _volumeGalleryTagHeight(context)),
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
                      // Leave room for the cover and status in each cell.
                      final columns =
                          preferences.seriesVolumeLayout ==
                                  SeriesVolumeLayout.adaptive &&
                              constraints.crossAxisExtent >= 510
                          ? 2
                          : 1;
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
                            key: _VolumePairKey(
                              visibleDocuments[first].document.id,
                            ),
                            columnWidths: const {1: FixedColumnWidth(12)},
                            defaultVerticalAlignment:
                                TableCellVerticalAlignment.intrinsicHeight,
                            children: [
                              TableRow(
                                children: [
                                  tile(first),
                                  const SizedBox.shrink(),
                                  first + 1 < visibleDocuments.length
                                      ? tile(first + 1)
                                      : const SizedBox.shrink(),
                                ],
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
              ],
            ),
          );
          if (workspace && !readingHome) {
            return _SeriesDetailScrollView(
              builder: (scrollController) => Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: math.min(width, 1200),
                  child: CustomScrollView(
                    key: const PageStorageKey('series-resources-scroll'),
                    controller: scrollController,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          contentInset,
                          24,
                          contentInset,
                          32,
                        ),
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Text(
                                  '卷册与资源',
                                  style: CNTypography.titleLarge.copyWith(
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                            resources,
                            volumes,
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
            Widget cinematicHeader(SeriesBackgroundSelection? selection) =>
                readingHero(context, width: width, selection: selection);
            return _SeriesDetailScrollView(
              builder: (scrollController) => Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: CustomScrollView(
                    key: const PageStorageKey('series-reading-scroll'),
                    controller: scrollController,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.zero,
                        sliver: SliverToBoxAdapter(
                          child: background == null
                              ? cinematicHeader(null)
                              : ValueListenableBuilder<
                                  SeriesBackgroundSelection
                                >(
                                  valueListenable: background!,
                                  builder: (_, selection, _) =>
                                      cinematicHeader(selection),
                                ),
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
                            volumes,
                            if (readingActivityBuilder != null)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 20),
                                  child: Builder(
                                    builder: readingActivityBuilder!,
                                  ),
                                ),
                              ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 24),
                                child: SeriesWorkspaceNotes(
                                  store: annotationStore,
                                  documentIds: annotationDocumentIds,
                                  changes: annotationChanges,
                                  onOpen: onOpenAnnotation,
                                  compact: true,
                                  onShowAll: onSelected == null
                                      ? null
                                      : () => onSelected(
                                          SeriesWorkspacePage.activity,
                                        ),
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
                            ? 12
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
                                volumes,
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
                                        volumes,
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

    return Scaffold(
      primary: !compactToolbar,
      extendBodyBehindAppBar: !cinematic && !iPad && (!mac || !compactToolbar),
      appBar: compactToolbar
          ? CNCompactWindowToolbar(
              onBack: () => Navigator.maybePop(context),
              glassActions: !mac,
              actions: mac
                  ? [
                      CNMacControlGroup(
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
                  '作品详情',
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
              ),
            ),
      body: cinematic
          ? SafeArea(
              top: false,
              bottom: false,
              child: SeriesWorkspaceShell(
                key: ValueKey(summary.series.id),
                title: summary.series.title,
                subtitle:
                    '${summary.publications.length} 卷 · ${summary.documents.length} 个资源',
                initialPage: initialPage,
                onManageBackground: onManageSeriesBackground == null
                    ? null
                    : manageBackground,
                cover: summary.publications.isEmpty
                    ? null
                    : ComicCover(
                        document: seriesCoverEntry(summary).document,
                        title: summary.series.title,
                        seriesCover: seriesArtworkUri(summary),
                        applyFolderCover: summary.series.coverUri == null,
                        cache: covers,
                        cachedOnly: true,
                      ),
                pageBuilder: (context, page, onSelected) => LayoutBuilder(
                  builder: (context, constraints) {
                    backgroundPreviewWidth = constraints.maxWidth.clamp(
                      0.0,
                      1440.0,
                    );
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
                        onManageBackground: onManageSeriesBackground == null
                            ? null
                            : manageBackground,
                        sourceActions: actionMenu(
                          '资料来源',
                          CupertinoIcons.ellipsis,
                          workMenuItems,
                        ),
                        coverRefresh: coverRefresh,
                      ),
                      SeriesWorkspacePage.activity => _SeriesDetailScrollView(
                        builder: (scrollController) => SingleChildScrollView(
                          key: const PageStorageKey('series-activity-scroll'),
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1000),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    '笔记与记录',
                                    style: CNTypography.titleLarge.copyWith(
                                      color: palette.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  SeriesWorkspaceNotes(
                                    store: annotationStore,
                                    documentIds: annotationDocumentIds,
                                    changes: annotationChanges,
                                    onOpen: onOpenAnnotation,
                                  ),
                                  if (personalActivity != null) ...[
                                    const SizedBox(height: 24),
                                    Text(
                                      '阅读与感受',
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
                    };
                  },
                ),
              ),
            )
          : summary.documents.isEmpty
          ? SafeArea(
              bottom: false,
              child: fullSeries
                  ? CNEmptyState(
                      title: summary.series.title,
                      description: '这部作品暂无登记文件。',
                      action: relatedLinks,
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('「${storageScope ?? '当前书架'}」中已没有这部作品的文件。'),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('返回书架'),
                          ),
                        ],
                      ),
                    ),
            )
          : volumePage(readingHome: false, workspace: false),
    );
  }

  Widget _volumeTile(
    BuildContext context,
    LibraryEntry entry,
    SeriesVolumeSelectionControls selection, {
    required bool readingHome,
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
    final row = _SeriesVolumeRow(
      layout: layout,
      showGalleryTitle: readingHome,
      readingStyle: appPreferences.value.volumeReadingStyle,
      hasHiddenPublicationVersions: hiddenVersionPublications.contains(
        entry.publication.id,
      ),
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
      onShowChapters: onShowChapters == null || !supportsSeriesChapters(entry)
          ? null
          : () => onShowChapters!(entry),
      onBookShelves: () => onBookShelves(entry),
      onToggleRead: () => onToggleRead(entry),
      onEdition: () => onEdition(entry),
      onMove: () => onMove(entry),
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
    return Stack(
      key: ValueKey(id),
      children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: row),
        PositionedDirectional(
          start: 0,
          end: 0,
          top: 0,
          child: Divider(height: 1, color: CNPalette.of(context).separator),
        ),
      ],
    );
  }

  Widget _volumeListHeading(
    BuildContext context,
    List<SeriesVolumeGroup> groups,
    int activeGroup,
    SeriesVolumeSelectionControls selection, {
    required bool readingHome,
    VoidCallback? onManageResources,
  }) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    void selectGroup(int index) =>
        onVolumeGroupChanged(groups[index].entries.first.document.id);
    final showChapters = onShowChapters;
    final preferences = appPreferences.value;
    final currentLayout = _volumeLayout(readingHome);
    final gallery = currentLayout.galleryCoverWidth != null;
    final editionOptions = seriesEditionOptions(
      summary.documents,
      selected: editionFilter,
    );
    final heading = Semantics(
      header: true,
      child: Text(
        '卷册列表',
        key: const ValueKey('series-volume-list-heading'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: mac ? 15 : 16, fontWeight: FontWeight.w600),
      ),
    );

    void saveDisplaySetting(VoidCallback save) {
      try {
        save();
      } catch (_) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('显示设置未能保存，请检查本机存储权限后重试。')));
      }
    }

    final editorial = EditorialAccessScope.maybeOf(context);
    final metadataCommand =
        editorial != null && editorial.supported && summary.documents.isNotEmpty
        ? LibraryMenuCommand('卷册资料…', CupertinoIcons.doc_text, () {
            if (context.mounted) {
              unawaited(editorial.openSeries(context, summary.series.id));
            }
          })
        : null;
    final batchCommands = [
      if (onBatchEdition case final batch?)
        LibraryMenuCommand(
          '批量设置版本…',
          CupertinoIcons.doc_on_doc,
          () => batch({
            if (groups.length > 1)
              for (final entry in groups[activeGroup].entries)
                entry.document.id,
          }),
        ),
      if (onFillDirectoryEditions != null)
        LibraryMenuCommand(
          fillingDirectoryEditions ? '正在识别目录版别…' : '从目录补齐全系列版别',
          CupertinoIcons.folder,
          fillingDirectoryEditions ? null : onFillDirectoryEditions,
        ),
      if (onFillMangaTag != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          fillingMangaTag ? '正在读取全系列 MangaTag 侧车…' : '从 MangaTag 补齐全系列资料',
          CupertinoIcons.doc_text,
          fillingMangaTag ? null : onFillMangaTag,
        ),
      if (onRepairCovers != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          repairingCovers ? '正在补齐全系列卷册封面…' : '补齐全系列卷册封面',
          CupertinoIcons.arrow_clockwise,
          repairingCovers ? null : onRepairCovers,
        ),
    ];
    final hasManagement = metadataCommand != null || batchCommands.isNotEmpty;

    Widget batchTool() => SeriesVolumeMenuButton<LibraryMenuCommand>(
      key: const ValueKey('series-volume-batch-tools'),
      tooltip: '卷册管理',
      icon: CupertinoIcons.square_stack_3d_up,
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
        if (readingHome && onManageResources != null)
          TextButton.icon(
            onPressed: onManageResources,
            icon: const Icon(CupertinoIcons.square_stack_3d_up, size: 16),
            label: const Text('管理卷册'),
            style: TextButton.styleFrom(
              foregroundColor: palette.textSecondary,
              minimumSize: Size(0, touch ? 44 : 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(fontSize: 12),
            ),
          ),
        if (!readingHome) ?selection.toggleButton,
        if (!readingHome && includeBatch && hasManagement) batchTool(),
        if (!readingHome)
          IconButton(
            key: const ValueKey('series-volume-view-toggle'),
            tooltip: gallery ? '切换到卷册列表' : '切换到卷册画廊',
            style: mac
                ? macLibraryIconStyle(context, size: const Size.square(32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : CNCompactWindowToolbar.buttonStyle(context),
            onPressed: () =>
                saveDisplaySetting(appPreferences.toggleSeriesVolumeView),
            icon: Icon(
              gallery
                  ? CupertinoIcons.list_bullet
                  : CupertinoIcons.square_grid_2x2,
              size: 16,
            ),
          ),
        SeriesVolumeMenuButton<Object>(
          key: const ValueKey('series-display-settings'),
          tooltip: '卷册显示设置',
          icon: CupertinoIcons.slider_horizontal_3,
          onSelected: (value) => saveDisplaySetting(() {
            if (value is SeriesVolumeLayout) {
              if (readingHome) {
                appPreferences.setSeriesCinematicVolumeLayout(value);
              } else {
                appPreferences.setSeriesVolumeLayout(value);
              }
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
                child: Text('每页 $size 卷'),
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
          SeriesVolumeMenuButton<int>(
            key: const ValueKey('series-group-menu'),
            tooltip: '选择卷册范围',
            icon: CupertinoIcons.list_bullet_indent,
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
          ),
          IconButton(
            tooltip: '上一组卷册',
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
            icon: const Icon(CupertinoIcons.chevron_left, size: 14),
          ),
          IconButton(
            tooltip: '下一组卷册',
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
            icon: const Icon(CupertinoIcons.chevron_right, size: 14),
          ),
        ],
      ];
      final actions = SeriesVolumeActions<_VolumeSort>(
        key: const ValueKey('series-volume-actions'),
        onSort: onSort,
        onShowChapters: showChapters == null ? null : () => showChapters(null),
        sortItems: (_) => [
          for (final value in _VolumeSort.values)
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
        spacing: mac ? 6 : gap,
        runSpacing: mac ? 4 : gap,
        children: [
          if (mac) ...[
            for (final items in [
              displayControls,
              pagingControls,
              [actions],
            ])
              Row(mainAxisSize: MainAxisSize.min, children: items),
          ] else ...[
            ...displayControls,
            ...pagingControls,
            actions,
          ],
        ],
      );
      return mac ? CNMacControlGroup(child: tools) : tools;
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (storageScope != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                '仅显示「$storageScope」中的文件',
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
              if (readingHome || batchInToolbar || !hasManagement) {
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
          if (!editionFilter.isAll)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (editionFilter.isUntagged)
                    const EditionTag(label: '未标注')
                  else
                    for (final label in editionFilter.tags)
                      EditionTag(label: label),
                  TextButton(
                    onPressed: () =>
                        onEditionFilterChanged(const SeriesEditionFilter.all()),
                    style: TextButton.styleFrom(
                      minimumSize: Size(0, touch ? 44 : 26),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    child: const Text('清除筛选'),
                  ),
                ],
              ),
            ),
          if (readingHome && groups.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${groups[activeGroup].label} · 第 ${activeGroup + 1} / ${groups.length} 组',
                key: const ValueKey('series-cinematic-page-range'),
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ),
          if (!readingHome) ?selection.actionBar,
        ],
      ),
    );
  }

  Widget _shelfMenu(BuildContext context, {required bool compact}) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final selectedShelves = seriesShelves.toSet();
    return CNPopupMenuButton<VoidCallback>(
      position: PopupMenuPosition.under,
      tooltip: '收藏到书架',
      icon: compact
          ? const Icon(CupertinoIcons.folder_badge_plus, size: 17)
          : null,
      style: compact
          ? (mac
                ? macLibraryIconStyle(context)
                : touch
                ? seriesVolumeTouchStyle(context)
                : CNCompactWindowToolbar.buttonStyle(context))
          : null,
      borderRadius: mac
          ? BorderRadius.circular(macLibraryGroupRadius)
          : CNRadius.pill,
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        for (final shelf in shelves)
          CNCheckedMenuItem(
            value: () => onToggleShelf(shelf.id),
            checked: selectedShelves.contains(shelf.id),
            child: Text(shelf.title, overflow: TextOverflow.ellipsis),
          ),
        if (shelves.isNotEmpty) const PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: onCreateShelf,
          height: touch ? 44 : 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: const Row(
            children: [
              SizedBox(width: 22, child: Icon(CupertinoIcons.plus, size: 15)),
              Text('新建书架…'),
            ],
          ),
        ),
      ],
      child: compact
          ? null
          : Ink(
              decoration: mac
                  ? macLibraryControlGroup(context)
                  : ShapeDecoration(
                      color: palette.hover.withValues(alpha: .6),
                      shape: const StadiumBorder(),
                    ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              height: SeriesDetailHeader.actionHeight(context),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '收藏到书架',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 11,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
    );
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
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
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
