import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'library_macos_chrome.dart';

// These identities are already emitted by the series-detail toolbar. Keeping
// the compatibility boundary here avoids interpreting enum names or translated
// labels, and preserves the exact current-edition callback from the parent.
const seriesVolumeActionsKey = ValueKey('series-volume-actions');
const seriesChaptersLegacyItemKey = ValueKey('series-chapters-menu-item');

typedef SeriesVolumeActionPartition<T> = ({
  List<PopupMenuEntry<T>> sorting,
  PopupMenuItem<T>? chapters,
});

/// The series toolbar used to declare navigation alongside its sort options.
/// Consume that stable navigation slot as a standalone control, never as a
/// sort setting. This adapter is local to the series toolbar, not global menus.
SeriesVolumeActionPartition<T> partitionSeriesVolumeActions<T>(
  List<PopupMenuEntry<T>> entries,
) {
  final sorting = <PopupMenuEntry<T>>[];
  PopupMenuItem<T>? chapters;
  for (final entry in entries) {
    if (entry.key == seriesChaptersLegacyItemKey && entry is PopupMenuItem<T>) {
      // Ambiguous declarations must not pick a random target.
      if (chapters != null) throw StateError('重复的聚合目录入口');
      chapters = entry;
    } else if (entry is! PopupMenuDivider ||
        sorting.isNotEmpty && sorting.last is! PopupMenuDivider) {
      sorting.add(entry);
    }
  }
  while (sorting.isNotEmpty && sorting.last is PopupMenuDivider) {
    sorting.removeLast();
  }
  return (sorting: List.unmodifiable(sorting), chapters: chapters);
}

class SeriesVolumeActionButtons<T> extends StatelessWidget {
  const SeriesVolumeActionButtons({
    super.key,
    required this.entries,
    required this.onSelected,
    required this.sortButton,
    required this.enabled,
  });
  final List<PopupMenuEntry<T>> entries;
  final PopupMenuItemSelected<T> onSelected;
  final Widget Function(List<PopupMenuEntry<T>>) sortButton;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final mac = usesMacLibraryChrome(context);
    final split = partitionSeriesVolumeActions(entries);
    final navigation = split.chapters;
    void openChapters() {
      if (!enabled || navigation == null || !navigation.enabled) return;
      final value = navigation.value;
      if (value == null) return;
      navigation.onTap?.call();
      onSelected(value);
    }

    // On narrow detail panes use a labelled tooltip rather than adding another
    // long text button to the already bounded volume controls row.
    final showLabel =
        MediaQuery.sizeOf(context).width >= 1100 &&
        MediaQuery.textScalerOf(context).scale(13) <= 17;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (navigation != null) ...[
          if (showLabel)
            TextButton.icon(
              key: const ValueKey('series-chapters-action'),
              onPressed: enabled && navigation.enabled ? openChapters : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: mac ? const TextStyle(fontSize: 13) : null,
                shape: mac ? macLibraryControlShape : null,
                splashFactory: mac ? NoSplash.splashFactory : null,
                foregroundColor: mac
                    ? CNPalette.of(context).textSecondary
                    : null,
              ).copyWith(side: mac ? macLibraryFocusSide(context) : null),
              icon: const Icon(CupertinoIcons.book, size: 16),
              label: const Text('聚合目录'),
            )
          else
            IconButton(
              key: const ValueKey('series-chapters-action'),
              tooltip: '聚合目录',
              onPressed: enabled && navigation.enabled ? openChapters : null,
              style: mac
                  ? macLibraryIconStyle(context, size: const Size.square(32))
                  : CNCompactWindowToolbar.buttonStyle(context),
              icon: const Icon(CupertinoIcons.book, size: 17),
            ),
          const SizedBox(width: 4),
        ],
        sortButton(split.sorting),
      ],
    );
  }
}
