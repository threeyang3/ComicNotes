import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import 'library_card_hover.dart';

/// A current volume in the reading shelf.
class HomeResumeCard extends StatelessWidget {
  const HomeResumeCard({
    super.key,
    required this.artwork,
    required this.glowArtwork,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.progress,
    required this.onResume,
    required this.onDetails,
    required this.onMenu,
    this.compactArtwork = false,
    this.positionTooltip,
  });

  final Widget artwork, glowArtwork;
  final String title, subtitle, actionLabel;
  final double? progress;
  final VoidCallback? onResume;
  final VoidCallback onDetails;
  final ValueChanged<Offset> onMenu;
  final bool compactArtwork;
  final String? positionTooltip;

  static final _darkTint = _coverTint(gain: .49, bias: 7, alpha: .62);
  static final _lightTint = _coverTint(gain: .62, bias: 100, alpha: .56);

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final value = progress;
    final fraction = value != null && value.isFinite
        ? value.clamp(0.0, 1.0)
        : null;

    void showMenu() {
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        onMenu(box.localToGlobal(box.size.center(Offset.zero)));
      }
    }

    return LayoutBuilder(
      builder: (context, bounds) {
        const inset = 9.0;
        const footerHeight = 44.0;
        const titleLineHeight = 1.19;
        const subtitleLineHeight = 1.25;
        const subtitleSize = 13.0;
        final titleSize = bounds.maxWidth < 320 ? 18.0 : 20.0;
        final coverWidth = (bounds.maxWidth * (compactArtwork ? .28 : .32))
            .clamp(72.0, 124.0);
        final coverSize = Size(
          coverWidth,
          coverWidth / CNLayout.posterAspectRatio,
        );
        // Keep two lines for either field, including at large text sizes.
        final textHeight =
            scaler.scale(titleSize) * titleLineHeight * 2 +
            (subtitle.isNotEmpty
                ? scaler.scale(subtitleSize) * subtitleLineHeight * 2 + 3
                : 0.0) +
            (fraction == null ? 0 : 11) +
            4;
        final height = math.max(coverSize.height, textHeight + footerHeight);
        // Center the reading information with the artwork. Reserve extra space
        // below large text only when centering would reach the corner buttons.
        final detailsInset = (textHeight + footerHeight * 2 - height).clamp(
          0.0,
          footerHeight,
        );
        final base = palette.dark
            ? Color.lerp(palette.canvas, palette.surfaceElevated, .66)!
            : palette.surfaceElevated;
        final bodyInk = Color.lerp(
          palette.textSecondary,
          palette.textPrimary,
          palette.dark ? .61 : .52,
        );
        final shape = RoundedRectangleBorder(
          borderRadius: CNRadius.surface,
          side: BorderSide(
            color: highContrast ? palette.textSecondary : palette.separator,
            width: highContrast ? 1 : .5,
          ),
        );
        final caption = Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: CNTypography.bodySecondary.copyWith(
            fontSize: subtitleSize,
            height: subtitleLineHeight,
            color: bodyInk,
          ),
        );
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: CNTypography.title.copyWith(
                fontSize: titleSize,
                height: titleLineHeight,
                color: palette.textPrimary,
              ),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 3),
              if (positionTooltip case final position?)
                Tooltip(message: position, child: caption)
              else
                caption,
            ],
            if (fraction != null) ...[
              const SizedBox(height: 7),
              ExcludeSemantics(
                child: CNProgressBar(value: fraction, height: 4),
              ),
            ],
          ],
        );
        return Semantics(
          container: true,
          explicitChildNodes: true,
          customSemanticsActions: {
            CustomSemanticsAction(label: tr('查看作品详情')): onDetails,
            CustomSemanticsAction(label: tr('更多作品操作')): showMenu,
          },
          child: GestureDetector(
            onSecondaryTapUp: (event) => onMenu(event.globalPosition),
            onLongPressStart: (event) => onMenu(event.globalPosition),
            child: Material(
              color: base,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  if (!highContrast)
                    Positioned.fill(child: _glow(palette, base, coverSize)),
                  Material(
                    type: MaterialType.transparency,
                    child: LibraryCardHover(
                      builder: (context, showDetails) => InkWell(
                        onTap: onResume,
                        borderRadius: CNRadius.surface,
                        focusColor: palette.accent.withValues(alpha: .08),
                        hoverColor: palette.textPrimary.withValues(alpha: .04),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            inset,
                            inset,
                            14,
                            inset,
                          ),
                          child: SizedBox(
                            height: height,
                            child: Row(
                              children: [
                                SizedBox.fromSize(
                                  size: coverSize,
                                  child: ClipRRect(
                                    borderRadius: CNRadius.card,
                                    child: ExcludeSemantics(child: artwork),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Padding(
                                        padding: EdgeInsets.only(
                                          bottom: detailsInset,
                                        ),
                                        child: Align(
                                          alignment:
                                              AlignmentDirectional.centerStart,
                                          child: details,
                                        ),
                                      ),
                                      PositionedDirectional(
                                        start: 0,
                                        end: 0,
                                        bottom: 0,
                                        height: footerHeight,
                                        child: _actions(
                                          palette,
                                          showDetails,
                                          touch: touch,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _glow(
    CNPalette palette,
    Color base,
    Size coverSize,
  ) => RepaintBoundary(
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColorFiltered(
              colorFilter: palette.dark ? _darkTint : _lightTint,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 36,
                  sigmaY: 36,
                  tileMode: TileMode.clamp,
                ),
                child: FittedBox(
                  fit: BoxFit.fill,
                  // Match the foreground decode size before stretching the glow.
                  child: SizedBox.fromSize(size: coverSize, child: glowArtwork),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: [
                    base.withValues(alpha: .14),
                    base.withValues(alpha: palette.dark ? .42 : .38),
                    base.withValues(alpha: palette.dark ? .28 : .32),
                  ],
                  stops: const [0, .42, 1],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  static ColorFilter _coverTint({
    required double gain,
    required double bias,
    double alpha = 1,
  }) {
    // Saturate the actual cover colors while keeping white artwork from
    // lifting dark text surfaces and black artwork from darkening light ones.
    const saturation = 1.48;
    final gray = gain * (1 - saturation);
    final red = .2126 * gray;
    final green = .7152 * gray;
    final blue = .0722 * gray;
    final keep = gain * saturation;
    return ColorFilter.matrix([
      red + keep,
      green,
      blue,
      0,
      bias,
      red,
      green + keep,
      blue,
      0,
      bias,
      red,
      green,
      blue + keep,
      0,
      bias,
      0,
      0,
      0,
      alpha,
      0,
    ]);
  }

  Widget _actions(CNPalette palette, bool showDetails, {required bool touch}) =>
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (showDetails)
            _action(
              palette,
              touch: touch,
              tooltip: tr('查看作品详情'),
              icon: const CNSystemSymbol(
                'info.circle',
                fallback: CupertinoIcons.info,
                size: 16,
              ),
              onPressed: onDetails,
            ),
          _action(
            palette,
            touch: touch,
            tooltip: actionLabel,
            icon: const CNSystemSymbol(
              'play.fill',
              fallback: CupertinoIcons.play_fill,
              size: 14,
            ),
            onPressed: onResume,
          ),
        ],
      );

  Widget _action(
    CNPalette palette, {
    required bool touch,
    required String tooltip,
    required Widget icon,
    required VoidCallback? onPressed,
  }) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: icon,
    style:
        IconButton.styleFrom(
          foregroundColor: palette.textPrimary,
          backgroundColor: palette.textPrimary.withValues(
            alpha: palette.dark ? .12 : .065,
          ),
          fixedSize: Size.square(touch ? 44 : 30),
          minimumSize: Size.square(touch ? 44 : 30),
          visualDensity: VisualDensity.standard,
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
        ).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.accent, width: 2)
                : null,
          ),
        ),
  );
}

/// The most recently read volume, with its original artwork and resume action.
class HomeReadingFeature extends StatelessWidget {
  const HomeReadingFeature({
    super.key,
    this.phone = false,
    required this.cover,
    required this.title,
    required this.volume,
    required this.position,
    required this.actionLabel,
    required this.progress,
    required this.percentageOnly,
    required this.onContinue,
    required this.onDetails,
    required this.onMenu,
  });

  final Widget cover;
  final bool phone;
  final String title, volume, position, actionLabel;
  final double? progress;
  final bool percentageOnly;
  final VoidCallback? onContinue;
  final VoidCallback onDetails;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      customSemanticsActions: {
        CustomSemanticsAction(label: tr('更多作品操作')): () {
          final box = context.findRenderObject();
          if (box is RenderBox && box.attached && box.hasSize) {
            onMenu(box.localToGlobal(box.size.center(Offset.zero)));
          }
        },
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (event) => onMenu(event.globalPosition),
        onLongPressStart: (event) => onMenu(event.globalPosition),
        child: Material(
          color: Color.lerp(
            palette.surfaceElevated,
            palette.accent,
            phone ? (palette.dark ? .09 : .035) : (palette.dark ? .04 : .06),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(phone ? 24 : 14),
            side: BorderSide(color: palette.separator),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  !phone && constraints.maxWidth >= CNBreakpoints.compact;
              final coverWidth = wide
                  ? (constraints.maxWidth >= 820 ? 176.0 : 160.0)
                  : phone
                  ? (constraints.maxWidth >= 320 ? 96.0 : 76.0)
                  : (constraints.maxWidth >= 410 ? 100.0 : 86.0);
              final artwork = SizedBox(
                width: coverWidth,
                child: AspectRatio(
                  aspectRatio: CNLayout.posterAspectRatio,
                  child: ClipRRect(
                    borderRadius: CNRadius.card,
                    child: ExcludeSemantics(child: cover),
                  ),
                ),
              );
              final actions = _actions(palette);
              final text = _readingDetails(palette, wide: wide);
              final actionsBesideCover =
                  phone &&
                  constraints.maxWidth - coverWidth - 3 * CNSpace.md >=
                      MediaQuery.textScalerOf(context).scale(160);
              return Padding(
                padding: EdgeInsets.all(
                  wide ? CNSpace.xl : (phone ? CNSpace.md : CNSpace.sm),
                ),
                child: actionsBesideCover
                    ? Row(
                        spacing: CNSpace.md,
                        children: [
                          artwork,
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: CNSpace.sm,
                              children: [text, actions],
                            ),
                          ),
                        ],
                      )
                    : wide
                    ? Row(
                        children: [
                          artwork,
                          const SizedBox(width: CNSpace.xxl),
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 560,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    text,
                                    const SizedBox(height: CNSpace.xl),
                                    actions,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              artwork,
                              const SizedBox(width: CNSpace.sm),
                              Expanded(child: text),
                            ],
                          ),
                          const SizedBox(height: CNSpace.sm),
                          actions,
                        ],
                      ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _readingDetails(CNPalette palette, {required bool wide}) {
    final value = progress;
    final fraction = value != null && value.isFinite
        ? value.clamp(0.0, 1.0)
        : null;
    final percent = fraction == null ? null : '${(fraction * 100).round()}%';
    final progressLabel = percentageOnly ? percent ?? position : position;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style:
                (wide
                        ? CNTypography.display.copyWith(fontSize: 34)
                        : CNTypography.titleLarge)
                    .copyWith(color: palette.textPrimary),
          ),
        ),
        if (volume.isNotEmpty && volume != title) ...[
          SizedBox(height: wide ? CNSpace.xs : CNSpace.xxs),
          Text(
            volume,
            maxLines: phone ? 1 : null,
            overflow: phone ? TextOverflow.ellipsis : null,
            style: CNTypography.body.copyWith(color: palette.textSecondary),
          ),
        ],
        SizedBox(height: wide ? CNSpace.md : CNSpace.xs),
        Semantics(
          label: tr('阅读进度'),
          value: !percentageOnly && percent != null
              ? trf('{position}，{percent}', {
                  'position': position,
                  'percent': percent,
                })
              : progressLabel,
          excludeSemantics: true,
          child: Text(
            progressLabel,
            style: CNTypography.label.copyWith(color: palette.textSecondary),
          ),
        ),
        if (!percentageOnly && fraction != null) ...[
          const SizedBox(height: CNSpace.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: ExcludeSemantics(
              child: CNProgressBar(value: fraction, height: 4),
            ),
          ),
        ],
      ],
    );
  }

  Widget _actions(CNPalette palette) {
    final focus = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: palette.textPrimary, width: 2)
          : null,
    );
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
      visualDensity: VisualDensity.standard,
      textStyle: WidgetStatePropertyAll(
        CNTheme.withSystemFont(CNTypography.body),
      ),
      side: focus,
    );
    return Wrap(
      spacing: CNSpace.xs,
      runSpacing: CNSpace.xxs,
      children: [
        FilledButton(
          style: style,
          onPressed: onContinue,
          child: Text(actionLabel),
        ),
        TextButton(
          style: style.copyWith(
            foregroundColor: WidgetStatePropertyAll(palette.accent),
          ),
          onPressed: onDetails,
          child: Text(phone ? tr('详情') : tr('查看作品详情')),
        ),
      ],
    );
  }
}
