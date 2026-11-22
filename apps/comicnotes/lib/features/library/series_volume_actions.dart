import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_macos_chrome.dart';
import 'series_volume_groups.dart';

ButtonStyle seriesVolumeTouchStyle(BuildContext context, {Color? foreground}) =>
    CNCompactWindowToolbar.buttonStyle(
      context,
      foregroundColor: foreground,
    ).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.square(44)),
      fixedSize: const WidgetStatePropertyAll(Size.square(44)),
    );

ButtonStyle seriesReadingMenuStyle(BuildContext context) {
  final palette = CNPalette.of(context);
  final size = CNTheme.usesTouchLayout(context) ? 44.0 : 28.0;
  return IconButton.styleFrom(
    minimumSize: Size.square(size),
    padding: const EdgeInsets.symmetric(horizontal: CNSpace.xxs),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
    foregroundColor: palette.textSecondary,
    backgroundColor: Colors.transparent,
    shape: const RoundedRectangleBorder(borderRadius: CNRadius.card),
    splashFactory: NoSplash.splashFactory,
  ).copyWith(
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.hovered)
          ? palette.hover
          : Colors.transparent,
    ),
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: palette.accent)
          : BorderSide.none,
    ),
  );
}

class SeriesReadingRailMenu extends StatelessWidget {
  const SeriesReadingRailMenu({
    super.key,
    required this.size,
    required this.groups,
    required this.activeGroup,
    required this.onSizeSelected,
    required this.onGroupSelected,
  });

  final SeriesReadingRailSize size;
  final List<SeriesVolumeGroup> groups;
  final int activeGroup;
  final ValueChanged<SeriesReadingRailSize> onSizeSelected;
  final ValueChanged<int> onGroupSelected;

  static String _label(SeriesReadingRailSize size) => switch (size) {
    SeriesReadingRailSize.followPageSize => '跟随卷册分页',
    SeriesReadingRailSize.ten => '每组 10 卷',
    SeriesReadingRailSize.twenty => '每组 20 卷',
    SeriesReadingRailSize.all => '全部显示',
  };

  @override
  Widget build(BuildContext context) {
    return CNPopupMenuButton<VoidCallback>(
      tooltip: '卷册数量与范围',
      position: PopupMenuPosition.under,
      style: seriesReadingMenuStyle(context),
      onSelected: (select) => select(),
      itemBuilder: (_) => [
        for (final option in SeriesReadingRailSize.values)
          CNCheckedMenuItem(
            value: () => onSizeSelected(option),
            checked: option == size,
            child: Text(_label(option)),
          ),
        if (groups.length > 1) ...[
          const PopupMenuDivider(),
          for (final (index, group) in groups.indexed)
            CNCheckedMenuItem(
              value: () => onGroupSelected(index),
              checked: index == activeGroup,
              child: Text(group.label),
            ),
        ],
      ],
      icon: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          Flexible(
            child: Text(
              groups.isEmpty ? '全部' : groups[activeGroup].label,
              key: const ValueKey('series-cinematic-page-range'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CNTypography.caption.copyWith(
                color: CNPalette.of(context).textSecondary,
              ),
            ),
          ),
          const Icon(CupertinoIcons.chevron_down, size: 8),
        ],
      ),
    );
  }
}

class SeriesVolumeActions<T> extends StatelessWidget {
  const SeriesVolumeActions({
    super.key,
    required this.sortItems,
    required this.onSort,
    this.onShowChapters,
  });

  final PopupMenuItemBuilder<T> sortItems;
  final PopupMenuItemSelected<T>? onSort;
  final VoidCallback? onShowChapters;

  @override
  Widget build(BuildContext context) {
    final showChapters = onShowChapters;
    final sort = onSort;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showChapters != null) _chaptersButton(context, showChapters),
        if (showChapters != null && sort != null) const SizedBox(width: 4),
        if (sort != null)
          SeriesVolumeMenuButton<T>(
            key: const ValueKey('series-volume-sort-menu'),
            tooltip: '卷册排序',
            symbol: 'arrow.up.arrow.down',
            icon: CupertinoIcons.arrow_up_arrow_down,
            itemBuilder: sortItems,
            onSelected: sort,
          ),
      ],
    );
  }

  Widget _chaptersButton(BuildContext context, VoidCallback showChapters) {
    const key = ValueKey('series-chapters-action');
    const glyph = CNSystemSymbol(
      'list.bullet.rectangle',
      fallback: CupertinoIcons.list_bullet_below_rectangle,
      size: 20,
    );
    final mac = usesDesktopLibraryChrome(context);
    final touch = CNTheme.usesTouchLayout(context);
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
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: mac ? const TextStyle(fontSize: 13) : null,
          shape: mac ? macLibraryControlShape : null,
          splashFactory: mac ? NoSplash.splashFactory : null,
          foregroundColor: mac ? CNPalette.of(context).textSecondary : null,
        ).copyWith(side: mac ? macLibraryFocusSide(context) : null),
        icon: glyph,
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
      icon: glyph,
    );
  }
}

class SeriesVolumeMenuButton<T> extends StatelessWidget {
  const SeriesVolumeMenuButton({
    super.key,
    required this.tooltip,
    required this.icon,
    this.symbol,
    required this.itemBuilder,
    required this.onSelected,
    this.initialValue,
  });

  final String tooltip;
  final IconData icon;
  final String? symbol;
  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T> onSelected;
  final T? initialValue;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final touch = CNTheme.usesTouchLayout(context);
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
      icon: symbol == null
          ? Icon(icon, size: 20)
          : CNSystemSymbol(symbol!, fallback: icon, size: 20),
      onSelected: onSelected,
      itemBuilder: itemBuilder,
    );
  }
}
