import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_metadata_panel.dart';
import '../settings/app_preferences.dart';
import 'series_cover.dart';
import 'volume_display_name.dart';

class SeriesDetailHeader extends StatelessWidget {
  const SeriesDetailHeader({
    super.key,
    required this.summary,
    this.discovery,
    this.onContinue,
    this.wantToRead = false,
    this.onToggleWantToRead,
  });

  final SeriesSummary summary;
  final ComicDiscovery? discovery;
  final VoidCallback? onContinue;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = TextStyle(fontSize: 12, color: palette.textSecondary);
    final lastRead = summary.lastRead;
    final progress = lastRead?.progress;
    final localProgress = lastRead == null || progress == null
        ? '本机 · ${summary.publicationCount} 卷 · ${summary.unreadCount} 卷未读'
        : '本机 · ${volumeDisplayName(lastRead)} · '
              '第 ${progress.pageIndex + 1} / ${lastRead.document.pageCount} 页';
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 440;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              summary.series.title,
              style: TextStyle(
                fontSize: compact ? 24 : 30,
                height: 1.18,
                fontWeight: FontWeight.w700,
                color: palette.textPrimary,
              ),
            ),
            if (discovery case final model?) ...[
              const SizedBox(height: 6),
              SeriesPublicationStatus(
                model: model,
                seriesId: summary.series.id.value,
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (onContinue != null)
                  FilledButton.icon(
                    onPressed: onContinue,
                    icon: const Icon(Icons.menu_book_rounded, size: 17),
                    label: const Text('继续阅读'),
                  ),
                if (onToggleWantToRead != null)
                  CNGlass(
                    background: false,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: wantToRead ? '移出欲读清单' : '加入欲读清单',
                          color: wantToRead ? palette.accent : null,
                          onPressed: onToggleWantToRead,
                          icon: const Icon(CupertinoIcons.bookmark, size: 17),
                        ),
                        if (!compact)
                          Text(wantToRead ? '已在欲读' : '加入欲读', style: secondary),
                      ],
                    ),
                  ),
                Text(localProgress, style: secondary),
              ],
            ),
          ],
        );
      },
    );
  }
}

class SeriesDetailCoverRail extends StatelessWidget {
  const SeriesDetailCoverRail({
    super.key,
    required this.summary,
    required this.compact,
    this.covers,
    this.discovery,
    this.appPreferences,
    this.shelfControls,
  });

  final SeriesSummary summary;
  final bool compact;
  final CoverCache? covers;
  final ComicDiscovery? discovery;
  final AppPreferencesStore? appPreferences;
  final Widget? shelfControls;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final series = summary.series;
    final cover = SizedBox(
      width: compact ? 88 : double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: AspectRatio(
          aspectRatio: CNLayout.posterAspectRatio,
          child: ComicCover(
            title: series.title,
            seriesCover: series.coverUri,
            document: seriesCoverEntry(summary).document,
            cache: covers,
          ),
        ),
      ),
    );
    final sources = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (series.author?.trim().isNotEmpty ?? false)
          Text(
            series.author!,
            style: TextStyle(fontSize: 13, color: palette.textSecondary),
          ),
        if (series.originalTitle?.trim().isNotEmpty == true &&
            series.originalTitle != series.title)
          Text(
            series.originalTitle!,
            style: TextStyle(fontSize: 12, color: palette.textTertiary),
          ),
        if (discovery case final model?)
          SeriesMetadataPanel(
            model: model,
            seriesId: series.id.value,
            title: series.title,
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cover,
              const SizedBox(width: 12),
              Expanded(child: sources),
            ],
          )
        else ...[
          cover,
          const SizedBox(height: 10),
          sources,
        ],
        if (discovery case final model?)
          SeriesMetadataTagsPanel(
            model: model,
            seriesId: series.id.value,
            appPreferences: appPreferences,
          ),
        if (shelfControls case final controls?) ...[
          const SizedBox(height: 16),
          controls,
        ],
      ],
    );
  }
}
