import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'tokens.dart';
import 'glass.dart';
import 'system_symbol.dart';

class CNSidebar extends StatelessWidget {
  const CNSidebar({
    super.key,
    required this.child,
    this.width = CNLayout.sidebarWidth,
  });
  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    const radius = 18.0;
    const borderRadius = BorderRadius.all(Radius.circular(radius));
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
        child: CNLiquidGlass(
          radius: radius,
          fallbackDecoration: BoxDecoration(
            color: CNWindowGlassScope.color(
              context,
              CNPalette.of(context).sidebar,
              opacity: .24,
            ),
            borderRadius: borderRadius,
          ),
          // The navigation scrolls in front of one backdrop over the canvas.
          child: Material(
            type: MaterialType.transparency,
            borderRadius: borderRadius,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 18, 10, 12),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class CNSidebarSection extends StatelessWidget {
  const CNSidebarSection({
    super.key,
    required this.title,
    required this.children,
    this.compact = false,
    this.dense = false,
  });
  final String title;
  final List<Widget> children;
  final bool compact, dense;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (compact)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: dense ? 2 : 5),
          child: Divider(height: 1, color: CNPalette.of(context).separator),
        )
      else
        Padding(
          padding: EdgeInsets.fromLTRB(
            CNSpace.xs,
            dense ? CNSpace.xxs : CNSpace.sm,
            CNSpace.xs,
            CNSpace.xxs,
          ),
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelSmall!.copyWith(
              color: CNPalette.of(context).textTertiary,
              fontWeight: FontWeight.w600,
              fontSize: 11,
              letterSpacing: 0,
            ),
          ),
        ),
      ...children,
    ],
  );
}

class CNSidebarItem extends StatelessWidget {
  const CNSidebarItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.symbol,
    this.badge,
    this.trailing,
    this.compact = false,
    this.labelStyle,
    this.selectionColor,
  });
  final IconData icon;
  final String? symbol;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final Widget? trailing;
  final bool compact;
  final TextStyle? labelStyle;
  final Color? selectionColor;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final selection = selectionColor ?? palette.selected;
    final touch = CNTheme.usesTouchLayout(context);
    void select() {
      if (touch) {
        final scaffold = Scaffold.maybeOf(context);
        if (scaffold != null && scaffold.isDrawerOpen) scaffold.closeDrawer();
      }
      onTap();
    }

    final iconSize = touch ? 23.0 : 20.0;
    final iconColor = selected ? palette.textPrimary : palette.textSecondary;
    final name = symbol;
    final icon = name == null
        ? Icon(this.icon, size: iconSize, color: iconColor)
        : CNSystemSymbol(
            name,
            fallback: this.icon,
            size: iconSize,
            color: iconColor,
          );
    if (compact) {
      final button = Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Material(
            color: selected ? selection : Colors.transparent,
            borderRadius: CNRadius.item,
            child: Semantics(
              button: true,
              selected: selected,
              label: label,
              child: InkWell(
                key: ValueKey('compact-sidebar-$label'),
                borderRadius: CNRadius.item,
                hoverColor: palette.hover,
                onTap: select,
                child: SizedBox(
                  height: touch ? 44 : 36,
                  child: Center(child: icon),
                ),
              ),
            ),
          ),
        ),
      );
      return trailing == null
          ? button
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                button,
                Center(child: trailing),
                const SizedBox(height: 3),
              ],
            );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? selection : Colors.transparent,
        borderRadius: CNRadius.item,
        child: ListTile(
          dense: !touch,
          minTileHeight: touch ? 44 : 32,
          minLeadingWidth: touch ? 24 : 20,
          horizontalTitleGap: 9,
          contentPadding: const EdgeInsets.symmetric(horizontal: CNSpace.xs),
          visualDensity: touch
              ? VisualDensity.standard
              : const VisualDensity(vertical: -2),
          selected: selected,
          selectedTileColor: selection,
          hoverColor: palette.hover,
          shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
          leading: icon,
          title: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                labelStyle ??
                (selected
                    ? Theme.of(context).textTheme.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w600,
                      )
                    : Theme.of(context).textTheme.bodyMedium!),
          ),
          trailing:
              trailing ??
              (badge == null
                  ? null
                  : Text(
                      badge!,
                      style: Theme.of(context).textTheme.labelMedium!,
                    )),
          onTap: select,
        ),
      ),
    );
  }
}

class CNToolbar extends StatelessWidget {
  const CNToolbar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: CNLayout.toolbarHeight,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Row(
        children: [
          ?leading,
          if (leading != null) const SizedBox(width: 12),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (actions.isNotEmpty)
            CNGlass(
              radius: 20,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
        ],
      ),
    ),
  );
}

