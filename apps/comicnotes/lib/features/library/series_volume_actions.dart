import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'library_macos_chrome.dart';

ButtonStyle seriesVolumeTouchStyle(BuildContext context, {Color? foreground}) =>
    CNCompactWindowToolbar.buttonStyle(
      context,
      foregroundColor: foreground,
    ).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.square(44)),
      fixedSize: const WidgetStatePropertyAll(Size.square(44)),
    );

class SeriesVolumeActions<T> extends StatelessWidget {
  const SeriesVolumeActions({
    super.key,
    required this.sortItems,
    required this.onSort,
    this.onShowChapters,
  });

  final PopupMenuItemBuilder<T> sortItems;
  final PopupMenuItemSelected<T> onSort;
  final VoidCallback? onShowChapters;

  @override
  Widget build(BuildContext context) {
    final showChapters = onShowChapters;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showChapters != null) ...[
          _chaptersButton(context, showChapters),
          const SizedBox(width: 4),
        ],
        SeriesVolumeMenuButton<T>(
          key: const ValueKey('series-volume-sort-menu'),
          tooltip: '卷册排序',
          icon: CupertinoIcons.arrow_up_arrow_down,
          itemBuilder: sortItems,
          onSelected: onSort,
        ),
      ],
    );
  }

  Widget _chaptersButton(BuildContext context, VoidCallback showChapters) {
    const key = ValueKey('series-chapters-action');
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    // Use a labelled tooltip when the text button would crowd the toolbar.
    final showLabel =
        !touch &&
        MediaQuery.sizeOf(context).width >= 1100 &&
        MediaQuery.textScalerOf(context).scale(13) <= 17;
    if (showLabel) {
      return TextButton.icon(
        key: key,
        onPressed: showChapters,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: mac ? const TextStyle(fontSize: 13) : null,
          shape: mac ? macLibraryControlShape : null,
          splashFactory: mac ? NoSplash.splashFactory : null,
          foregroundColor: mac ? CNPalette.of(context).textSecondary : null,
        ).copyWith(side: mac ? macLibraryFocusSide(context) : null),
        icon: const Icon(CupertinoIcons.book, size: 16),
        label: const Text('聚合目录'),
      );
    }
    return IconButton(
      key: key,
      tooltip: '聚合目录',
      onPressed: showChapters,
      style: mac
          ? macLibraryIconStyle(context, size: const Size.square(32))
          : touch
          ? seriesVolumeTouchStyle(context)
          : CNCompactWindowToolbar.buttonStyle(context),
      icon: const Icon(CupertinoIcons.book, size: 17),
    );
  }
}

class SeriesVolumeMenuButton<T> extends StatelessWidget {
  const SeriesVolumeMenuButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.itemBuilder,
    required this.onSelected,
    this.initialValue,
  });

  final String tooltip;
  final IconData icon;
  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T> onSelected;
  final T? initialValue;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    return CNPopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: initialValue,
      padding: EdgeInsets.zero,
      position: mac || touch ? PopupMenuPosition.under : null,
      style: mac
          ? macLibraryIconStyle(context, size: const Size.square(32))
          : touch
          ? seriesVolumeTouchStyle(context)
          : IconButton.styleFrom(
              fixedSize: const Size.square(32),
              minimumSize: const Size.square(32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: Colors.transparent,
              foregroundColor: palette.textSecondary,
              hoverColor: palette.hover,
            ),
      icon: Icon(icon, size: 16),
      onSelected: onSelected,
      itemBuilder: itemBuilder,
    );
  }
}
