import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_window_toolbar.dart';
import 'media_library_filter.dart';
import 'publication_status.dart';

String _filterLabel(int count) =>
    count == 0 ? tr('筛选') : trf('筛选（{count}）', {'count': count});

/// Bounded filter controls; searching and selection never access a source.
class MediaLibraryFilterPanel extends StatelessWidget {
  const MediaLibraryFilterPanel({
    super.key,
    required this.index,
    required this.filter,
    required this.search,
    required this.expanded,
    required this.preferPersonalRating,
    required this.onChanged,
    required this.onToggleExpanded,
    this.showInlineControls = true,
    this.showWantedCategory = true,
    this.combineSearchAndStatus = false,
    this.windowsWorkspace = false,
  });

  final MediaLibraryIndex index;
  final MediaLibraryFilter filter;
  final TextEditingController search;
  final bool expanded,
      preferPersonalRating,
      showInlineControls,
      showWantedCategory,
      combineSearchAndStatus,
      windowsWorkspace;
  final ValueChanged<MediaLibraryFilter> onChanged;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final controlHeight = touch ? 44.0 : 38.0;
    final fontSize = windowsWorkspace ? 14.0 : 13.0;
    final scaledFontSize = MediaQuery.textScalerOf(context).scale(fontSize);
    final height = controlHeight + scaledFontSize - fontSize;
    final searchStyle = windowsWorkspace
        ? CNTheme.withWindowsWorkspaceFont(
            const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
          )
        : const TextStyle(fontSize: 13);
    final filterCount = filter.conditionCount;
    final combinedControls = combineSearchAndStatus && !showInlineControls;
    final searchIconBounds = combinedControls
        ? BoxConstraints.tightFor(width: 32, height: height)
        : null;
    final searchField = TextField(
      key: const ValueKey('media-search'),
      controller: search,
      maxLength: 256,
      onChanged: (value) => onChanged(filter.copyWith(query: value)),
      style: searchStyle,
      decoration:
          cnSearchDecoration(
            context,
            hint: tr('搜索标题、作者或题材'),
            compact: true,
            onClear: filter.query.isEmpty
                ? null
                : () {
                    search.clear();
                    onChanged(filter.copyWith(query: ''));
                  },
          ).copyWith(
            counterText: '',
            constraints: BoxConstraints(minHeight: height),
            prefixIconConstraints: searchIconBounds,
            suffixIconConstraints: searchIconBounds,
            hintStyle: windowsWorkspace
                ? searchStyle.copyWith(color: palette.textSecondary)
                : null,
          ),
    );
    final sort = MediaLibrarySortMenu(
      key: const ValueKey('media-sort'),
      filter: filter,
      preferPersonalRating: preferPersonalRating,
      onChanged: onChanged,
      labelHeight: height,
    );
    final facets = IconButton(
      key: const ValueKey('media-toggle-filters'),
      tooltip: _filterLabel(filterCount),
      isSelected: expanded || filterCount > 0,
      onPressed: onToggleExpanded,
      style: IconButton.styleFrom(
        minimumSize: Size.square(height),
        fixedSize: Size.square(height),
        padding: EdgeInsets.zero,
        foregroundColor: expanded || filterCount > 0
            ? palette.accent
            : palette.textSecondary,
        backgroundColor: expanded || filterCount > 0 ? palette.selected : null,
        shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Badge(
        isLabelVisible: filterCount > 0,
        label: Text('$filterCount'),
        backgroundColor: palette.accent,
        textColor: Theme.of(context).colorScheme.onPrimary,
        child: const CNSystemSymbol(
          'slider.horizontal.3',
          fallback: CupertinoIcons.slider_horizontal_3,
          size: 17,
        ),
      ),
    );
    final categories = Container(
      key: const ValueKey('media-category-group'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.sidebar,
        borderRadius: CNRadius.control,
      ),
      child: Wrap(
        alignment: windowsWorkspace ? WrapAlignment.end : WrapAlignment.start,
        spacing: 2,
        runSpacing: 2,
        children: [
          for (final category in MediaLibraryCategory.values)
            if (showWantedCategory || category != MediaLibraryCategory.wanted)
              _MediaOption(
                key: ValueKey('media-category-${category.name}'),
                label: category.label,
                selected: filter.category == category,
                prominent: true,
                windowsStatusHeight: windowsWorkspace ? height - 6 : null,
                onPressed: () => onChanged(filter.copyWith(category: category)),
              ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (windowsWorkspace)
          LayoutBuilder(
            builder: (context, constraints) {
              final inline =
                  constraints.maxWidth >= 680 && scaledFontSize <= 18;
              // The same Flex keeps the search field mounted as the row stacks.
              return Flex(
                direction: inline ? Axis.horizontal : Axis.vertical,
                mainAxisAlignment: inline
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.start,
                crossAxisAlignment: inline
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.end,
                spacing: inline ? 16 : 8,
                children: [
                  Flexible(
                    flex: inline ? 1 : 0,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: inline ? 1 : null,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: searchField,
                      ),
                    ),
                  ),
                  categories,
                ],
              );
            },
          )
        else if (combinedControls)
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final inline = constraints.maxWidth >= 480 * scale;
              return Flex(
                direction: inline ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: inline
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: inline ? 12 : 8,
                children: [
                  Flexible(flex: inline ? 1 : 0, child: searchField),
                  categories,
                ],
              );
            },
          )
        else ...[
          if (!showInlineControls)
            searchField
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
                if (constraints.maxWidth >= 360 * scale) {
                  return Row(
                    spacing: 8,
                    children: [
                      Expanded(child: searchField),
                      sort,
                      facets,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    searchField,
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [sort, facets],
                    ),
                  ],
                );
              },
            ),
          Align(alignment: AlignmentDirectional.centerStart, child: categories),
        ],
        if (showInlineControls && expanded)
          MediaLibraryFacets(
            index: index,
            filter: filter,
            onChanged: onChanged,
          ),
      ],
    );
  }
}

