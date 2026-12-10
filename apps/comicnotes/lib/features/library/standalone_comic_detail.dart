import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import 'series_volume_actions.dart';
import 'series_window_toolbar.dart';
import 'windows_library_window_chrome.dart';

class StandaloneComicDetail extends StatefulWidget {
  const StandaloneComicDetail({
    super.key,
    this.windowsChrome,
    this.windowsTitlebar,
    required this.entry,
    required this.loadMetadata,
    required this.buildSeriesDetail,
    required this.onRead,
    this.onShowChapters,
    required this.hasResume,
    this.readingActionLabel,
    this.additionalAction,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.onFileDetails,
    required this.onEdit,
    required this.onMatch,
    required this.showMatch,
    this.covers,
    this.coverRefresh = 0,
  });

  final WindowsLibraryWindowChrome? windowsChrome;
  final WindowsLibraryTitlebarMetrics? windowsTitlebar;
  final LibraryEntry entry;
  final Future<ComicInfo?> Function(DocumentId) loadMetadata;
  final WidgetBuilder buildSeriesDetail;
  final VoidCallback onRead;
  final VoidCallback? onShowChapters;
  final bool hasResume;
  final String? readingActionLabel;
  final Widget? additionalAction;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final void Function(BuildContext) onFileDetails;
  final VoidCallback onEdit;
  final void Function(BuildContext)? onMatch;
  final bool showMatch;
  final CoverCache? covers;
  final int coverRefresh;

  @override
  State<StandaloneComicDetail> createState() => _StandaloneComicDetailState();
}

class _StandaloneComicDetailState extends State<StandaloneComicDetail> {
  late Future<ComicInfo?> _metadata;
  bool _showSeriesDetail = false;

  Future<ComicInfo?> _loadMetadata() =>
      Future.sync(() => widget.loadMetadata(widget.entry.document.id));

  @override
  void initState() {
    super.initState();
    _metadata = _loadMetadata();
  }