class CNPosterPlaceholder extends StatelessWidget {
  const CNPosterPlaceholder({
    super.key,
    required this.title,
    this.subtitle,
    this.color,
    this.seed,
    this.showTitle = true,
  });
  final String title;
  final String? subtitle;
  final Color? color;
  final String? seed;
  final bool showTitle;

  static int stableHash(String value) {
    var hash = 2166136261;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0x7fffffff;
    }
    return hash;
  }

  @override
  Widget build(BuildContext context) {
    final tone =
        color ??
        CNColors.posterPalette[stableHash(seed ?? title) %
            CNColors.posterPalette.length];
    return DecoratedBox(
      decoration: BoxDecoration(color: tone, borderRadius: CNRadius.card),
      child: !showTitle
          ? Center(
              child: Icon(
                CupertinoIcons.book,
                size: 24,
                color: Colors.white.withValues(alpha: .5),
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(CNSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? '?' : title.substring(0, 1).toUpperCase(),
                    style: Theme.of(context).textTheme.displaySmall!.copyWith(
                      color: Colors.white.withValues(alpha: .28),
                    ),
                  ),
                  const Spacer(),
                  if (showTitle)
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.titleLarge!.copyWith(color: Colors.white),
                    ),
                  if (showTitle && subtitle != null) ...[
                    const SizedBox(height: CNSpace.xxs),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium!.copyWith(
                        color: Colors.white.withValues(alpha: .72),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

class CNPosterCard extends StatefulWidget {
  const CNPosterCard({
    super.key,
    required this.title,
    this.subtitle,
    this.metadata,
    this.alignMetadata = false,
    this.titleMaxLines = 2,
    this.showTitle = true,
    this.revealTitleOnCover = false,
    this.cover,
    this.trailing,
    this.progress,
    this.progressLabel,
    this.progressSemanticLabel,
    this.status,
    this.onTap,
    this.semanticLabel,
    this.placeholderSeed,
  });
  final bool alignMetadata;
  final int titleMaxLines;
  final bool showTitle;
  final bool revealTitleOnCover;
  final String title;
  final String? subtitle;
  final Widget? metadata;
  final Widget? cover;
  final Widget? trailing;
  final double? progress;
  final String? progressLabel;
  final String? progressSemanticLabel;
  final String? status;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final String? placeholderSeed;

  @override
  State<CNPosterCard> createState() => _CNPosterCardState();
}

class _CNPosterCardState extends State<CNPosterCard> {
  bool _coverHovered = false;
  bool _focused = false;

  Widget _interactiveCover(Widget cover, TextStyle titleStyle) => MouseRegion(
    onEnter: (_) => setState(() => _coverHovered = true),
    onExit: (_) => setState(() => _coverHovered = false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        cover,
        if (widget.showTitle && widget.revealTitleOnCover)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 120),
                  child:
                      _coverHovered ||
                          _focused ||
                          CNTheme.usesTouchLayout(context)
                      ? Container(
                          alignment: Alignment.bottomLeft,
                          padding: const EdgeInsets.fromLTRB(
                            CNSpace.xs,
                            CNSpace.lg,
                            CNSpace.xs,
                            CNSpace.xs,
                          ),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xEB000000)],
                            ),
                          ),
                          child: Text(
                            widget.title,
                            maxLines: widget.titleMaxLines,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle.copyWith(color: Colors.white),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        if (_coverHovered || _focused)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey('poster-cover-highlight'),
                decoration: BoxDecoration(
                  borderRadius: CNRadius.card,
                  border: Border.all(
                    color: CNPalette.of(
                      context,
                    ).accent.withValues(alpha: _focused ? 1 : .75),
                    width: _focused ? 2 : 1.5,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final card = widget;
    final palette = CNPalette.of(context);
    final cover =
        card.cover ??
        CNPosterPlaceholder(
          title: card.title,
          seed: card.placeholderSeed,
          showTitle: false,
        );
    final titleStyle = Theme.of(context).textTheme.bodyMedium!.copyWith(
      fontSize: 12,
      height: 1.35,
      fontWeight: FontWeight.w500,
      color: palette.textPrimary,
    );
    final title = Text(
      card.title,
      maxLines: card.titleMaxLines,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: CNLayout.posterAspectRatio,
          child: AnimatedContainer(
            duration: CNMotion.fast,
            decoration: BoxDecoration(
              borderRadius: CNRadius.card,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: _coverHovered
                        ? (palette.dark ? .32 : .16)
                        : (palette.dark ? .18 : .08),
                  ),
                  blurRadius: _coverHovered ? 14 : 6,
                  offset: Offset(0, _coverHovered ? 5 : 2),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: CNRadius.card,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: CNRadius.card,
                  border: Border.all(
                    color: palette.separator.withValues(alpha: .45),
                    width: .5,
                  ),
                ),
                child: RepaintBoundary(
                  child: card.onTap != null || card.revealTitleOnCover
                      ? _interactiveCover(cover, titleStyle)
                      : cover,
                ),
              ),
            ),
          ),
        ),
        if (card.showTitle && !card.revealTitleOnCover) ...[
          const SizedBox(height: 9),
          SizedBox(
            height: card.alignMetadata
                ? MediaQuery.textScalerOf(context).scale(12) *
                      1.35 *
                      card.titleMaxLines
                : null,
            child: card.titleMaxLines == 1
                ? Tooltip(
                    message: card.title,
                    excludeFromSemantics: true,
                    child: title,
                  )
                : title,
          ),
        ],
        if (card.metadata case final metadata?) ...[
          const SizedBox(height: CNSpace.xxs),
          metadata,
        ],
        if (card.subtitle != null || card.trailing != null) ...[
          SizedBox(height: card.revealTitleOnCover ? CNSpace.xs : CNSpace.xxs),
          Row(
            children: [
              if (card.subtitle != null)
                Expanded(
                  child: Text(
                    card.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium!.copyWith(
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ?card.trailing,
            ],
          ),
        ],
        if (card.progress != null) ...[
          const SizedBox(height: CNSpace.xs),
          CNProgressBar(
            value: card.progress!,
            semanticLabel: card.progressSemanticLabel,
          ),
          if (card.progressLabel != null) ...[
            const SizedBox(height: CNSpace.xxs),
            Text(
              card.progressLabel!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall!,
            ),
          ],
        ],
        if (card.status != null) ...[
          const SizedBox(height: CNSpace.xxs),
          CNBadge(label: card.status!),
        ],
      ],
    );
    return Semantics(
      button: card.onTap != null,
      label: card.semanticLabel ?? card.title,
      child: card.onTap == null
          ? content
          : InkWell(
              borderRadius: CNRadius.card,
              onTap: card.onTap,
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              onFocusChange: (value) => setState(() => _focused = value),
              child: content,
            ),
    );
  }
}

class CNMediaRow extends StatelessWidget {
  const CNMediaRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.metadata,
    this.trailing,
    this.status,
    this.onTap,
    this.showsDisclosureIndicator,
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final String? metadata;
  final Widget? trailing;
  final String? status;
  final VoidCallback? onTap;
  final bool? showsDisclosureIndicator;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(
      horizontal: CNLayout.contentPadding,
    ),
    leading: leading,
    title: Text(title, style: Theme.of(context).textTheme.bodyLarge!),
    subtitle: subtitle == null && metadata == null
        ? null
        : Text(
            [
              if (subtitle != null) subtitle!,
              if (metadata != null) metadata!,
            ].join(' · '),
            style: Theme.of(context).textTheme.labelMedium!,
          ),
    trailing:
        trailing ??
        (status != null
            ? CNBadge(label: status!)
            : (showsDisclosureIndicator ?? onTap != null)
            ? const Icon(CupertinoIcons.chevron_right, size: 16)
            : null),
    onTap: onTap,
  );
}

class CNBadge extends StatelessWidget {
  const CNBadge({super.key, required this.label, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final tint = color ?? palette.accent;
    final blendedBackground = Color(
      Color.alphaBlend(tint.withValues(alpha: .14), palette.canvas).toARGB32(),
    );
    final foreground = palette.readableTextOn(tint, blendedBackground);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: blendedBackground,
        borderRadius: CNRadius.pill,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: CNSpace.xs,
          vertical: 3,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall!.copyWith(
            color: foreground,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class CNProgressBar extends StatelessWidget {
  const CNProgressBar({
    super.key,
    required this.value,
    this.height = 3,
    this.semanticLabel,
  });
  final double value;
  final double height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel ?? tr('进度'),
    value: '${(value.clamp(0, 1) * 100).round()}%',
    child: ClipRRect(
      borderRadius: CNRadius.pill,
      child: LinearProgressIndicator(
        minHeight: height,
        value: value.clamp(0, 1),
        backgroundColor: CNPalette.of(context).progressTrack,
        color: CNPalette.of(context).accent,
      ),
    ),
  );
}

/// The foreground cover used in a detail header, with a quiet edge on light
/// covers and enough separation from an artwork backdrop in either theme.
class CNDetailArtwork extends StatelessWidget {
  const CNDetailArtwork({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(12));
    final palette = CNPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.dark ? .28 : .14),
            offset: const Offset(0, 5),
            blurRadius: 16,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: palette.separator, width: .5),
          ),
          child: child,
        ),
      ),
    );
  }
}