class MediaLibrarySortMenu extends StatelessWidget {
  const MediaLibrarySortMenu({
    super.key,
    required this.filter,
    required this.preferPersonalRating,
    required this.onChanged,
    this.labelHeight,
    this.style,
  });

  final MediaLibraryFilter filter;
  final bool preferPersonalRating;
  final ValueChanged<MediaLibraryFilter> onChanged;
  final double? labelHeight;
  final ButtonStyle? style;

  String _label(MediaLibrarySort sort) => sort == MediaLibrarySort.rating
      ? (preferPersonalRating ? tr('我的评分') : tr('评分'))
      : sort.label;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final height = labelHeight;
    return CNPopupMenuButton<MediaLibrarySort>(
      tooltip: trf('排序方式：{sort}', {'sort': _label(filter.sort)}),
      style:
          style ??
          (height == null
              ? null
              : IconButton.styleFrom(
                  minimumSize: Size.square(height),
                  fixedSize: Size.square(height),
                  padding: EdgeInsets.zero,
                  foregroundColor: palette.textSecondary,
                  shape: const RoundedRectangleBorder(
                    borderRadius: CNRadius.control,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )),
      icon: const CNSystemSymbol(
        'arrow.up.arrow.down',
        fallback: CupertinoIcons.arrow_up_arrow_down,
        size: 17,
      ),
      position: PopupMenuPosition.under,
      borderRadius: CNRadius.control,
      onSelected: (value) => onChanged(filter.copyWith(sort: value)),
      itemBuilder: (_) => [
        for (final option in MediaLibrarySort.values)
          CNCheckedMenuItem(
            key: ValueKey('media-sort-${option.name}'),
            value: option,
            checked: filter.sort == option,
            child: Text(_label(option)),
          ),
      ],
    );
  }
}

/// Desktop filter panel attached to its button in the library toolbar.
class MediaLibraryFilterPopover extends StatefulWidget {
  const MediaLibraryFilterPopover({
    super.key,
    required this.index,
    required this.filter,
    required this.onChanged,
    required this.onClear,
  });

  final MediaLibraryIndex index;
  final MediaLibraryFilter filter;
  final ValueChanged<MediaLibraryFilter> onChanged;
  final VoidCallback onClear;

  @override
  State<MediaLibraryFilterPopover> createState() =>
      _MediaLibraryFilterPopoverState();
}

class _MediaLibraryFilterPopoverState extends State<MediaLibraryFilterPopover> {
  final _menu = MenuController();
  final _buttonFocus = FocusNode(debugLabel: 'Media library filters');
  final _popoverFocus = FocusScopeNode(
    debugLabel: 'Media library filter popover',
  );

