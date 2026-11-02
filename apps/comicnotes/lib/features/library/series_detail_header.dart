import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_metadata_panel.dart';
import 'series_cover.dart';

/// The cover supplies a restrained tint; reading controls keep the app's blue.
class SeriesDetailHeader extends StatefulWidget {
  const SeriesDetailHeader({
    super.key,
    required this.summary,
    this.covers,
    this.discovery,
    this.onContinue,
    this.wantToRead = false,
    this.onToggleWantToRead,
  });

  final SeriesSummary summary;
  final CoverCache? covers;
  final ComicDiscovery? discovery;
  final VoidCallback? onContinue;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;

  @override
  State<SeriesDetailHeader> createState() => _SeriesDetailHeaderState();
}

class _SeriesDetailHeaderState extends State<SeriesDetailHeader> {
  Brightness? _brightness;
  Future<ColorScheme>? _colors;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    if (brightness != _brightness) {
      _brightness = brightness;
      _colors = _coverColors(brightness);
    }
  }

  @override
  void didUpdateWidget(SeriesDetailHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = seriesCoverEntry(oldWidget.summary).document;
    final current = seriesCoverEntry(widget.summary).document;
    if (oldWidget.summary.series.coverUri != widget.summary.series.coverUri ||
        oldWidget.covers != widget.covers ||
        old.id != current.id ||
        old.fingerprint != current.fingerprint) {
      _colors = _coverColors(_brightness!);
    }
  }

  Future<ColorScheme> _coverColors(Brightness brightness) async {
    final fallback = ColorScheme.fromSeed(
      seedColor: CNColors.accent,
      brightness: brightness,
    );
    try {
      final cover = widget.summary.series.coverUri;
      final file = cover?.scheme == 'file' && File.fromUri(cover!).existsSync()
          ? File.fromUri(cover)
          : await widget.covers?.load(
              seriesCoverEntry(widget.summary).document,
            );
      if (file == null) return fallback;
      return await ColorScheme.fromImageProvider(
        provider: ResizeImage(FileImage(file), width: 96),
        brightness: brightness,
      );
    } catch (_) {
      return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final summary = widget.summary;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final progressColor = dark
        ? const Color(0xFF8AC7AC)
        : const Color(0xFF347C68);
    return FutureBuilder<ColorScheme>(
      future: _colors,
      builder: (context, snapshot) {
        final color = snapshot.data?.primary ?? palette.accent;
        final surface = Theme.of(context).scaffoldBackgroundColor;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  color.withValues(alpha: dark ? .2 : .12),
                  surface,
                ),
                Color.alphaBlend(
                  color.withValues(alpha: dark ? .06 : .025),
                  surface,
                ),
              ],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 540;
                final cover = Container(
                  width: compact ? 108 : 164,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: dark ? .3 : .16),
                        blurRadius: 22,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: AspectRatio(
                      aspectRatio: CNLayout.posterAspectRatio,
                      child: ComicCover(
                        title: summary.series.title,
                        seriesCover: summary.series.coverUri,
                        document: seriesCoverEntry(summary).document,
                        cache: widget.covers,
                      ),
                    ),
                  ),
                );
                final title = Column(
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
                    if (summary.series.author?.isNotEmpty ?? false) ...[
                      const SizedBox(height: 8),
                      Text(
                        summary.series.author!,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                    if (summary.series.originalTitle?.isNotEmpty == true &&
                        summary.series.originalTitle !=
                            summary.series.title) ...[
                      const SizedBox(height: 4),
                      Text(
                        summary.series.originalTitle!,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.textTertiary,
                        ),
                      ),
                    ],
                  ],
                );
                final details = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!compact) title,
                    if (widget.discovery != null) ...[
                      const SizedBox(height: 16),
                      SeriesMetadataPanel(
                        model: widget.discovery!,
                        seriesId: summary.series.id.value,
                        title: summary.series.title,
                      ),
                    ],
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.onContinue != null)
                          FilledButton.icon(
                            onPressed: widget.onContinue,
                            icon: const Icon(Icons.menu_book_rounded, size: 17),
                            label: const Text('继续阅读'),
                          ),
                        if (widget.onToggleWantToRead != null)
                          CNGlass(
                            background: false,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: widget.wantToRead
                                      ? '移出欲读清单'
                                      : '加入欲读清单',
                                  color: widget.wantToRead
                                      ? palette.accent
                                      : null,
                                  onPressed: widget.onToggleWantToRead,
                                  icon: const Icon(
                                    CupertinoIcons.bookmark,
                                    size: 17,
                                  ),
                                ),
                                if (!compact)
                                  Text(
                                    widget.wantToRead ? '已在欲读' : '加入欲读',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${summary.publicationCount} 卷 · ${summary.unreadCount} 卷未读',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.textSecondary,
                              ),
                            ),
                            if (summary.lastRead != null) ...[
                              const SizedBox(height: 6),
                              SizedBox(
                                width: 154,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: LinearProgressIndicator(
                                        value: summary.progress,
                                        minHeight: 4,
                                        borderRadius: BorderRadius.circular(4),
                                        color: progressColor,
                                        backgroundColor: progressColor
                                            .withValues(alpha: .16),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '已读 ${(summary.progress * 100).round()}%',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: progressColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          cover,
                          const SizedBox(width: 20),
                          Expanded(child: title),
                        ],
                      ),
                      details,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover,
                    const SizedBox(width: 28),
                    Expanded(child: details),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
