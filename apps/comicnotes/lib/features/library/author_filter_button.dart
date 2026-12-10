import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'author_filter.dart';

Future<LibraryAuthorFilter?> showLibraryAuthorFilter(
  BuildContext context, {
  required LibraryAuthorFilter initial,
  required List<LibraryAuthorOption> options,
}) => showDialog<LibraryAuthorFilter>(
  context: context,
  builder: (_) => _AuthorFilterDialog(initial: initial, options: options),
);

/// Shared by the desktop library, shelf picker and iPad library. Candidates
/// are collected only when the chooser opens, never from comic file contents.
class LibraryAuthorFilterButton extends StatelessWidget {
  const LibraryAuthorFilterButton({
    super.key,
    required this.filter,
    required this.series,
    required this.onChanged,
    this.compact = false,
  });

  final LibraryAuthorFilter filter;
  final Iterable<Series> series;
  final ValueChanged<LibraryAuthorFilter>? onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = filter.isAll
        ? tr('全部作者')
        : filter.keys.length == 1
        ? filter.keys.single.isEmpty
              ? tr('未填写作者')
              : series
                        .where((item) => filter.includes(item))
                        .firstOrNull
                        ?.author
                        ?.trim() ??
                    filter.keys.single
        : trf('作者：{count} 项', {'count': filter.keys.length});
    final palette = CNPalette.of(context);
    final color = filter.isAll ? palette.textSecondary : palette.accent;
    Future<void> choose() async {
      final result = await showLibraryAuthorFilter(
        context,
        initial: filter,
        options: libraryAuthorOptions(series),
      );
      if (context.mounted && result != null) onChanged?.call(result);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          Semantics(
            value: label,
            child: IconButton(
              tooltip: tr('筛选作者'),
              style:
                  CNCompactWindowToolbar.buttonStyle(
                    context,
                    foregroundColor: color,
                  ).copyWith(
                    backgroundColor: filter.isAll
                        ? null
                        : WidgetStatePropertyAll(palette.selected),
                  ),
              onPressed: onChanged == null ? null : choose,
              icon: const Icon(CupertinoIcons.person, size: 16),
            ),
          )
        else
          Tooltip(
            message: tr('筛选作者'),
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: color),
              onPressed: onChanged == null ? null : choose,
              icon: const Icon(CupertinoIcons.person, size: 16),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        if (!filter.isAll)
          IconButton(
            tooltip: tr('清除作者筛选'),
            style: compact ? CNCompactWindowToolbar.buttonStyle(context) : null,
            visualDensity: VisualDensity.compact,
            onPressed: onChanged == null
                ? null
                : () => onChanged!(const LibraryAuthorFilter.all()),
            icon: const Icon(CupertinoIcons.xmark, size: 16),
          ),
      ],
    );
  }
}

class _AuthorFilterDialog extends StatefulWidget {
  const _AuthorFilterDialog({required this.initial, required this.options});
  final LibraryAuthorFilter initial;
  final List<LibraryAuthorOption> options;

  @override
  State<_AuthorFilterDialog> createState() => _AuthorFilterDialogState();
}

class _AuthorFilterDialogState extends State<_AuthorFilterDialog> {
  late final _selected = {...widget.initial.keys};
  // Keep an unavailable selection visible and removable after a catalog edit.
  late final _options = [
    ...widget.options,
    for (final key in _selected)
      if (!widget.options.any((item) => item.key == key))
        LibraryAuthorOption(
          key: key,
          label: key.isEmpty ? tr('未填写作者') : key,
          seriesCount: 0,
        ),
  ];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final options = _options
        .where((item) => libraryAuthorKey(item.label).contains(_query))
        .toList();
    final indices = {
      for (final (index, option) in options.indexed)
        'author-option:${option.key}': index,
    };
    return CNDialog(
      title: Text(tr('筛选作者')),
      maxWidth: 460,
      constraints: const BoxConstraints(maxWidth: 460, maxHeight: 600),
      scrollable: false,
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 460,
        height: 470,
        child: CustomScrollView(
          key: const ValueKey('author-filter-content'),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const ValueKey('author-filter-search'),
                      decoration: InputDecoration(
                        labelText: tr('查找作者'),
                        prefixIcon: const Icon(CupertinoIcons.search),
                      ),
                      onChanged: (value) =>
                          setState(() => _query = libraryAuthorKey(value)),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _selected.isEmpty
                          ? tr('显示全部作者；可多选。')
                          : trf('已选 {count} 项；同一系列只计数一次。', {
                              'count': _selected.length,
                            }),
                    ),
                  ],
                ),
              ),
            ),
            if (options.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(tr('没有匹配的作者。')),
                ),
              )
            else
              SliverList.builder(
                itemCount: options.length,
                findChildIndexCallback: (key) =>
                    key is ValueKey<String> ? indices[key.value] : null,
                itemBuilder: (context, index) {
                  final option = options[index];
                  return CNCheckboxListTile(
                    key: ValueKey('author-option:${option.key}'),
                    value: _selected.contains(option.key),
                    title: Text(option.label),
                    subtitle: Text(
                      trf('{count} 个系列', {'count': option.seriesCount}),
                    ),
                    onChanged: (selected) => setState(() {
                      selected == true
                          ? _selected.add(option.key)
                          : _selected.remove(option.key);
                    }),
                  );
                },
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(_selected.clear),
          child: Text(tr('清空选择')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          key: const ValueKey('author-filter-apply'),
          onPressed: () =>
              Navigator.pop(context, LibraryAuthorFilter(_selected)),
          child: Text(tr('应用筛选')),
        ),
      ],
    );
  }
}
