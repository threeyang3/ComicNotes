import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'media_library_filter.dart';
import 'publication_status.dart';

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
  });

  final MediaLibraryIndex index;
  final MediaLibraryFilter filter;
  final TextEditingController search;
  final bool expanded, preferPersonalRating;
  final ValueChanged<MediaLibraryFilter> onChanged;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final shownTags = index.tags.take(8).toSet();
    if (filter.tag case final String tag when tag.isNotEmpty) {
      shownTags.add(tag);
    }
    final shownYears = index.years.take(6).toSet();
    if (filter.year case final int year when year != 0) shownYears.add(year);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final controlHeight = touch ? 44.0 : 38.0;
    final height =
        controlHeight + MediaQuery.textScalerOf(context).scale(13) - 13;
    final facetCount = [filter.tag, filter.status, filter.year].nonNulls.length;
    String sortLabel(MediaLibrarySort sort) => sort == MediaLibrarySort.rating
        ? (preferPersonalRating ? '我的评分' : '评分')
        : sort.label;

    final searchField = TextField(
      key: const ValueKey('media-search'),
      controller: search,
      maxLength: 256,
      onChanged: (value) => onChanged(filter.copyWith(query: value)),
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: '搜索标题、作者或题材',
        counterText: '',
        isDense: true,
        constraints: BoxConstraints(minHeight: height),
        contentPadding: const EdgeInsets.symmetric(vertical: 9),
        prefixIconConstraints: BoxConstraints.tightFor(
          width: 36,
          height: height,
        ),
        prefixIcon: const Icon(CupertinoIcons.search, size: 16),
        suffixIconConstraints: BoxConstraints.tightFor(
          width: 36,
          height: height,
        ),
        suffixIcon: filter.query.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                onPressed: () {
                  search.clear();
                  onChanged(filter.copyWith(query: ''));
                },
                icon: const Icon(CupertinoIcons.clear_circled_solid, size: 16),
              ),
        filled: true,
        fillColor: palette.surfaceElevated,
      ),
    );
    final sort = CNPopupMenuButton<MediaLibrarySort>(
      key: const ValueKey('media-sort'),
      tooltip: '排序方式',
      position: PopupMenuPosition.under,
      borderRadius: CNRadius.control,
      onSelected: (value) => onChanged(filter.copyWith(sort: value)),
      itemBuilder: (_) => [
        for (final option in MediaLibrarySort.values)
          CNCheckedMenuItem(
            key: ValueKey('media-sort-${option.name}'),
            value: option,
            checked: filter.sort == option,
            child: Text(sortLabel(option)),
          ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                CupertinoIcons.arrow_up_arrow_down,
                size: 14,
                color: palette.textSecondary,
              ),
              Text(
                sortLabel(filter.sort),
                style: const TextStyle(fontSize: 13),
              ),
              Icon(
                CupertinoIcons.chevron_down,
                size: 10,
                color: palette.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
    final facets = TextButton.icon(
      key: const ValueKey('media-toggle-filters'),
      onPressed: onToggleExpanded,
      icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 16),
      label: Text(facetCount == 0 ? '筛选' : '筛选 ($facetCount)'),
      style: TextButton.styleFrom(
        minimumSize: Size(0, height),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: expanded || facetCount > 0
            ? palette.accent
            : palette.textPrimary,
        backgroundColor: expanded ? palette.selected : null,
        shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 13),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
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
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final category in MediaLibraryCategory.values)
              _MediaOption(
                key: ValueKey('media-category-${category.name}'),
                label: category.label,
                selected: filter.category == category,
                prominent: true,
                onPressed: () => onChanged(filter.copyWith(category: category)),
              ),
          ],
        ),
        if (expanded) ...[
          _MediaFilterRow(
            label: '题材',
            children: [
              _MediaOption(
                label: '全部',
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
                  label: '未标注',
                  selected: filter.tag == '',
                  onPressed: () => onChanged(filter.copyWith(tag: '')),
                ),
              if (index.tags.length > 8)
                _MediaOption(
                  key: const ValueKey('media-more-tags'),
                  label: '更多…',
                  selected: false,
                  onPressed: () => _chooseTag(context),
                ),
            ],
          ),
          _MediaFilterRow(
            label: '连载',
            children: [
              _MediaOption(
                label: '全部',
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
                      ? '未标注'
                      : status.label,
                  selected: filter.status == status,
                  onPressed: () => onChanged(filter.copyWith(status: status)),
                ),
            ],
          ),
          _MediaFilterRow(
            label: '年份',
            children: [
              _MediaOption(
                label: '全部',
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
                  label: '未标注',
                  selected: filter.year == 0,
                  onPressed: () => onChanged(filter.copyWith(year: 0)),
                ),
              if (index.years.length > 6)
                _MediaOption(
                  label: '更多…',
                  selected: false,
                  onPressed: () => _chooseYear(context),
                ),
            ],
          ),
        ],
        Divider(height: 1, color: palette.separator),
      ],
    );
  }

  Future<void> _chooseTag(BuildContext context) async {
    final tag = await _chooseFacet<String>(
      context,
      title: '选择题材',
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
      title: '选择出版年份',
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
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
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
  });
  final String label;
  final bool selected, prominent;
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
              Theme.of(context).platform == TargetPlatform.iOS ? 44 : 30,
            ),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
            textStyle: TextStyle(
              fontSize: prominent ? 14 : 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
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
            subtitle: Text('${count(value)} 部作品'),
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
        child: const Text('取消'),
      ),
    ],
  ),
);
