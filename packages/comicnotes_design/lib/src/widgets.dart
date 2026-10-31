import 'package:flutter/material.dart';

import 'tokens.dart';

class CNSidebar extends StatelessWidget {
  const CNSidebar({
    super.key,
    required this.child,
    this.width = CNLayout.sidebarWidth,
  });
  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: CNColors.sidebar,
        border: Border(right: BorderSide(color: CNColors.separator)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          CNSpace.md,
          CNSpace.xl,
          CNSpace.sm,
          CNSpace.md,
        ),
        child: child,
      ),
    ),
  );
}

class CNSidebarSection extends StatelessWidget {
  const CNSidebarSection({
    super.key,
    required this.title,
    required this.children,
  });
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
          CNSpace.xs,
          CNSpace.md,
          CNSpace.xs,
          CNSpace.xs,
        ),
        child: Text(
          title,
          style: CNTypography.micro.copyWith(
            color: CNColors.textTertiary,
            fontWeight: FontWeight.w700,
            letterSpacing: .8,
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
    this.badge,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: CNSpace.xxs),
    child: ListTile(
      dense: true,
      minLeadingWidth: 24,
      contentPadding: const EdgeInsets.symmetric(horizontal: CNSpace.xs),
      visualDensity: const VisualDensity(vertical: -2),
      selected: selected,
      selectedTileColor: CNColors.selected,
      hoverColor: CNColors.hover,
      shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
      leading: Icon(
        icon,
        size: 18,
        color: selected ? CNColors.accent : CNColors.textTertiary,
      ),
      title: Text(
        label,
        style: selected
            ? CNTypography.body.copyWith(fontWeight: FontWeight.w600)
            : CNTypography.bodySecondary,
      ),
      trailing:
          trailing ??
          (badge == null ? null : Text(badge!, style: CNTypography.caption)),
      onTap: onTap,
    ),
  );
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
  Widget build(BuildContext context) => Container(
    height: CNLayout.toolbarHeight,
    padding: const EdgeInsets.symmetric(horizontal: CNLayout.contentPadding),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: CNColors.separator)),
    ),
    child: Row(
      children: [
        ?leading,
        if (leading != null) const SizedBox(width: CNSpace.sm),
        Text(title, style: CNTypography.titleLarge),
        if (subtitle != null) ...[
          const SizedBox(width: CNSpace.sm),
          Text(subtitle!, style: CNTypography.bodySecondary),
        ],
        const Spacer(),
        ...actions,
      ],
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
      child: Padding(
        padding: const EdgeInsets.all(CNSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title.isEmpty ? '?' : title.substring(0, 1).toUpperCase(),
              style: CNTypography.display.copyWith(
                color: Colors.white.withValues(alpha: .28),
              ),
            ),
            const Spacer(),
            if (showTitle)
              Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: CNTypography.title.copyWith(color: Colors.white),
              ),
            if (showTitle && subtitle != null) ...[
              const SizedBox(height: CNSpace.xxs),
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CNTypography.caption.copyWith(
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

class CNPosterCard extends StatelessWidget {
  const CNPosterCard({
    super.key,
    required this.title,
    this.subtitle,
    this.cover,
    this.progress,
    this.progressLabel,
    this.status,
    this.onTap,
    this.semanticLabel,
    this.placeholderSeed,
  });
  final String title;
  final String? subtitle;
  final Widget? cover;
  final double? progress;
  final String? progressLabel;
  final String? status;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final String? placeholderSeed;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: CNLayout.posterAspectRatio,
          child: ClipRRect(
            borderRadius: CNRadius.card,
            child:
                cover ??
                CNPosterPlaceholder(
                  title: title,
                  seed: placeholderSeed,
                  showTitle: false,
                ),
          ),
        ),
        const SizedBox(height: CNSpace.sm),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: CNTypography.headline,
        ),
        if (subtitle != null) ...[
          const SizedBox(height: CNSpace.xxs),
          Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CNTypography.caption,
          ),
        ],
        if (progress != null) ...[
          const SizedBox(height: CNSpace.xs),
          CNProgressBar(value: progress!),
          if (progressLabel != null) ...[
            const SizedBox(height: CNSpace.xxs),
            Text(progressLabel!, style: CNTypography.micro),
          ],
        ],
        if (status != null) ...[
          const SizedBox(height: CNSpace.xxs),
          CNBadge(label: status!),
        ],
      ],
    );
    return Semantics(
      button: onTap != null,
      label: semanticLabel ?? title,
      child: onTap == null
          ? content
          : InkWell(borderRadius: CNRadius.card, onTap: onTap, child: content),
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
    title: Text(title, style: CNTypography.body),
    subtitle: subtitle == null && metadata == null
        ? null
        : Text(
            [
              if (subtitle != null) subtitle!,
              if (metadata != null) metadata!,
            ].join(' · '),
            style: CNTypography.caption,
          ),
    trailing:
        trailing ??
        (status != null
            ? CNBadge(label: status!)
            : (showsDisclosureIndicator ?? onTap != null)
            ? const Icon(Icons.chevron_right, size: 18)
            : null),
    onTap: onTap,
  );
}

class CNBadge extends StatelessWidget {
  const CNBadge({super.key, required this.label, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: (color ?? CNColors.accent).withValues(alpha: .14),
      borderRadius: CNRadius.pill,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: CNSpace.xs, vertical: 3),
      child: Text(
        label,
        style: CNTypography.micro.copyWith(
          color: color ?? CNColors.accent,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class CNProgressBar extends StatelessWidget {
  const CNProgressBar({
    super.key,
    required this.value,
    this.height = 3,
    this.semanticLabel = 'Progress',
  });
  final double value;
  final double height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    value: '${(value.clamp(0, 1) * 100).round()}%',
    child: ClipRRect(
      borderRadius: CNRadius.pill,
      child: LinearProgressIndicator(
        minHeight: height,
        value: value.clamp(0, 1),
        backgroundColor: CNColors.progressTrack,
        color: CNColors.accent,
      ),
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
          Text(title, textAlign: TextAlign.center, style: CNTypography.title),
          if (description != null) ...[
            const SizedBox(height: CNSpace.xs),
            Text(
              description!,
              textAlign: TextAlign.center,
              style: CNTypography.bodySecondary,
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
      decoration: const BoxDecoration(
        color: CNColors.surfaceElevated,
        border: Border(left: BorderSide(color: CNColors.separator)),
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
        Expanded(child: Text(title, style: CNTypography.title)),
        ?action,
      ],
    ),
  );
}
