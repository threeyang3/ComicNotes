import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';

import 'author_filter.dart';

/// Shared by the desktop library, shelf picker and iPad library. Candidates
/// are collected only when the chooser opens, never from comic file contents.
class LibraryAuthorFilterButton extends StatelessWidget {
  const LibraryAuthorFilterButton({
    super.key,
    required this.filter,
    required this.series,
    required this.onChanged,
  });

  final LibraryAuthorFilter filter;
  final Iterable<Series> series;
  final ValueChanged<LibraryAuthorFilter>? onChanged;

  @override
  Widget build(BuildContext context) {
    final label = filter.isAll
        ? '全部作者'
        : filter.keys.length == 1
        ? filter.keys.single.isEmpty
              ? '未填写作者'
              : series
                        .where((item) => filter.includes(item))
                        .firstOrNull
                        ?.author
                        ?.trim() ??
                    filter.keys.single
        : '作者：${filter.keys.length} 项';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '筛选作者',
          child: TextButton.icon(
            onPressed: onChanged == null
                ? null
                : () async {
                    final result = await showDialog<LibraryAuthorFilter>(
                      context: context,
                      builder: (_) => _AuthorFilterDialog(
                        initial: filter,
                        options: libraryAuthorOptions(series),
                      ),
                    );
                    if (context.mounted && result != null) {
                      onChanged?.call(result);
                    }
                  },
            icon: const Icon(Icons.person_outline, size: 16),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
        if (!filter.isAll)
          IconButton(
            tooltip: '清除作者筛选',
            visualDensity: VisualDensity.compact,
            onPressed: onChanged == null
                ? null
                : () => onChanged!(const LibraryAuthorFilter.all()),
            icon: const Icon(Icons.close, size: 16),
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
          label: key.isEmpty ? '未填写作者' : key,
          seriesCount: 0,
        ),
  ];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final options = _options
        .where((item) => libraryAuthorKey(item.label).contains(_query))
        .toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('author-filter-content'),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '筛选作者',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            key: const ValueKey('author-filter-search'),
                            decoration: const InputDecoration(
                              labelText: '查找作者',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (value) => setState(
                              () => _query = libraryAuthorKey(value),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _selected.isEmpty
                                ? '显示全部作者；可多选。'
                                : '已选 ${_selected.length} 项；同一系列只计数一次。',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (options.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('没有匹配的作者。'),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: options.length,
                      itemBuilder: (context, index) {
                        final option = options[index];
                        return CheckboxListTile(
                          key: ValueKey('author-option:${option.key}'),
                          value: _selected.contains(option.key),
                          title: Text(option.label),
                          subtitle: Text('${option.seriesCount} 个系列'),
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
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => setState(_selected.clear),
                    child: const Text('清空选择'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    key: const ValueKey('author-filter-apply'),
                    onPressed: () =>
                        Navigator.pop(context, LibraryAuthorFilter(_selected)),
                    child: const Text('应用筛选'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