  @override
  void didUpdateWidget(StandaloneComicDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entry = widget.entry;
    final previous = oldWidget.entry;
    if (entry.document.id != previous.document.id ||
        entry.document.updatedAt != previous.document.updatedAt ||
        entry.replica?.locator != previous.replica?.locator ||
        !listEquals(entry.originLocations, previous.originLocations)) {
      _metadata = _loadMetadata();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ComicInfo?>(
    future: _metadata,
    builder: (context, result) {
      if (_showSeriesDetail ||
          result.connectionState != ConnectionState.done ||
          result.hasError ||
          result.hasData) {
        return widget.buildSeriesDetail(context);
      }
      return _buildCompactDetail(context);
    },
  );

  Widget _buildCompactDetail(BuildContext context) {
    final palette = CNPalette.of(context);
    final entry = widget.entry;
    final title = entry.series.title;
    final toolbarStyle = CNCompactWindowToolbar.buttonStyle(context);

    return Scaffold(
      key: const ValueKey('standalone-comic-detail'),
      primary: false,
      appBar: SeriesWindowToolbar(
        windowsChrome: widget.windowsChrome,
        windowsTitlebar: widget.windowsTitlebar,
        onBack: () => Navigator.maybePop(context),
        actions: [
          CNPopupMenuButton<bool>(
            tooltip: tr('更多操作'),
            style: toolbarStyle,
            icon: const Icon(CupertinoIcons.ellipsis, size: 20),
            itemBuilder: (_) => [
              PopupMenuItem(value: true, child: Text(tr('查看完整作品详情'))),
            ],
            onSelected: (_) => setState(() => _showSeriesDetail = true),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 710;
            final top = ((constraints.maxHeight - 480) / 3).clamp(24.0, 72.0);
            final cover = SizedBox(
              width: wide ? 240 : 184,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.separator),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: palette.dark ? .25 : .1,
                      ),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: AspectRatio(
                      aspectRatio: CNLayout.posterAspectRatio,
                      child: ComicCover(
                        key: ValueKey(widget.coverRefresh),
                        document: entry.document,
                        title: title,
                        cache: widget.covers,
                      ),
                    ),
                  ),
                ),
              ),
            );
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                wide ? 42 : 20,
                top,
                wide ? 42 : 20,
                32,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 948),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      border: Border.all(color: palette.separator),
                      borderRadius: BorderRadius.circular(wide ? 26 : 18),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(wide ? 38 : 22),
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 44,
                              children: [
                                cover,
                                Expanded(
                                  child: _information(context, wide: true),
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 24,
                              children: [
                                Align(child: cover),
                                _information(context, wide: false),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _information(BuildContext context, {required bool wide}) {
    final palette = CNPalette.of(context);
    final theme = Theme.of(context);
    final entry = widget.entry;
    final document = entry.document;
    final state = entry.isRead
        ? tr('已读')
        : entry.isReading
        ? trf('正在读 · 第 {page} 页', {'page': entry.progress!.pageIndex + 1})
        : tr('未读');
    final format = switch (document.format) {
      DocumentFormat.folder => tr('文件夹'),
      DocumentFormat.imageSequence || DocumentFormat.remotePages => tr('图片'),
      _ => document.format.name.toUpperCase(),
    };
    final accent = palette.accentTextOn(palette.surfaceElevated);
    final secondaryStyle = OutlinedButton.styleFrom(
      foregroundColor: palette.textPrimary,
      side: BorderSide(color: palette.separator),
      minimumSize: const Size(0, 44),
    );
    final linkStyle = TextButton.styleFrom(
      foregroundColor: accent,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          entry.series.title,
          style: theme.textTheme.headlineLarge?.copyWith(
            color: palette.textPrimary,
            fontSize: wide ? 42 : 32,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          spacing: 8,
          children: [
            ExcludeSemantics(
              child: Icon(Icons.circle, size: 6, color: palette.textSecondary),
            ),
            Flexible(
              child: Text(
                state,
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 26),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(138, 44)),
              icon: const Icon(CupertinoIcons.book, size: 19),
              onPressed: widget.onRead,
              label: Text(
                widget.readingActionLabel ??
                    (widget.hasResume ? tr('继续阅读') : tr('开始阅读')),
              ),
            ),
            if (widget.onShowChapters case final showChapters?)
              SeriesChaptersButton(
                onPressed: showChapters,
                showLabel: true,
                style: secondaryStyle,
              ),
            if (widget.onToggleWantToRead case final toggle?)
              OutlinedButton.icon(
                style: secondaryStyle,
                icon: Icon(
                  widget.wantToRead
                      ? CupertinoIcons.bookmark_fill
                      : CupertinoIcons.bookmark,
                  color: accent,
                  size: 17,
                ),
                label: Text(widget.wantToRead ? tr('移出欲读清单') : tr('加入欲读清单')),
                onPressed: toggle,
              ),
            ?widget.additionalAction,
          ],
        ),
        SizedBox(height: wide ? 30 : 20),
        Divider(height: 1, color: palette.separator),
        SizedBox(height: wide ? 24 : 16),
        Material(
          color: Color.lerp(palette.surfaceElevated, palette.sidebar, .62),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: palette.separator),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onFileDetails(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                spacing: 12,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.sidebar,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        CupertinoIcons.doc_text,
                        color: accent,
                        size: 21,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          tr('本机文件'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          trf('{format} · {count} 页', {
                            'format': format,
                            'count': document.pageCount,
                          }),
                          style: TextStyle(color: palette.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Text(tr('文件详情'), style: TextStyle(color: accent)),
                  Icon(CupertinoIcons.chevron_right, color: accent, size: 13),
                ],
              ),
            ),
          ),
        ),
        SizedBox(height: wide ? 22 : 16),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              style: linkStyle,
              icon: const Icon(CupertinoIcons.pencil, size: 17),
              onPressed: widget.onEdit,
              label: Text(tr('编辑资料')),
            ),
            if (widget.showMatch)
              TextButton.icon(
                style: linkStyle,
                icon: const Icon(CupertinoIcons.sparkles, size: 17),
                onPressed: widget.onMatch == null
                    ? null
                    : () => widget.onMatch!(context),
                label: Text(tr('匹配在线资料')),
              ),
          ],
        ),
      ],
    );
  }
}
