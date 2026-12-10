import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart' show mediaLibraryContentInset;
import 'web_cover_image.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Presents either kind of web source without changing its chapter sequence.
class WebWorkDirectory<T extends Object> extends StatefulWidget {
  const WebWorkDirectory({
    super.key,
    required this.title,
    required this.description,
    required this.chapters,
    required this.chapterTitle,
    required this.onOpen,
    required this.onRead,
    this.metadata = '',
    this.cover,
    this.alternateCover,
    this.referer,
    this.chapterSubtitle,
    this.current,
    this.progress,
    this.groups,
    this.favoriteAction,
  });

  final String title, description, metadata;
  final Uri? cover, referer;
  final Widget Function(int pixels, Widget placeholder, bool failed)?
  alternateCover;
  final List<T> chapters;
  final String Function(T) chapterTitle;
  final String Function(T)? chapterSubtitle;
  final ValueChanged<T>? onOpen;
  final VoidCallback? onRead;
  final T? current;
  final String? progress;
  final Widget? groups, favoriteAction;

  @override
  State<WebWorkDirectory<T>> createState() => _WebWorkDirectoryState<T>();
}

class _WebWorkDirectoryState<T extends Object>
    extends State<WebWorkDirectory<T>> {
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  final _directoryStart = GlobalKey();
  String _query = '';
  bool _reversed = false;

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filterChanged(String value) {
    final query = value.trim().toLowerCase();
    if (query == _query) return;
    _showFirstMatch();
    setState(() => _query = query);
  }

  void _showFirstMatch() {
    final target = _directoryStart.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  Widget _toolbar(int count, bool narrow) {
    final chapters = widget.chapters;
    final countText = _query.isEmpty
        ? trf('{count} 章', {'count': count})
        : trf('{count} / {chaptersLength} 章', {
            'count': count,
            'chaptersLength': chapters.length,
          });
    final heading = Wrap(
      spacing: CNSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(tr('章节目录'), style: Theme.of(context).textTheme.titleLarge),
        Text(countText, style: Theme.of(context).textTheme.labelMedium),
      ],
    );
    final sort = chapters.length > 1
        ? TextButton.icon(
            onPressed: () {
              _showFirstMatch();
              setState(() => _reversed = !_reversed);
            },
            icon: Icon(
              _reversed ? CupertinoIcons.arrow_up : CupertinoIcons.arrow_down,
              size: 15,
            ),
            label: Text(_reversed ? tr('倒序') : tr('正序')),
          )
        : null;
    final search = chapters.length < 16
        ? null
        : TextField(
            controller: _filter,
            onChanged: _filterChanged,
            decoration: InputDecoration(
              isDense: true,
              hintText: tr('查找章节'),
              prefixIcon: const Icon(CupertinoIcons.search, size: 16),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: tr('清除筛选'),
                      icon: const Icon(CupertinoIcons.clear_circled, size: 16),
                      onPressed: () {
                        _filter.clear();
                        _filterChanged('');
                      },
                    ),
            ),
          );
    return ColoredBox(
      color: CNPalette.of(context).canvas,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: CNSpace.xs,
          children: [
            Row(
              spacing: CNSpace.xs,
              children: [
                Expanded(child: heading),
                if (!narrow && search != null)
                  SizedBox(width: 208, child: search),
                ?sort,
              ],
            ),
            if (narrow && search != null) search,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters;
    final matches = _query.isEmpty
        ? chapters
        : chapters
              .where(
                (c) =>
                    widget.chapterTitle(c).toLowerCase().contains(_query) ||
                    (widget.chapterSubtitle
                            ?.call(c)
                            .toLowerCase()
                            .contains(_query) ??
                        false),
              )
              .toList(growable: false);
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = mediaLibraryContentInset(bounds.maxWidth);
        final width = bounds.maxWidth - 2 * inset;
        final gap = CNSpace.xs;
        final columns = ((width + gap) / (225 + gap)).floor().clamp(1, 6);
        final cellWidth = (width - (columns - 1) * gap) / columns;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.only(
                  top: CNSpace.md,
                  bottom: CNSpace.md,
                ),
                sliver: SliverToBoxAdapter(
                  child: _WorkSummary(
                    title: widget.title,
                    metadata: widget.metadata,
                    description: widget.description,
                    cover: widget.cover,
                    alternateCover: widget.alternateCover,
                    referer: widget.referer,
                    progress: widget.progress,
                    onRead: widget.onRead,
                    favoriteAction: widget.favoriteAction,
                    narrow: width < 560,
                  ),
                ),
              ),
              if (widget.groups case final groups?)
                SliverToBoxAdapter(child: groups),
              SliverToBoxAdapter(child: SizedBox.shrink(key: _directoryStart)),
              PinnedHeaderSliver(child: _toolbar(matches.length, width < 500)),
              if (matches.isEmpty)
                SliverToBoxAdapter(child: CNEmptyState(title: tr('没有匹配的章节'))),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: CNSpace.lg),
                sliver: SliverList.builder(
                  itemCount: (matches.length + columns - 1) ~/ columns,
                  itemBuilder: (context, row) => Padding(
                    padding: EdgeInsets.only(bottom: gap),
                    child: Row(
                      spacing: gap,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (
                          int i = row * columns;
                          i < matches.length && i < (row + 1) * columns;
                          i++
                        )
                          SizedBox(
                            width: cellWidth,
                            child: _chapter(
                              matches[_reversed ? matches.length - 1 - i : i],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _chapter(T chapter) {
    final palette = CNPalette.of(context);
    final title = widget.chapterTitle(chapter);
    final subtitle = widget.chapterSubtitle?.call(chapter) ?? '';
    final selected = widget.current == chapter;
    return Material(
      color: selected ? palette.selected : palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: CNRadius.control,
        side: BorderSide(
          color: selected ? palette.accent : palette.separator,
          width: .5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen == null ? null : () => widget.onOpen!(chapter),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: CNSpace.sm,
              vertical: CNSpace.xs,
            ),
            child: Row(
              spacing: CNSpace.xs,
              children: [
                if (selected)
                  Icon(
                    CupertinoIcons.bookmark_fill,
                    size: 15,
                    color: palette.accent,
                    semanticLabel: '上次阅读',
                  ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: title,
                        excludeFromSemantics: true,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkSummary extends StatelessWidget {
  const _WorkSummary({
    required this.title,
    required this.metadata,
    required this.description,
    required this.cover,
    required this.alternateCover,
    required this.referer,
    required this.progress,
    required this.onRead,
    required this.narrow,
    required this.favoriteAction,
  });
  final String title, metadata, description;
  final Uri? cover, referer;
  final Widget Function(int pixels, Widget placeholder, bool failed)?
  alternateCover;
  final String? progress;
  final VoidCallback? onRead;
  final bool narrow;
  final Widget? favoriteAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final artWidth = narrow ? 86.0 : 128.0;
    final fallback = FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: 180,
        height: 252,
        child: MediaQuery.withNoTextScaling(
          child: CNPosterPlaceholder(title: title),
        ),
      ),
    );
    final uri = cover;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixels = uri == null
        ? (artWidth * ratio).ceil().clamp(1, 512)
        : webCoverDecodeWidth(uri, artWidth, ratio);
    Widget alternate({required bool failed}) =>
        alternateCover?.call(pixels, fallback, failed) ?? fallback;
    final artwork = ExcludeSemantics(
      child: SizedBox(
        width: artWidth,
        height: artWidth * 1.4,
        child: ClipRRect(
          borderRadius: CNRadius.control,
          child: uri == null
              ? alternate(failed: true)
              : Image.network(
                  uri.toString(),
                  headers: referer == null
                      ? null
                      : {'Referer': referer.toString()},
                  cacheWidth: pixels,
                  fit: BoxFit.cover,
                  frameBuilder: (_, image, frame, _) =>
                      frame == null ? alternate(failed: false) : image,
                  errorBuilder: (_, _, _) => alternate(failed: true),
                ),
        ),
      ),
    );
    final synopsis = _WorkSynopsis(text: description);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CNSpace.sm,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: narrow ? CNSpace.sm : CNSpace.lg,
          children: [
            artwork,
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CNSpace.xs,
                  children: [
                    Text(title, style: theme.headlineSmall),
                    if (metadata.isNotEmpty)
                      Text(metadata, style: theme.bodyMedium),
                    if (!narrow && description.isNotEmpty) synopsis,
                    Wrap(
                      spacing: CNSpace.sm,
                      runSpacing: CNSpace.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: onRead,
                          icon: const Icon(CupertinoIcons.play_fill, size: 15),
                          label: Text(progress == null ? '开始阅读' : '继续阅读'),
                        ),
                        ?favoriteAction,
                        if (progress case final saved?)
                          Text(saved, style: theme.labelMedium),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (narrow && description.isNotEmpty) synopsis,
      ],
    );
  }
}

class _WorkSynopsis extends StatefulWidget {
  const _WorkSynopsis({required this.text});
  final String text;
  @override
  State<_WorkSynopsis> createState() => _WorkSynopsisState();
}

class _WorkSynopsisState extends State<_WorkSynopsis> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
        color: CNPalette.of(context).textSecondary,
      );
      final measure = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        maxLines: 3,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: bounds.maxWidth);
      final overflows = measure.didExceedMaxLines;
      measure.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.text,
            style: style,
            maxLines: _expanded ? null : 3,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
          ),
          if (overflows)
            TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(_expanded ? '收起简介' : '展开简介'),
            ),
        ],
      );
    },
  );
}
