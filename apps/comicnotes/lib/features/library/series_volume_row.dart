import 'volume_card_actions.dart';
import '../documents/document_capabilities.dart';
import 'publication_names.dart';
import 'library_card_hover.dart';
import 'library_book_menu.dart';
import 'library_context_menu.dart';
import 'library_file_locations.dart';
import 'remote_file_relocation.dart';
import 'edition_tags.dart';
import 'series_volume_actions.dart';
import '../settings/app_preferences.dart';
import 'book_metadata.dart';
import 'volume_display_name.dart';
import 'dart:math' as math;
import 'dart:async';
import '../covers/cover_cache.dart';
import '../covers/comic_cover.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/offline_actions.dart';
import '../offline/download_queue.dart';
import '../offline/download_queue_ui.dart';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'series_volume_layout.dart';

class SeriesVolumeRow extends StatelessWidget {
  final Future<ComicDocument> Function(DocumentId)? openMetadataDocument;
  final Future<ComicInfo?> Function(DocumentId)? loadMetadata;
  final Future<List<BookFilePath>> Function()? loadFilePaths;
  const SeriesVolumeRow({
    super.key,
    this.layout = SeriesVolumeLayout.adaptive,
    this.showGalleryTitle = false,
    this.adaptiveGalleryCaption = false,
    this.compactPortraitCard = false,
    this.highlightCover = false,
    this.readingStyle = VolumeReadingStyle.buttons,
    this.readingOnly = false,
    this.hasHiddenPublicationVersions = false,
    this.onSendToKindle,
    this.onDownload,
    this.onReview,
    this.onRemark,
    this.onFolderSettings,
    this.openMetadataDocument,
    this.loadMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onEditEditorial,
    required this.entry,
    required this.availability,
    this.covers,
    this.coverRefresh = 0,
    this.onCropCover,
    this.onResetCover,
    this.offline,
    this.downloadQueue,
    required this.onOpen,
    this.selected,
    this.onToggleSelection,
    this.onShowChapters,
    this.onBookShelves,
    this.onToggleRead,
    this.onEdition,
    this.onMove,
    this.imported = false,
    this.downloaded = false,
    this.showUpload = false,
    this.onUpload,
    this.onRemoveLocal,
    this.onRemoveDownload,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
  });

  final LibraryEntry entry;
  final SeriesVolumeLayout layout;
  final bool showGalleryTitle;
  final bool adaptiveGalleryCaption;
  final bool compactPortraitCard;
  final bool highlightCover;
  final VolumeReadingStyle readingStyle;
  final bool readingOnly;
  final VoidCallback? onRenameVolume;
  final VoidCallback? onEditEditorial;
  final VoidCallback? onReview, onSendToKindle, onDownload;
  final VoidCallback? onRemark;
  final VoidCallback? onFolderSettings;
  final VoidCallback? onCropCover, onResetCover;
  final LibraryFileAvailability availability;
  final CoverCache? covers;
  final int coverRefresh;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final VoidCallback onOpen;
  final bool? selected;
  final VoidCallback? onToggleSelection;
  final VoidCallback? onShowChapters;
  final VoidCallback? onBookShelves;
  final VoidCallback? onToggleRead;
  final VoidCallback? onEdition;
  final bool hasHiddenPublicationVersions;
  final VoidCallback? onMove;
  final bool imported;
  final bool downloaded;
  final bool showUpload;
  final VoidCallback? onUpload;
  final VoidCallback? onRemoveLocal, onRemoveDownload;
  final VoidCallback? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;

  @override
  Widget build(BuildContext context) => LibraryCardHover(builder: _buildCard);

