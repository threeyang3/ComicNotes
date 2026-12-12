import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'library_macos_chrome.dart';
import 'series_detail_header.dart';

/// Reading actions and progress anchored below the desktop series poster.
class SeriesPortraitDock extends StatelessWidget {
  const SeriesPortraitDock({
    super.key,
    required this.primaryLabel,
    this.onPrimary,
    this.primaryUnavailable = false,
    this.wantToRead = false,
    this.onToggleWantToRead,
    this.inShelf = false,
    this.buildShelves,
    this.onNotes,
    this.onArtwork,
    this.buildArtworkMenu,
    this.buildReadingMenu,
    this.selectingVolumes = false,
    this.positionLabel,
    this.readingContext,
    this.progressFraction,
    this.overallProgress,
    this.readVolumes,
    this.totalVolumes,
    this.noteCount,
  });

  final String primaryLabel;
  final VoidCallback? onPrimary;
  final bool primaryUnavailable;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final bool inShelf;
  final PopupMenuItemBuilder<VoidCallback>? buildShelves;
  final VoidCallback? onNotes;
  final VoidCallback? onArtwork;
  final PopupMenuItemBuilder<VoidCallback>? buildArtworkMenu;
  final PopupMenuItemBuilder<VoidCallback>? buildReadingMenu;
  final bool selectingVolumes;
  final String? positionLabel;
  final Widget? readingContext;
  final double? progressFraction;
  final double? overallProgress;
  final int? readVolumes;
  final int? totalVolumes;
  final int? noteCount;

