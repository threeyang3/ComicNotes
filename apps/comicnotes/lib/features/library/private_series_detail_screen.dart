import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/cover_cache.dart';
import '../discovery/series_metadata_panel.dart' show SeriesCredits;
import '../settings/app_preferences.dart';
import 'library_context_menu.dart';
import 'library_file_locations.dart';
import 'library_macos_chrome.dart';
import 'series_cinematic_hero.dart';
import 'series_cover.dart';
import 'series_detail_header.dart';
import 'series_resume_resolver.dart';
import 'series_volume_row.dart';
import 'series_volume_sort.dart';
import 'series_workspace_shell.dart';

List<Widget> privateSeriesActions(
  BuildContext context, {
  required VoidCallback onRemove,
  required VoidCallback onLock,
}) => [
  CNPopupMenuButton<LibraryMenuCommand>(
    tooltip: tr('作品操作'),
    icon: const Icon(CupertinoIcons.ellipsis),
    style: IconButton.styleFrom(
      minimumSize: Size.square(CNTheme.usesTouchLayout(context) ? 44 : 32),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    position: PopupMenuPosition.under,
    itemBuilder: (context) => [
      LibraryMenuCommand(
        tr('移出隐私空间'),
        CupertinoIcons.arrow_right_square,
        onRemove,
      ).item(context),
    ],
    onSelected: (command) => command.run?.call(),
  ),
  privacySpaceLockButton(context, onLock: onLock),
];

Widget privacySpaceLockButton(
  BuildContext context, {
  required VoidCallback onLock,
}) {
  final touch = CNTheme.usesTouchLayout(context);
  return Tooltip(
    message: tr('锁定隐私空间'),
    child: FilledButton.tonalIcon(
      onPressed: onLock,
      style: FilledButton.styleFrom(
        minimumSize: Size(0, touch ? 44 : 32),
        padding: const EdgeInsets.symmetric(horizontal: CNSpace.sm),
        visualDensity: VisualDensity.standard,
      ),
      icon: const Icon(CupertinoIcons.lock_fill, size: 15),
      label: Text(tr('锁定')),
    ),
  );
}

class PrivateSeriesDetailScreen extends StatelessWidget {
  const PrivateSeriesDetailScreen({
    super.key,
    required this.summary,
    required this.fileAvailability,
    required this.descriptionPosition,
    required this.readingStyle,
    required this.onOpen,
    this.onOpenFromBeginning,
    required this.onRemoveFromPrivacySpace,
    required this.onLock,
    this.covers,
  });

  final SeriesSummary summary;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final SeriesInfoPosition descriptionPosition;
  final VolumeReadingStyle readingStyle;
  final ValueChanged<LibraryEntry> onOpen;
  final ValueChanged<LibraryEntry>? onOpenFromBeginning;
  final VoidCallback onRemoveFromPrivacySpace;
  final VoidCallback onLock;
  final CoverCache? covers;

  @override
  Widget build(BuildContext context) {
    final title = Text(tr('隐私空间'));
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final actions = [
      ...privateSeriesActions(
        context,
        onRemove: onRemoveFromPrivacySpace,
        onLock: onLock,
      ),
      const SizedBox(width: CNSpace.xs),
    ];
    final volumes = [...summary.documents]
      ..sort(
        (a, b) => compareSeriesVolumes(SeriesVolumeSort.numberAscending, a, b),
      );
    final author = summary.series.author?.trim() ?? '';
    final description = summary.series.description?.trim() ?? '';
    final synopsis = description.isEmpty
        ? null
        : SeriesSynopsis(description: description, showTitle: false);
    final resume = resolveSeriesResume(summary);
    final openResume = resume?.startsAtBeginning == true
        ? onOpenFromBeginning ?? onOpen
        : onOpen;
    final header = SeriesDetailHeader(
      summary: summary,
      metadataSummary: author.isEmpty ? null : SeriesCredits(author: author),
      fileAvailability: fileAvailability,
      onContinue: resume == null ? null : () => openResume(resume.entry),
      readingTarget: resume?.entry,
      readingActionLabel: resume?.actionLabel,
      readingPositionLabel:
          resume?.nextVolumeLabel ??
          (resume?.canContinue == false ? tr('上次阅读已结束') : null),
      onStart: summary.publications.isEmpty
          ? null
          : () => onOpen(firstSeriesEntry(summary)),
    );

    return Scaffold(
      backgroundColor: CNWindowGlassScope.color(context, palette.canvas),
      appBar: CNCompactWindowToolbar.usesCompactLayout(context) && !touch
          ? LibraryCompactWindowToolbar(
              title: title,
              onBack: () => Navigator.of(context).pop(),
              glassActions: false,
              actions: actions,
            )
          : AppBar(
              title: title,
              backgroundColor: CNWindowGlassScope.color(
                context,
                palette.canvas,
              ),
              scrolledUnderElevation: 0,
              actions: actions,
            ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: SeriesWorkspaceLayout.maxContentWidth,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final inset = SeriesWorkspaceLayout.horizontalInset(width);
                final columns = width >= CNBreakpoints.twoColumn ? 2 : 1;
                Widget volume(LibraryEntry entry) => DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: palette.separator)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: SeriesVolumeRow(
                      key: ValueKey(entry.document.id),
                      entry: entry,
                      availability: fileAvailability(entry),
                      covers: covers,
                      layout: SeriesVolumeLayout.compact,
                      readingStyle: readingStyle,
                      readingOnly: true,
                      onOpen: () => onOpen(entry),
                    ),
                  ),
                );
                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: SeriesCinematicHero(
                        summary: summary,
                        covers: covers,
                        header: header,
                        synopsis:
                            descriptionPosition ==
                                SeriesInfoPosition.aboveVolumes
                            ? synopsis
                            : null,
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      sliver: SliverMainAxisGroup(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: CNSpace.xs,
                                bottom: CNSpace.sm,
                              ),
                              child: Semantics(
                                header: true,
                                child: Text(
                                  tr('卷册列表'),
                                  style: CNTypography.headline.copyWith(
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: (volumes.length / columns).ceil(),
                            itemBuilder: (context, row) {
                              final start = row * columns;
                              final end = math.min(
                                start + columns,
                                volumes.length,
                              );
                              return Row(
                                spacing: CNSpace.md,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (var index = start; index < end; index++)
                                    Expanded(child: volume(volumes[index])),
                                  if (end - start < columns)
                                    const Expanded(child: SizedBox.shrink()),
                                ],
                              );
                            },
                          ),
                          if (descriptionPosition ==
                                  SeriesInfoPosition.belowVolumes &&
                              synopsis != null)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(top: CNSpace.lg),
                                child: synopsis,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: CNSpace.xl),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