InputDecoration cnSearchDecoration(
  BuildContext context, {
  required String hint,
  VoidCallback? onClear,
  String? clearLabel,
  bool compact = false,
}) {
  final dense = compact && !CNTheme.usesTouchLayout(context);
  final controlSize = dense ? 32.0 : CNLayout.minTouchTarget;
  final palette = CNPalette.of(context);
  final resolvedClearLabel = clearLabel ?? tr('清除搜索');
  return InputDecoration(
    hintText: hint,
    hintMaxLines: 1,
    isDense: true,
    contentPadding: EdgeInsets.symmetric(
      horizontal: dense ? CNSpace.xs : CNSpace.sm,
      vertical: dense ? 5 : 10,
    ),
    prefixIconConstraints: BoxConstraints.tightFor(
      width: dense ? controlSize : 40,
      height: controlSize,
    ),
    prefixIcon: Icon(
      CupertinoIcons.search,
      color: palette.textSecondary,
      size: dense ? 15 : 18,
    ),
    suffixIconConstraints: BoxConstraints.tightFor(
      width: controlSize,
      height: controlSize,
    ),
    suffixIcon: onClear == null
        ? null
        : IconButton(
            tooltip: resolvedClearLabel,
            padding: EdgeInsets.zero,
            onPressed: onClear,
            icon: const Icon(CupertinoIcons.xmark_circle_fill, size: 16),
          ),
  );
}