  static const _primaryTextStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );
  static const _primaryPadding = EdgeInsets.symmetric(
    horizontal: CNSpace.xs,
    vertical: CNSpace.xxs,
  );
  static const _primaryIconSize = 16.0;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final progress = progressFraction;
    final overall = overallProgress ?? progress;
    final read = readVolumes;
    final total = totalVolumes;
    return Material(
      key: const ValueKey('series-poster-reading'),
      color: palette.surfaceElevated.withValues(alpha: .78),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: palette.separator, width: .5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(CNSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _actions(context),
            const SizedBox(height: 10),
            if (positionLabel != null || readingContext != null)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: CNSpace.xs,
                runSpacing: CNSpace.xxs,
                children: [
                  if (positionLabel case final label?)
                    Text(
                      label,
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ?readingContext,
                ],
              ),
            if (progress != null && progress.isFinite) ...[
              const SizedBox(height: CNSpace.xs),
              ClipRRect(
                borderRadius: CNRadius.pill,
                child: LinearProgressIndicator(
                  minHeight: 3.5,
                  value: progress.clamp(0, 1),
                  semanticsLabel: tr('当前卷阅读进度'),
                  backgroundColor: palette.separator.withValues(alpha: .35),
                  color: palette.accent,
                  stopIndicatorRadius: 0,
                  trackGap: 0,
                ),
              ),
            ],
            const SizedBox(height: CNSpace.xs),
            Divider(height: .5, thickness: .5, color: palette.separator),
            const SizedBox(height: CNSpace.xs),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _DockStat(
                      label: tr('总进度'),
                      value: overall == null || !overall.isFinite
                          ? '—'
                          : '${(overall.clamp(0, 1) * 100).round()}%',
                    ),
                  ),
                  VerticalDivider(
                    width: .5,
                    thickness: .5,
                    color: palette.separator,
                  ),
                  Expanded(
                    child: _DockStat(
                      label: tr('已读卷'),
                      value: read == null || total == null
                          ? '—'
                          : '$read/$total',
                    ),
                  ),
                  VerticalDivider(
                    width: .5,
                    thickness: .5,
                    color: palette.separator,
                  ),
                  Expanded(
                    child: _DockStat(
                      label: tr('笔记'),
                      value: noteCount == null
                          ? '—'
                          : trf('{count} 条', {'count': noteCount}),
                      onPressed: onNotes,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const spacing = 6.0;
      final width = constraints.maxWidth;
      final actionHeight = SeriesDetailHeader.actionHeight(context);
      const diameter = 32.0;
      final secondary = _secondaryActions(context, diameter);
      final label = TextPainter(
        text: TextSpan(text: primaryLabel, style: _primaryTextStyle),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final minimumPrimaryWidth = label.width + _primaryPadding.horizontal;
      label.dispose();
      final primaryWidth = width - (diameter + spacing) * secondary.length;
      final buttonWidth = primaryWidth.clamp(0.0, 180.0);
      final showIcon =
          buttonWidth >= minimumPrimaryWidth + _primaryIconSize + CNSpace.xxs;
      if (secondary.isEmpty) {
        return _primaryAction(context, actionHeight, showIcon: true);
      }
      if (buttonWidth >= minimumPrimaryWidth) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SizedBox(
              width: buttonWidth,
              child: _primaryAction(context, actionHeight, showIcon: showIcon),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: spacing,
              children: secondary,
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CNSpace.xxs,
        children: [
          _primaryAction(context, actionHeight, showIcon: true),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: spacing,
            runSpacing: spacing,
            children: secondary,
          ),
        ],
      );
    },
  );

  Widget _primaryAction(
    BuildContext context,
    double height, {
    required bool showIcon,
  }) {
    final palette = CNPalette.of(context);
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: const WidgetStatePropertyAll(_primaryPadding),
      textStyle: const WidgetStatePropertyAll(_primaryTextStyle),
      side: macLibraryFocusSide(
        context,
        idle: primaryUnavailable
            ? BorderSide(color: palette.separator)
            : BorderSide.none,
        accented: !primaryUnavailable,
      ),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: CNSpace.xxs,
      children: [
        if (showIcon)
          Icon(
            primaryUnavailable
                ? CupertinoIcons.info_circle
                : CupertinoIcons.book,
            size: _primaryIconSize,
          ),
        Flexible(
          child: Text(
            primaryLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    return primaryUnavailable
        ? OutlinedButton(onPressed: onPrimary, style: style, child: content)
        : FilledButton(onPressed: onPrimary, style: style, child: content);
  }

  List<Widget> _secondaryActions(BuildContext context, double diameter) {
    Widget action({
      required String tooltip,
      required String symbol,
      required IconData fallback,
      bool active = false,
      VoidCallback? onPressed,
      PopupMenuItemBuilder<VoidCallback>? menu,
    }) {
      final size = WidgetStatePropertyAll(Size.square(diameter));
      final style = SeriesDetailHeader.secondaryIconActionStyle(
        context,
        active: active,
      ).copyWith(minimumSize: size, fixedSize: size);
      final icon = CNSystemSymbol(symbol, fallback: fallback, size: 16);
      if (menu != null) {
        return CNPopupMenuButton<VoidCallback>(
          tooltip: tooltip,
          icon: icon,
          style: style,
          borderRadius: CNRadius.pill,
          position: PopupMenuPosition.under,
          itemBuilder: menu,
          onSelected: (callback) => callback(),
        );
      }
      return IconButton(
        tooltip: tooltip,
        isSelected: active,
        style: style,
        icon: icon,
        onPressed: onPressed,
      );
    }

    return [
      if (onToggleWantToRead != null)
        action(
          tooltip: wantToRead ? tr('移出欲读清单') : tr('加入欲读清单'),
          symbol: wantToRead ? 'bookmark.fill' : 'bookmark',
          fallback: wantToRead
              ? CupertinoIcons.bookmark_fill
              : CupertinoIcons.bookmark,
          active: wantToRead,
          onPressed: onToggleWantToRead,
        ),
      if (buildShelves != null)
        action(
          tooltip: inShelf ? tr('已收藏到书架（点击管理）') : tr('收藏到书架'),
          symbol: inShelf ? 'books.vertical.fill' : 'books.vertical',
          fallback: inShelf
              ? CupertinoIcons.collections_solid
              : CupertinoIcons.collections,
          active: inShelf,
          menu: buildShelves,
        ),
      if (onArtwork != null || buildArtworkMenu != null)
        action(
          tooltip: tr('切换封面或背景'),
          symbol: 'photo',
          fallback: CupertinoIcons.photo,
          onPressed: onArtwork,
          menu: buildArtworkMenu,
        ),
      if (buildReadingMenu != null)
        action(
          tooltip: tr('标记与批处理'),
          symbol: selectingVolumes
              ? 'checkmark.circle.fill'
              : 'checkmark.circle',
          fallback: selectingVolumes
              ? CupertinoIcons.checkmark_circle_fill
              : CupertinoIcons.checkmark_circle,
          active: selectingVolumes,
          menu: buildReadingMenu,
        ),
    ];
  }
}

class _DockStat extends StatelessWidget {
  const _DockStat({required this.label, required this.value, this.onPressed});

  final String label;
  final String value;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final stat = Padding(
      padding: const EdgeInsets.symmetric(horizontal: CNSpace.xxs),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(
            value,
            textAlign: TextAlign.center,
            style: CNTypography.bodySecondary.copyWith(
              color: onPressed == null ? palette.textPrimary : palette.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: CNTypography.caption.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
    if (onPressed == null) return stat;
    return Tooltip(
      message: tr('写感受或记笔记'),
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: CNRadius.control,
          onTap: onPressed,
          child: stat,
        ),
      ),
    );
  }
}
