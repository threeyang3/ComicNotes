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
  final _fieldKey = GlobalKey();
  final _scroll = ScrollController();
  late List<T> _matches = widget.chapters;
  late int _currentIndex = _indexOfCurrent();
  double? _viewportHeight;

  int _indexOfCurrent() =>
      widget.current == null ? -1 : widget.chapters.indexOf(widget.current!);
  String _query = '';
  bool _reversed = false;
  double _directoryOffset = 0;

  @override
  void didUpdateWidget(WebWorkDirectory<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Switching from a long volume to a short one hides the filter.
    if (widget.chapters.length < 16 && _filter.text.isNotEmpty) {
      _query = '';
      _filter.clear();
    }
    _matches = _matching(widget.chapters, _query);
    _currentIndex = _indexOfCurrent();
  }

  void _locateCurrent(int columns, double extent) {
    _filter.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _query = '';
      _matches = widget.chapters;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final i = _currentIndex;
      if (i < 0) return;
      final row = (_reversed ? widget.chapters.length - 1 - i : i) ~/ columns;
      final target = _directoryOffset + row * extent;
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<T> _matching(List<T> candidates, String query) {
    if (query.isEmpty) return widget.chapters;
    return candidates
        .where(
          (chapter) =>
              widget.chapterTitle(chapter).toLowerCase().contains(query) ||
              (widget.chapterSubtitle
                      ?.call(chapter)
                      .toLowerCase()
                      .contains(query) ??
                  false),
        )
        .toList(growable: false);
  }

  void _filterChanged(String value) {
    final query = value.trim().toLowerCase();
    if (query == _query) return;
    _showFirstMatch();
    setState(() {
      // Extending the query can only narrow the existing set. Backspacing
      // or replacing it must search the whole directory again.
      _matches = _matching(
        query.startsWith(_query) ? _matches : widget.chapters,
        query,
      );
      _query = query;
    });
  }

  void _showFirstMatch() {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.jumpTo(
      _directoryOffset.clamp(0.0, _scroll.position.maxScrollExtent),
    );
  }

  Widget _toolbar(
    int count,
    int columns,
    double extent, {
    required bool narrow,
    required bool compact,
  }) {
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
    void reverse() {
      _showFirstMatch();
      setState(() => _reversed = !_reversed);
    }

    final direction = _reversed ? tr('倒序') : tr('正序');
    final icon = Icon(
      _reversed ? CupertinoIcons.arrow_up : CupertinoIcons.arrow_down,
      size: 16,
    );
    final sort = chapters.length < 2
        ? null
        : compact || (narrow && MediaQuery.textScalerOf(context).scale(14) > 20)
        ? IconButton(tooltip: direction, onPressed: reverse, icon: icon)
        : TextButton.icon(
            onPressed: reverse,
            icon: icon,
            label: Text(direction),
          );
    final search = chapters.length < 16
        ? null
        : TextField(
            // The same editor moves into the action row when the keyboard
            // opens. Preserve focus and the composing range during the move.
            key: _fieldKey,
            controller: _filter,
            textInputAction: TextInputAction.search,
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
                Expanded(child: compact ? search! : heading),
                if (!narrow && search != null)
                  SizedBox(width: 208, child: search),
                if (search != null && _currentIndex >= 0)
                  IconButton(
                    tooltip: tr('定位上次阅读'),
                    onPressed: () => _locateCurrent(columns, extent),
                    icon: const Icon(CupertinoIcons.location, size: 18),
                  ),
                ?sort,
              ],
            ),
            if (narrow && !compact && search != null) search,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = mediaLibraryContentInset(bounds.maxWidth);
        final width = bounds.maxWidth - 2 * inset;
        final gap = CNSpace.xs;
        final columns = ((width + gap) / (225 + gap)).floor().clamp(1, 6);
        // A fixed row stride lets us seek directly into thousands of
        // chapters. Reserve two title lines and one optional credit line.
        final theme = Theme.of(context).textTheme;
        double line(TextStyle style) =>
            (MediaQuery.textScalerOf(context).scale(style.fontSize!) *
                    (style.height ?? 1.4))
                .ceilToDouble();
        final extent =
            2 * line(theme.bodyMedium!) +
            (widget.chapterSubtitle == null ? 0 : line(theme.labelMedium!)) +
            2 * CNSpace.xs +
            gap +
            4;
        final cellWidth = (width - (columns - 1) * gap) / columns;
        final narrow = width < 560;
        final height = _viewportHeight;
        _viewportHeight = bounds.maxHeight;
        // A short match list could not scroll to the top before the
        // keyboard opened. Reposition when the new extent is known.
        if (narrow &&
            _query.isNotEmpty &&
            height != null &&
            bounds.maxHeight < height) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_query.isNotEmpty) _showFirstMatch();
          });
        }
        final header = PinnedHeaderSliver(
          child: _toolbar(
            matches.length,
            columns,
            extent,
            narrow: narrow,
            compact:
                narrow &&
                bounds.maxHeight < 330 &&
                widget.chapters.length >= 16,
          ),
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: CustomScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                    narrow: narrow,
                  ),
                ),
              ),
              if (widget.groups case final groups?)
                SliverToBoxAdapter(child: groups),
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  _directoryOffset = constraints.precedingScrollExtent;
                  return header;
                },
              ),
              if (matches.isEmpty)
                SliverToBoxAdapter(child: CNEmptyState(title: tr('没有匹配的章节'))),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: CNSpace.lg),
                sliver: SliverFixedExtentList.builder(
                  itemExtent: extent,
                  itemCount: (matches.length + columns - 1) ~/ columns,
                  itemBuilder: (context, row) => Padding(
                    padding: EdgeInsets.only(bottom: gap),
                    child: Row(
                      spacing: gap,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    semanticLabel: tr('上次阅读'),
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
                          maxLines: 1,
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
                          label: Text(
                            progress == null ? tr('开始阅读') : tr('继续阅读'),
                          ),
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
              child: Text(_expanded ? tr('收起简介') : tr('展开简介')),
            ),
        ],
      );
    },
  );
}