class CNEmptyState extends StatelessWidget {
  const CNEmptyState({
    super.key,
    required this.title,
    this.description,
    this.icon,
    this.primaryAction,
    this.secondaryAction,
    this.action,
  });
  final String title;
  final String? description;
  final Widget? icon;
  final Widget? primaryAction;
  final Widget? secondaryAction;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?icon,
          if (icon != null) const SizedBox(height: CNSpace.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge!,
          ),
          if (description != null) ...[
            const SizedBox(height: CNSpace.xs),
            Text(
              description!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium!,
            ),
          ],
          if (primaryAction != null || action != null) ...[
            const SizedBox(height: CNSpace.lg),
            primaryAction ?? action!,
          ],
          if (secondaryAction != null) ...[
            const SizedBox(height: CNSpace.xs),
            secondaryAction!,
          ],
        ],
      ),
    ),
  );
}

class CNInspectorSurface extends StatelessWidget {
  const CNInspectorSurface({
    super.key,
    required this.child,
    this.header,
    this.width = CNLayout.inspectorWidth,
  });
  final Widget child;
  final Widget? header;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: CNPalette.of(context).surfaceElevated,
        border: Border(
          left: BorderSide(color: CNPalette.of(context).separator),
        ),
      ),
      child: Column(
        children: [
          if (header != null) header!,
          Expanded(child: child),
        ],
      ),
    ),
  );
}

class CNSectionHeader extends StatelessWidget {
  const CNSectionHeader({super.key, required this.title, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      CNLayout.contentPadding,
      CNSpace.xl,
      CNLayout.contentPadding,
      CNSpace.sm,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge!),
        ),
        ?action,
      ],
    ),
  );
}

class CNSurfaceCard extends StatelessWidget {
  const CNSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.color,
    this.borderRadius = CNRadius.surface,
    this.showBorder = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final BorderRadius borderRadius;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? palette.sidebar.withValues(alpha: .48),
        borderRadius: borderRadius,
        border: showBorder
            ? Border.all(
                color: palette.separator.withValues(alpha: .55),
                width: .5,
              )
            : null,
      ),
      child: Padding(
        padding: padding,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class CNIconToggle extends StatelessWidget {
  const CNIconToggle({
    super.key,
    required this.symbol,
    required this.fallback,
    required this.tooltip,
    required this.selected,
    required this.onPressed,
    this.size = 18,
    this.semanticLabel,
    this.compact = false,
  });

  final String symbol;
  final IconData fallback;
  final String tooltip;
  final bool selected;
  final VoidCallback? onPressed;
  final double size;
  final String? semanticLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final dimension = touch ? CNLayout.minTouchTarget : (compact ? 28.0 : 32.0);
    return Semantics(
      button: true,
      toggled: selected,
      label: semanticLabel ?? tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Material(
          color: selected
              ? palette.accent.withValues(alpha: .16)
              : Colors.transparent,
          borderRadius: CNRadius.control,
          child: InkWell(
            onTap: onPressed,
            borderRadius: CNRadius.control,
            hoverColor: palette.hover,
            child: SizedBox.square(
              dimension: dimension,
              child: Center(
                child: CNSystemSymbol(
                  symbol,
                  fallback: fallback,
                  size: size,
                  color: onPressed == null
                      ? palette.textTertiary
                      : selected
                      ? palette.accent
                      : palette.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