  Widget _buildCard(BuildContext context, bool showDetails) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final gallery = layout.galleryCoverWidth != null;
    final portraitCard =
        gallery && !touch && showGalleryTitle && compactPortraitCard;
    final title = volumeDisplayName(entry, includeVolumeTitle: true);
    final fullTitle = publicationFullName(entry);
    final editions = editionLabelsForEntry(entry);
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    final onTap = selected != null
        ? onToggleSelection
        : unsupported == null
        ? onOpen
        : null;
    final unavailable = availability != LibraryFileAvailability.readable;
    final preparing = entry.document.needsPreparation && !unavailable;
    final pageCount = entry.document.pageCount;
    final pageUnit = entry.document.isReflowableEpub ? tr('节') : tr('页');
    final tinted = readingStyle == VolumeReadingStyle.tinted;
    final readingStatus = entry.isRead
        ? tr('已读')
        : entry.isReading
        ? tr('在读')
        : tr('未读');
    final savedPage = entry.progress?.pageIndex;
    final currentPage = !preparing && savedPage != null && pageCount > 0
        ? (savedPage + 1).clamp(1, pageCount)
        : null;
    late final cinematicPosition = unavailable
        ? tr('暂不可读')
        : entry.isRead
        ? (pageCount > 0
              ? trf('已读 · {count} {unit}', {
                  'count': pageCount,
                  'unit': pageUnit,
                })
              : tr('已读'))
        : entry.hasResumePosition && savedPage != null
        ? pageCount > 0
              ? trf('第 {page} / {total} {unit}', {
                  'page': (savedPage + 1).clamp(1, pageCount),
                  'total': pageCount,
                  'unit': pageUnit,
                })
              : trf('第 {page} {unit} · 总数未知', {
                  'page': savedPage + 1,
                  'unit': pageUnit,
                })
        : pageCount > 0
        ? trf('未读 · {count} {unit}', {'count': pageCount, 'unit': pageUnit})
        : tr('未读 · 页数未知');
    final details = [
      if (touch || tinted || readingOnly) readingStatus,
      if (touch && !unavailable && (imported || downloaded)) tr('离线可读'),
      if (currentPage == null && pageCount > 0) '$pageCount $pageUnit',
    ].join(' · ');
    final readColor = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8AC7AC)
        : const Color(0xFF347C68);
    final tileTint = !tinted
        ? null
        : entry.isRead
        ? readColor.withValues(alpha: palette.dark ? .19 : .13)
        : entry.isReading
        ? palette.accent.withValues(alpha: palette.dark ? .12 : .08)
        : null;
    final toggleReadLabel = entry.isRead ? tr('标为未读') : tr('标为已读');
    final compact = layout == SeriesVolumeLayout.compact;
    final comfortable = layout == SeriesVolumeLayout.comfortable;
    final coverHeight = compact
        ? 50.0
        : comfortable
        ? (touch ? 86.0 : 96.0)
        : (touch ? 74.0 : 84.0);
    const detailFontSize = 11.0;
    const detailLineHeight = 1.25;
    final detailStyle = TextStyle(
      fontSize: detailFontSize,
      height: detailLineHeight,
      color: palette.textSecondary,
    );
    final statusLabel = preparing && entry.document.id.value.startsWith('opds-')
        ? tr('在线阅读 · 打开时加载')
        : preparing
        ? (entry.document.preparationError == null
              ? (entry.document.format == DocumentFormat.pdf
                    ? tr('正在缓存 PDF 并解析 · 点击打开')
                    : tr('准备页数与封面 · 点击优先打开'))
              : tr('解析失败 · 点击重试'))
        : null;
    const detailsSize = Size.square(22);
    ButtonStyle actionStyle({Color? foregroundColor}) {
      return touch
          ? seriesVolumeTouchStyle(context, foreground: foregroundColor)
          : CNCompactWindowToolbar.buttonStyle(
              context,
              foregroundColor: foregroundColor,
            );
    }

    // Overlay icons keep the cover's shadow tint through IconTheme.
    Widget actionGlyph(String symbol, IconData icon, {double size = 19}) =>
        gallery
        ? Icon(icon, size: size)
        : CNSystemSymbol(symbol, fallback: icon, size: size);

    final canShowDetails =
        !readingOnly &&
        selected == null &&
        openMetadataDocument != null &&
        loadMetadata != null &&
        canShowBookMetadata(entry);
    final metadataAction = !touch && showDetails && canShowDetails
        ? SizedBox.square(
            dimension: detailsSize.width,
            child: IconButton(
              tooltip: tr('文件详情'),
              style: actionStyle().copyWith(
                fixedSize: WidgetStatePropertyAll(detailsSize),
                minimumSize: WidgetStatePropertyAll(detailsSize),
              ),
              onPressed: () => showBookMetadata(
                context,
                entry,
                openDocument: openMetadataDocument!,
                loadMetadata: loadMetadata!,
                loadFilePaths: loadFilePaths,
                covers: covers,
                onEditEditorial: onEditEditorial,
              ),
              icon: actionGlyph('info.circle', CupertinoIcons.info_circle),
            ),
          )
        : null;
    final readActionColor = entry.isRead ? readColor : palette.textSecondary;
    final readAction = IconButton(
      tooltip: toggleReadLabel,
      isSelected: entry.isRead,
      onPressed: onToggleRead,
      style: actionStyle(
        foregroundColor: gallery
            ? readActionColor
            : readActionColor.withValues(alpha: entry.isRead ? .64 : .62),
      ),
      icon: actionGlyph('circle', CupertinoIcons.circle),
      selectedIcon: actionGlyph(
        'circle.fill',
        CupertinoIcons.circle_filled,
        size: 17,
      ),
    );
    final Widget? storageAction;
    if (showUpload && touch) {
      storageAction = null;
    } else if (showUpload) {
      storageAction = onUpload != null
          ? IconButton(
              tooltip: tr('上传到百度网盘'),
              onPressed: onUpload,
              style: actionStyle(foregroundColor: palette.accent),
              icon: actionGlyph(
                'icloud.and.arrow.up',
                CupertinoIcons.cloud_upload,
              ),
            )
          : Tooltip(
              message: tr('尚未上传网盘'),
              child: SizedBox.square(
                dimension: 30,
                child: Icon(
                  CupertinoIcons.cloud_upload,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
            );
    } else if (unsupported == null &&
        offline != null &&
        !entry.isSyncedOnly &&
        (!imported || downloaded)) {
      storageAction = OfflineActions(
        coordinator: offline!,
        queue: supportsQueuedDownload(entry.document.format)
            ? downloadQueue
            : null,
        documentId: entry.document.id,
        compact: true,
        iconOnly: true,
        showRemoveAction: false,
        compactActionSize: touch ? 44 : null,
      );
    } else {
      storageAction = null;
    }
    final selectionMark = selected == null
        ? null
        : SizedBox.square(
            dimension: 30,
            child: Icon(
              selected!
                  ? CupertinoIcons.checkmark_square_fill
                  : CupertinoIcons.square,
              size: 17,
              color: selected! ? palette.accent : palette.textSecondary,
            ),
          );
    final localMark = imported
        ? Tooltip(
            message: tr('本地导入'),
            child: Icon(
              CupertinoIcons.desktopcomputer,
              size: 13,
              color: palette.textSecondary,
            ),
          )
        : null;
    final selection = gallery && selectionMark != null
        ? Material(
            color: palette.surfaceElevated.withValues(alpha: .95),
            borderRadius: CNRadius.control,
            child: selectionMark,
          )
        : selectionMark;
    Widget? coverAction(Widget? child) => gallery && child != null
        ? IconTheme.merge(
            data: IconThemeData(
              shadows: [
                Shadow(
                  color: palette.dark
                      ? const Color(0xCC000000)
                      : const Color(0xE6FFFFFF),
                  blurRadius: 2,
                ),
              ],
            ),
            child: child,
          )
        : child;
    const moreGlyph = CNSystemSymbol(
      'ellipsis',
      fallback: CupertinoIcons.ellipsis,
      size: 20,
    );
    VolumeCardActions cardActions({required bool horizontal}) => readingOnly
        ? VolumeCardActions(
            details: Icon(
              CupertinoIcons.chevron_right,
              size: 14,
              color: palette.textTertiary,
            ),
          )
        : touch
        ? VolumeCardActions(
            horizontal: true,
            details: CNPopupMenuButton<LibraryMenuCommand>(
              tooltip: tr('本卷更多操作'),
              padding: EdgeInsets.zero,
              position: PopupMenuPosition.under,
              style: actionStyle(),
              icon: gallery
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated.withValues(alpha: .95),
                        borderRadius: CNRadius.control,
                      ),
                      child: const SizedBox.square(
                        dimension: 25,
                        child: moreGlyph,
                      ),
                    )
                  : moreGlyph,
              itemBuilder: _menuItems,
              onSelected: (command) => command.run?.call(),
            ),
            storage: gallery ? null : storageAction,
            selection: selection,
          )
        : VolumeCardActions(
            reserveDetails: canShowDetails,
            onCover: gallery,
            compact: compact,
            horizontal: horizontal,
            details: coverAction(metadataAction),
            readStatus: tinted || onToggleRead == null
                ? null
                : coverAction(readAction),
            storage: coverAction(storageAction),
            local: coverAction(localMark),
            selection: selection,
          );
    final cover = ComicCover(
      title: entry.publication.title,
      document: entry.document,
      seriesCover: entry.publication.coverUri,
      cache: covers,
      key: ValueKey(coverRefresh),
      centerInFrame: true,
    );
    final showGalleryProgress =
        currentPage != null &&
        (!portraitCard || (highlightCover && !entry.isRead));
    final galleryCover = gallery
        ? _galleryCover(
            context,
            title: title,
            cover: cover,
            progress: showGalleryProgress ? entry.progressFraction : null,
            actions: portraitCard
                ? selection
                : showGalleryTitle
                ? null
                : cardActions(horizontal: false),
            readTint: tileTint,
            onTap: onTap,
            portraitCard: portraitCard,
          )
        : null;
    final adaptiveCaption =
        !touch && showGalleryTitle && adaptiveGalleryCaption;
    final card = galleryCover != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (adaptiveCaption || portraitCard)
                AspectRatio(
                  aspectRatio: CNLayout.posterAspectRatio,
                  child: galleryCover,
                )
              else
                Expanded(child: galleryCover),
              if (touch)
                _iPadGalleryCaption(
                  context,
                  title: title,
                  editions: editions,
                  status: unavailable ? tr('暂不可读') : readingStatus,
                  storageAction: !showGalleryTitle && selected == null
                      ? storageAction
                      : null,
                )
              else if (showGalleryTitle)
                SizedBox(
                  height: adaptiveCaption || portraitCard
                      ? null
                      : cinematicGalleryCaptionHeight(context),
                  child: Padding(
                    padding: portraitCard
                        ? const EdgeInsets.fromLTRB(6, 4, 6, 4)
                        : const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          key: ValueKey((
                            'series-volume-caption',
                            entry.document.id,
                          )),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: cinematicGalleryTitleStyle.copyWith(
                            color: palette.textPrimary,
                          ),
                        ),
                        if (portraitCard)
                          const SizedBox(height: 2)
                        else if (adaptiveCaption)
                          const SizedBox(height: 3)
                        else
                          const Spacer(),
                        Tooltip(
                          message: cinematicPosition,
                          child: Text(
                            cinematicPosition,
                            key: ValueKey((
                              'series-volume-position',
                              entry.document.id,
                            )),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.3,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        if (!portraitCard || editions.isNotEmpty) ...[
                          SizedBox(height: portraitCard ? 2 : 3),
                          EditionTags.labels(editions, compact: true),
                        ],
                      ],
                    ),
                  ),
                )
              else
                SizedBox(
                  height: volumeGalleryTagHeight(context),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: EditionTags.labels(editions, compact: true),
                  ),
                ),
            ],
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              // Leave room for the cover and two lines of title on narrow cards.
              final trailingActions = cardActions(
                horizontal: !compact && constraints.maxWidth >= 360,
              );
              final verticalPadding = compact ? 3.0 : (touch ? 5.0 : 6.0);
              final minimumHeight = math.max(
                coverHeight,
                trailingActions.minimumHeightFor(context),
              );
              final contentHeight = constraints.hasBoundedHeight
                  ? math.max(
                      minimumHeight,
                      constraints.maxHeight - 2 * verticalPadding,
                    )
                  : minimumHeight;
              return ListTile(
                shape: const RoundedRectangleBorder(
                  borderRadius: CNRadius.control,
                ),
                onTap: onTap,
                selected: selected ?? false,
                selectedColor: palette.textPrimary,
                tileColor: tileTint ?? palette.sidebar.withValues(alpha: .42),
                selectedTileColor: palette.accent.withValues(alpha: .12),
                hoverColor: palette.hover.withValues(alpha: .6),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                horizontalTitleGap: 4,
                minTileHeight: contentHeight + 2 * verticalPadding,
                minVerticalPadding: verticalPadding,
                title: Row(
                  children: [
                    SizedBox(
                      width: coverHeight * 2 / 3,
                      height: coverHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: cover,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: contentHeight),
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: compact || touch ? 0 : 10,
                            bottom: editions.isNotEmpty && !compact && !touch
                                ? 4
                                : 0,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: compact || touch
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: compact ? 2 : 3,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Tooltip(
                                          message: fullTitle == title
                                              ? title
                                              : '$title\n$fullTitle',
                                          triggerMode:
                                              TooltipTriggerMode.manual,
                                          child: Text(
                                            title,
                                            maxLines: compact ? 1 : 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (details.isNotEmpty)
                                    Text(
                                      details,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: detailStyle.copyWith(
                                        color: palette.textTertiary,
                                      ),
                                    ),
                                  if (currentPage != null)
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              right: 6,
                                            ),
                                            child: SizedBox(
                                              width: compact ? 34 : 62,
                                              child: LinearProgressIndicator(
                                                value: entry.progressFraction,
                                                minHeight: 3,
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                                color: palette.accent,
                                                backgroundColor:
                                                    palette.progressTrack,
                                                semanticsLabel: tr('阅读进度'),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          flex: 2,
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              '$currentPage / $pageCount',
                                              semanticsLabel: trf(
                                                '第 {page} / {total} {unit}',
                                                {
                                                  'page': currentPage,
                                                  'total': pageCount,
                                                  'unit': pageUnit,
                                                },
                                              ),
                                              maxLines: 1,
                                              style: detailStyle,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else if (statusLabel != null)
                                    Text(
                                      statusLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: detailStyle,
                                    ),
                                  if (unsupported != null)
                                    Text(unsupported, style: detailStyle)
                                  else if (unavailable)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        availability ==
                                                LibraryFileAvailability
                                                    .disconnected
                                            ? tr('暂不可读 · 来源账号未连接')
                                            : touch
                                            ? (entry.isSyncedOnly
                                                  ? tr('已同步 · 此设备暂不可读')
                                                  : tr('此设备暂不可读'))
                                            : entry.originLocations.isNotEmpty
                                            ? trf('暂不可读 · {location}', {
                                                'location':
                                                    entry.originLocations.first,
                                              })
                                            : Theme.of(context).platform ==
                                                  TargetPlatform.macOS
                                            ? (entry.isSyncedOnly
                                                  ? tr('已同步 · 此 Mac 暂不可读')
                                                  : tr('此 Mac 暂不可读'))
                                            : (entry.isSyncedOnly
                                                  ? tr('已同步 · 此设备暂不可读')
                                                  : tr('此设备暂不可读')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: detailStyle,
                                      ),
                                    ),
                                  if (entry.baiduUpload != null &&
                                      !entry.isSyncedOnly)
                                    Text(tr('已关联百度网盘副本'), style: detailStyle),
                                ],
                              ),
                              if (editions.isNotEmpty)
                                EditionTags.labels(editions, compact: compact),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    SizedBox(
                      height: contentHeight,
                      child: Center(child: trailingActions),
                    ),
                  ],
                ),
              );
            },
          );
    final surface = portraitCard
        ? Semantics(
            key: const ValueKey('series-portrait-volume-card'),
            checked: selected,
            button: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap, child: card),
            ),
          )
        : card;
    if (selected != null || readingOnly) return surface;

    Future<void> openMenu(Offset position) async {
      final command = await showLibraryContextMenu(
        context,
        position,
        _menuItems(context),
      );
      if (context.mounted) command?.run?.call();
    }

    return GestureDetector(
      onSecondaryTapUp: (details) => openMenu(details.globalPosition),
      onLongPressStart: (details) => openMenu(details.globalPosition),
      child: surface,
    );
  }

  Widget _iPadGalleryCaption(
    BuildContext context, {
    required String title,
    required List<String> editions,
    required String status,
    Widget? storageAction,
  }) {
    final palette = CNPalette.of(context);
    return SizedBox(
      height: iPadGalleryCaptionHeight(context),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.2,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      if (editions.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          flex: 2,
                          child: EditionTags.labels(editions, compact: true),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (storageAction != null)
            SizedBox.square(dimension: 44, child: Center(child: storageAction)),
        ],
      ),
    );
  }

  Widget _galleryCover(
    BuildContext context, {
    required String title,
    required Widget cover,
    required double? progress,
    required Widget? actions,
    required Color? readTint,
    required VoidCallback? onTap,
    required bool portraitCard,
  }) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final actionInset = !touch && selected != null ? 5.0 : 0.0;
    final artwork = Stack(
      fit: StackFit.expand,
      children: [
        cover,
        if (!portraitCard &&
            (highlightCover || readTint != null || selected == true))
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: CNRadius.card,
                border: Border.all(
                  color: highlightCover || selected == true
                      ? palette.accent
                      : readTint!.withValues(alpha: .8),
                  width: 2,
                ),
              ),
            ),
          ),
        if (actions != null)
          PositionedDirectional(
            top: actionInset,
            end: actionInset,
            bottom: progress == null ? 5 : 9,
            child: Align(alignment: Alignment.topCenter, child: actions),
          ),
        if (progress != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              key: portraitCard
                  ? const ValueKey('series-portrait-volume-progress')
                  : null,
              value: progress,
              minHeight: portraitCard ? 2 : 3,
              color: palette.accent,
              backgroundColor: palette.progressTrack,
              semanticsLabel: tr('阅读进度'),
            ),
          ),
      ],
    );
    const coverKey = ValueKey('series-gallery-cover');
    if (portraitCard) {
      final border = selected == true
          ? palette.accent
          : progress != null
          ? palette.accent.withValues(alpha: .45)
          : palette.separator;
      final shadow = palette.dark
          ? palette.canvas.withValues(alpha: .24)
          : palette.textPrimary.withValues(alpha: .07);
      return DecoratedBox(
        key: coverKey,
        decoration: BoxDecoration(
          borderRadius: CNRadius.card,
          boxShadow: [
            BoxShadow(color: shadow, offset: const Offset(0, 1), blurRadius: 4),
          ],
        ),
        child: ClipRRect(
          borderRadius: CNRadius.card,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: CNRadius.card,
              border: Border.all(color: border, width: .5),
            ),
            child: artwork,
          ),
        ),
      );
    }
    return Semantics(
      label: title,
      checked: selected,
      button: true,
      child: Material(
        key: coverKey,
        borderRadius: CNRadius.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: artwork),
      ),
    );
  }

  List<PopupMenuEntry<LibraryMenuCommand>> _menuItems(BuildContext context) {
    final id = entry.document.id;
    final canRemoveDownload =
        onRemoveDownload != null &&
        offline?.active != id &&
        offline?.status(id)?.ownsFinal == true;
    final relocation = remoteRelocationAction?.call(entry);
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    final readable = availability == LibraryFileAvailability.readable;
    return libraryBookMenuItems(
      context,
      entry,
      actions: {
        if (unsupported == null)
          (readable ? LibraryBookAction.read : LibraryBookAction.status):
              onOpen,
        LibraryBookAction.chapters: ?onShowChapters,
        LibraryBookAction.toggleRead: ?onToggleRead,
        LibraryBookAction.shelf: ?onBookShelves,
        if (openMetadataDocument != null &&
            loadMetadata != null &&
            canShowBookMetadata(entry))
          LibraryBookAction.details: () => showBookMetadata(
            context,
            entry,
            openDocument: openMetadataDocument!,
            onEditEditorial: onEditEditorial,
            loadMetadata: loadMetadata!,
            loadFilePaths: loadFilePaths,
            covers: covers,
          ),
        LibraryBookAction.download: ?onDownload,
        if (readable && onSendToKindle != null)
          LibraryBookAction.kindle: onSendToKindle!,
        LibraryBookAction.edition: ?onEdition,
        LibraryBookAction.rename: ?onRenameVolume,
        LibraryBookAction.move: ?onMove,
        LibraryBookAction.crop: ?onCropCover,
        if (entry.publication.coverUri != null && onResetCover != null)
          LibraryBookAction.resetCover: onResetCover!,
        LibraryBookAction.remark: ?onRemark,
        LibraryBookAction.review: ?onReview,
        LibraryBookAction.editorial: ?onEditEditorial,
        LibraryBookAction.location: ?bookFileLocationsAction(
          context,
          entry,
          loadFilePaths: loadFilePaths,
        ),
        LibraryBookAction.folder: ?onFolderSettings,
        if (showUpload) LibraryBookAction.upload: ?onUpload,
        if (relocation != null) LibraryBookAction.relocate: relocation.run,
        if (canRemoveDownload)
          LibraryBookAction.removeDownload: onRemoveDownload!,
        LibraryBookAction.removeLocal: ?onRemoveLocal,
        LibraryBookAction.delete: ?onPermanentlyDelete,
      },
      labels: {
        if (entry.isRead) LibraryBookAction.toggleRead: tr('标为未读'),
        if (hasHiddenPublicationVersions)
          LibraryBookAction.resetCover: tr('恢复原漫画封面（同卷版本共用）'),
        if (relocation != null) LibraryBookAction.relocate: relocation.label,
      },
    );
  }
}
