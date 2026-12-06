import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'series_volume_editions.dart';

/// Whole editions are single actions even when their files have many tags.
class SeriesEditionChoices extends StatelessWidget {
  const SeriesEditionChoices({
    super.key,
    required this.catalog,
    required this.selected,
    required this.onChanged,
  });

  final SeriesEditionCatalog catalog;
  final SeriesEditionFilter selected;
  final ValueChanged<SeriesEditionFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final groups = catalog.groups;
    if (groups.length < 2) return const SizedBox.shrink();
    const limit = 3;
    final visible = groups.take(limit).toList();
    if (selected.selectsEdition &&
        catalog.counts.containsKey(selected) &&
        !visible.contains(selected)) {
      visible[visible.length - 1] = selected;
    }
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    Widget button(SeriesEditionFilter group) {
      final active = selected == group;
      return Semantics(
        selected: active,
        child: OutlinedButton(
          key: ValueKey(('edition-choice', group)),
          style: OutlinedButton.styleFrom(
            backgroundColor: active ? palette.selected : Colors.transparent,
            foregroundColor: active ? palette.accent : palette.textSecondary,
            side: BorderSide(
              color: active ? palette.accent : palette.separator,
            ),
            shape: RoundedRectangleBorder(borderRadius: CNRadius.control),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: Size(0, touch ? 44 : 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () => onChanged(group),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active) ...[
                const Icon(CupertinoIcons.check_mark, size: 13),
                const SizedBox(width: 5),
              ],
              Flexible(child: Text(group.label)),
              if (catalog.counts[group] case final count?) ...[
                const SizedBox(width: 8),
                Text(
                  '$count 个文件',
                  style: CNTypography.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: CNSpace.sm),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '版本',
            style: CNTypography.caption.copyWith(color: palette.textSecondary),
          ),
          for (final group in visible) button(group),
          if (groups.length > limit)
            TextButton(
              onPressed: () async {
                final group = await showDialog<SeriesEditionFilter>(
                  context: context,
                  builder: (context) => CNDialog(
                    title: const Text('选择版本'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final group in groups)
                          ListTile(
                            selected: group == selected,
                            title: Text(group.label),
                            subtitle: Text('${catalog.counts[group]} 个文件'),
                            trailing: group == selected
                                ? const Icon(CupertinoIcons.check_mark)
                                : null,
                            onTap: () => Navigator.pop(context, group),
                          ),
                      ],
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                );
                if (context.mounted && group != null) onChanged(group);
              },
              child: const Text('更多版本…'),
            ),
          button(const SeriesEditionFilter.all()),
        ],
      ),
    );
  }
}