  void _focusPopover() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isOpen) _popoverFocus.requestScopeFocus();
    });
  }

  void _dismiss() {
    _menu.close();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_menu.isOpen) _buttonFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _popoverFocus.dispose();
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: _menu,
    childFocusNode: _buttonFocus,
    onOpen: _focusPopover,
    builder: (context, controller, child) {
      final count = widget.filter.conditionCount;
      return IconButton(
        key: const ValueKey('media-toggle-filters'),
        focusNode: _buttonFocus,
        tooltip: _filterLabel(count),
        isSelected: controller.isOpen,
        style: LibraryWindowToolbar.buttonStyle(
          context,
          active: controller.isOpen || count > 0,
        ),
        icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 16),
        onPressed: () {
          if (controller.isOpen) {
            _dismiss();
          } else {
            controller.open();
          }
        },
      );
    },
    overlayBuilder: (context, info) {
      const margin = 12.0;
      final width = math.min(
        460.0,
        math.max(0.0, info.overlaySize.width - 2 * margin),
      );
      final top = info.anchorRect.bottom + 8;
      final maxLeft = info.overlaySize.width - margin - width;
      final left = math.max(
        margin,
        math.min(info.anchorRect.right - width, maxLeft),
      );
      final palette = CNPalette.of(context);
      return Positioned(
        left: left,
        top: top,
        width: width,
        child: TapRegion(
          groupId: info.tapRegionGroupId,
          onTapOutside: (_) => _menu.close(),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
            },
            child: FocusScope(
              node: _popoverFocus,
              child: Material(
                key: const ValueKey('media-filter-popover'),
                color: palette.surfaceElevated,
                elevation: 2,
                shadowColor: Colors.black12,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: palette.separator),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      0.0,
                      info.overlaySize.height - top - margin,
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr('筛选'),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton(
                              key: const ValueKey('media-clear-filters'),
                              onPressed: widget.filter.conditionCount == 0
                                  ? null
                                  : widget.onClear,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(tr('清除筛选')),
                            ),
                          ],
                        ),
                        MediaLibraryFacets(
                          index: widget.index,
                          filter: widget.filter,
                          onChanged: widget.onChanged,
                          expandInline: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class MediaLibraryFacets extends StatefulWidget {
  const MediaLibraryFacets({
    super.key,
    required this.index,
    required this.filter,
    required this.onChanged,
    this.expandInline = false,
  });

  final MediaLibraryIndex index;
  final MediaLibraryFilter filter;
  final ValueChanged<MediaLibraryFilter> onChanged;
  final bool expandInline;

  @override
  State<MediaLibraryFacets> createState() => _MediaLibraryFacetsState();
}

class _MediaLibraryFacetsState extends State<MediaLibraryFacets> {
  bool _allTags = false;
  bool _allYears = false;

  MediaLibraryIndex get index => widget.index;
  MediaLibraryFilter get filter => widget.filter;
  ValueChanged<MediaLibraryFilter> get onChanged => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final shownTags = (_allTags ? index.tags : index.tags.take(8)).toSet();
    if (filter.tag case final String tag when tag.isNotEmpty) {
      shownTags.add(tag);
    }
    final shownYears = (_allYears ? index.years : index.years.take(6)).toSet();
    if (filter.year case final int year when year != 0) shownYears.add(year);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _MediaFilterRow(
          label: tr('题材'),
          children: [
            _MediaOption(
              label: tr('全部'),
              selected: filter.tag == null,
              onPressed: () => onChanged(filter.copyWith(clearTag: true)),
            ),
            for (final tag in shownTags)
              _MediaOption(
                key: ValueKey('media-tag-$tag'),
                label: tag,
                selected: filter.tag == tag,
                onPressed: () => onChanged(filter.copyWith(tag: tag)),
              ),
            if (index.unlabelledTags > 0 || filter.tag == '')
              _MediaOption(
                label: tr('未标注'),
                selected: filter.tag == '',
                onPressed: () => onChanged(filter.copyWith(tag: '')),
              ),
            if (index.tags.length > 8)
              _MediaOption(
                key: const ValueKey('media-more-tags'),
                label: _allTags ? tr('收起') : tr('更多…'),
                selected: false,
                onPressed: widget.expandInline
                    ? () => setState(() => _allTags = !_allTags)
                    : () => _chooseTag(context),
              ),
          ],
        ),
        if (index.hasPublicationStatus || filter.status != null)
          _MediaFilterRow(
            label: tr('连载'),
            children: [
              _MediaOption(
                label: tr('全部'),
                selected: filter.status == null,
                onPressed: () => onChanged(filter.copyWith(clearStatus: true)),
              ),
              for (final status in [
                PublicationStatus.ongoing,
                PublicationStatus.completed,
                PublicationStatus.unknown,
              ])
                _MediaOption(
                  key: ValueKey('media-status-${status.name}'),
                  label: status == PublicationStatus.unknown
                      ? tr('未标注')
                      : status.label,
                  selected: filter.status == status,
                  onPressed: () => onChanged(filter.copyWith(status: status)),
                ),
            ],
          ),
        _MediaFilterRow(
          label: tr('年份'),
          children: [
            _MediaOption(
              label: tr('全部'),
              selected: filter.year == null,
              onPressed: () => onChanged(filter.copyWith(clearYear: true)),
            ),
            for (final year in shownYears)
              _MediaOption(
                key: ValueKey('media-year-$year'),
                label: '$year',
                selected: filter.year == year,
                onPressed: () => onChanged(filter.copyWith(year: year)),
              ),
            if (index.unlabelledYears > 0 || filter.year == 0)
              _MediaOption(
                key: const ValueKey('media-year-unknown'),
                label: tr('未标注'),
                selected: filter.year == 0,
                onPressed: () => onChanged(filter.copyWith(year: 0)),
              ),
            if (index.years.length > 6)
              _MediaOption(
                key: const ValueKey('media-more-years'),
                label: _allYears ? tr('收起') : tr('更多…'),
                selected: false,
                onPressed: widget.expandInline
                    ? () => setState(() => _allYears = !_allYears)
                    : () => _chooseYear(context),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _chooseTag(BuildContext context) async {
    final tag = await _chooseFacet<String>(
      context,
      title: tr('选择题材'),
      values: index.tags,
      label: (value) => value,
      count: (value) => index.tagCounts[value]!,
      selected: filter.tag,
    );
    if (context.mounted && tag != null) onChanged(filter.copyWith(tag: tag));
  }

  Future<void> _chooseYear(BuildContext context) async {
    final year = await _chooseFacet<int>(
      context,
      title: tr('选择出版年份'),
      values: index.years,
      label: (value) => '$value',
      count: (value) => index.yearCounts[value]!,
      selected: filter.year,
    );
    if (context.mounted && year != null) onChanged(filter.copyWith(year: year));
  }
}

class _MediaFilterRow extends StatelessWidget {
  const _MediaFilterRow({required this.label, required this.children});
  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final touch = CNTheme.usesTouchLayout(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 44 * scale,
          height: touch ? 44 : 30 + (scale - 1) * 12,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: CNPalette.of(context).textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        Expanded(child: Wrap(spacing: 4, runSpacing: 3, children: children)),
      ],
    );
  }
}

class _MediaOption extends StatelessWidget {
  const _MediaOption({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.prominent = false,
    this.windowsStatusHeight,
  });
  final String label;
  final bool selected, prominent;
  final double? windowsStatusHeight;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Tooltip(
      message: label,
      child: Semantics(
        selected: selected,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: selected ? palette.accent : palette.textPrimary,
            backgroundColor: selected
                ? palette.accent.withValues(alpha: palette.dark ? .16 : .08)
                : Colors.transparent,
            padding: EdgeInsets.symmetric(
              horizontal: prominent ? 12 : 9,
              vertical: 6,
            ),
            minimumSize: Size(
              36,
              windowsStatusHeight ??
                  (CNTheme.usesTouchLayout(context) ? 44 : 30),
            ),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
            textStyle: windowsStatusHeight == null
                ? CNTheme.withSystemFont(
                    TextStyle(
                      fontSize: prominent ? 14 : 12,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  )
                : CNTheme.withWindowsWorkspaceFont(
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
                  ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
    );
  }
}

Future<T?> _chooseFacet<T>(
  BuildContext context, {
  required String title,
  required List<T> values,
  required String Function(T) label,
  required int Function(T) count,
  T? selected,
}) => showDialog<T>(
  context: context,
  builder: (context) => CNDialog(
    title: Text(title),
    scrollable: false,
    content: SizedBox(
      width: 420,
      height: (MediaQuery.sizeOf(context).height * .5).clamp(120.0, 420.0),
      child: ListView.builder(
        itemCount: values.length,
        itemBuilder: (context, index) {
          final value = values[index];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label(value)),
            subtitle: Text(trf('{count} 部作品', {'count': count(value)})),
            trailing: value == selected
                ? const Icon(CupertinoIcons.check_mark, size: 18)
                : null,
            onTap: () => Navigator.pop(context, value),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
    ],
  ),
);
