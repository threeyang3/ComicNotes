import 'dart:math' as math;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'reader_translation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef PositionedTranslationOverlay = ({
  ReaderTranslationOverlayEntry entry,
  NormalizedRect displayRegion,
});

/// Renders tightly fitted, collapsible in-page translation bubbles directly
/// over each block's normalized source region on a comic page.
///
/// Key layout rules:
/// - Stay strictly aligned to each speech bubble's `displayRegion` so adjacent
///   artwork is not obscured.
/// - Dynamically shrink font size and tighten line height via `TextPainter` to
///   fit inside the original bubble.
/// - In bilingual mode, when a narrow bubble cannot fit both languages even at
///   minimum readable size, automatically fold the source line behind a compact
///   `日` indicator instead of spilling over surrounding panels.
class ReaderTranslationOverlay extends StatelessWidget {
  const ReaderTranslationOverlay({
    super.key,
    required this.items,
    required this.mode,
    required this.collapsedIds,
    required this.onToggleBubble,
    this.badgeMode = ReaderTranslationBubbleBadgeMode.onHover,
    this.onOpenPanel,
    this.onOpenEntry,
    this.darkSurface = false,
    this.onClaimPointer,
    this.onReleasePointer,
  });

  final List<PositionedTranslationOverlay> items;
  final ReaderTranslationOverlayMode mode;
  final Set<String> collapsedIds;
  final ValueChanged<String> onToggleBubble;
  final ReaderTranslationBubbleBadgeMode badgeMode;
  final VoidCallback? onOpenPanel;
  final ValueChanged<ReaderTranslationOverlayEntry>? onOpenEntry;
  final bool darkSurface;
  final ValueChanged<int>? onClaimPointer;
  final ValueChanged<int>? onReleasePointer;

  @override
  Widget build(BuildContext context) {
    if (mode == ReaderTranslationOverlayMode.hidden || items.isEmpty) {
      return const SizedBox.shrink();
    }
    final textScaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) return const SizedBox.shrink();

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final item in items)
              _buildBubble(
                context: context,
                entry: item.entry,
                rect: item.displayRegion,
                pageWidth: width,
                pageHeight: height,
                textScaler: textScaler,
              ),
          ],
        );
      },
    );
  }

  Widget _buildBubble({
    required BuildContext context,
    required ReaderTranslationOverlayEntry entry,
    required NormalizedRect rect,
    required double pageWidth,
    required double pageHeight,
    required TextScaler textScaler,
  }) {
    final collapsed = collapsedIds.contains(entry.id);
    final label = entry.order.toString().padLeft(2, '0');
    final rawLeft = rect.left * pageWidth;
    final rawTop = rect.top * pageHeight;
    final rawWidth = (rect.right - rect.left) * pageWidth;
    final rawHeight = (rect.bottom - rect.top) * pageHeight;

    // The reading surface can be dark even when the surrounding app is light.
    final palette = CNPalette.forSkin(
      CNPalette.of(context).skin,
      dark: darkSurface,
    );
    final highContrast = MediaQuery.highContrastOf(context);
    final touch = CNTheme.usesTouchLayout(context);
    final bubbleBg = darkSurface
        ? Color.lerp(
            palette.surfaceElevated,
            const Color(0xFF15212D),
            .35,
          )!.withValues(alpha: highContrast ? 1.0 : .97)
        : palette.surfaceElevated.withValues(alpha: highContrast ? 1.0 : .98);
    // Check text against the least favorable artwork behind this translucent fill.
    final background = Color.alphaBlend(
      bubbleBg,
      darkSurface ? Colors.white : Colors.black,
    );
    final bubbleTextPrimary = palette.textPrimary;
    final bubbleTextSecondary = palette.readableTextOn(
      palette.textSecondary,
      background,
    );
    final bubbleAccent = palette.accentTextOn(background);
    final bubbleBorder = highContrast
        ? bubbleTextSecondary
        : (darkSurface
              ? palette.separator.withValues(alpha: .85)
              : bubbleTextPrimary.withValues(alpha: .22));

    if (collapsed) {
      final badgeW = touch ? 36.0 : 28.0;
      final badgeH = touch ? 28.0 : 22.0;
      final left = (rawLeft + math.max(0.0, rawWidth - badgeW))
          .clamp(3.0, math.max(3.0, pageWidth - badgeW - 3.0))
          .toDouble();
      final top = rawTop
          .clamp(3.0, math.max(3.0, pageHeight - badgeH - 3.0))
          .toDouble();
      final targetW = touch ? CNLayout.minTouchTarget : badgeW;
      final targetH = touch ? CNLayout.minTouchTarget : badgeH;
      // Keep the pill anchored to its source. At a page edge the invisible
      // part of the touch target extends inward instead of being clipped.
      final hitLeft = (left - (targetW - badgeW) / 2)
          .clamp(0.0, math.max(0.0, pageWidth - targetW))
          .toDouble();
      final hitTop = (top - (targetH - badgeH) / 2)
          .clamp(0.0, math.max(0.0, pageHeight - targetH))
          .toDouble();
      final badge = Container(
        width: badgeW,
        height: badgeH,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bubbleBg,
          borderRadius: BorderRadius.circular(badgeH / 2),
          border: Border.all(
            color: bubbleAccent.withValues(alpha: .8),
            width: highContrast ? 1.4 : 1.0,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x26000000),
              blurRadius: 4,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              fontSize: touch ? 11.5 : 10.5,
              fontWeight: FontWeight.w700,
              height: 1.0,
              color: bubbleAccent,
            ),
          ),
        ),
      );
      return Positioned(
        left: hitLeft,
        top: hitTop,
        width: targetW,
        height: targetH,
        child: _BubbleInput(
          claim: onClaimPointer,
          release: onReleasePointer,
          child: Semantics(
            button: true,
            label: trf('显示第 {label} 条译文', {'label': label}),
            child: Tooltip(
              message: trf('显示第 {label} 条译文', {'label': label}),
              excludeFromSemantics: true,
              child: GestureDetector(
                key: ValueKey('translation-bubble-expand-${entry.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onToggleBubble(entry.id),
                child: Stack(
                  children: [
                    Positioned(
                      left: left - hitLeft,
                      top: top - hitTop,
                      child: badge,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Stay tightly aligned to the original speech bubble: at most 4px outward
    // breathing room so adjacent panels and character art remain unobstructed.
    const padOut = 3.0;
    final bubbleW = (rawWidth + padOut * 2)
        .clamp(30.0, math.max(30.0, pageWidth - 6.0))
        .toDouble();
    final bubbleH = (rawHeight + padOut * 2)
        .clamp(26.0, math.max(26.0, pageHeight - 6.0))
        .toDouble();
    final left = (rawLeft - padOut)
        .clamp(3.0, math.max(3.0, pageWidth - bubbleW - 3.0))
        .toDouble();
    final top = (rawTop - padOut)
        .clamp(3.0, math.max(3.0, pageHeight - bubbleH - 3.0))
        .toDouble();

    final hPad = bubbleW < 54 ? 4.0 : 6.0;
    final vPad = bubbleH < 44 ? 3.5 : 5.5;
    // Account for border stroke and subtle glyph descent so the last line never clips.
    final innerW = math.max(16.0, bubbleW - hPad * 2 - 2.0);
    final innerH = math.max(14.0, bubbleH - vPad * 2 - 4.0);

    final sourceText = entry.sourceText.trim();
    final displayTranslation = entry.translatedText.trim().isNotEmpty
        ? entry.translatedText.trim()
        : sourceText;
    final wantsBilingual =
        mode == ReaderTranslationOverlayMode.bilingual && sourceText.isNotEmpty;

    final layout = _fitBubbleText(
      translation: displayTranslation,
      source: wantsBilingual ? sourceText : null,
      maxWidth: innerW,
      maxHeight: innerH,
      textScaler: textScaler,
    );

    final radius = math.min(14.0, math.min(bubbleW, bubbleH) * 0.26);

    return Positioned(
      left: left,
      top: top,
      width: bubbleW,
      height: bubbleH,
      child: _ExpandedTranslationBubble(
        entry: entry,
        label: label,
        sourceText: sourceText,
        displayTranslation: displayTranslation,
        layout: layout,
        size: Size(bubbleW, bubbleH),
        hPad: hPad,
        vPad: vPad,
        radius: radius,
        bg: bubbleBg,
        border: bubbleBorder,
        primaryText: bubbleTextPrimary,
        secondaryText: bubbleTextSecondary,
        accent: bubbleAccent,
        darkSurface: darkSurface,
        badgeMode: badgeMode,
        onToggle: () => onToggleBubble(entry.id),
        onOpenPanel: onOpenEntry == null
            ? onOpenPanel
            : () => onOpenEntry!(entry),
        onClaimPointer: onClaimPointer,
        onReleasePointer: onReleasePointer,
      ),
    );
  }

  static _BubbleTextFit _fitBubbleText({
    required String translation,
    required String? source,
    required double maxWidth,
    required double maxHeight,
    required TextScaler textScaler,
  }) {
    const candidates = [13.0, 12.0, 11.0, 10.2, 9.5, 9.0];

    double measure(
      String text,
      double fontSize,
      double lineHeight,
      FontWeight weight,
    ) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: fontSize,
            height: lineHeight,
            fontWeight: weight,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout(maxWidth: maxWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    if (source != null) {
      for (final size in candidates) {
        final lineH = size <= 9.5 ? 1.18 : 1.24;
        final srcSize = math.max(8.0, size * 0.84);
        final totalH =
            measure(source, srcSize, lineH, FontWeight.w400) +
            6.0 +
            measure(translation, size, lineH, FontWeight.w500);
        if (totalH <= maxHeight) {
          return _BubbleTextFit(
            translationFontSize: size,
            sourceFontSize: srcSize,
            lineHeight: lineH,
            showSource: true,
            foldedSource: false,
            fittedHeight: totalH,
          );
        }
      }
      for (final size in candidates) {
        final lineH = size <= 9.5 ? 1.18 : 1.25;
        final height = measure(translation, size, lineH, FontWeight.w500);
        if (height <= maxHeight) {
          return _BubbleTextFit(
            translationFontSize: size,
            sourceFontSize: 8.0,
            lineHeight: lineH,
            showSource: false,
            foldedSource: true,
            fittedHeight: height,
          );
        }
      }
      return const _BubbleTextFit(
        translationFontSize: 9.0,
        sourceFontSize: 8.0,
        lineHeight: 1.16,
        showSource: false,
        foldedSource: true,
      );
    }

    for (final size in candidates) {
      final lineH = size <= 9.5 ? 1.18 : 1.26;
      final height = measure(translation, size, lineH, FontWeight.w500);
      if (height <= maxHeight) {
        return _BubbleTextFit(
          translationFontSize: size,
          sourceFontSize: 8.0,
          lineHeight: lineH,
          showSource: false,
          foldedSource: false,
          fittedHeight: height,
        );
      }
    }
    return const _BubbleTextFit(
      translationFontSize: 9.0,
      sourceFontSize: 8.0,
      lineHeight: 1.16,
      showSource: false,
      foldedSource: false,
    );
  }
}

class _BubbleInput extends StatelessWidget {
  const _BubbleInput({
    required this.claim,
    required this.release,
    required this.child,
  });

  final ValueChanged<int>? claim, release;
  final Widget child;

  @override
  Widget build(BuildContext context) => MetaData(
    metaData: ReaderTranslationOverlay,
    child: Listener(
      onPointerDown: (event) => claim?.call(event.pointer),
      onPointerUp: (event) => release?.call(event.pointer),
      onPointerCancel: (event) => release?.call(event.pointer),
      onPointerPanZoomStart: (event) => claim?.call(event.pointer),
      onPointerPanZoomEnd: (event) => release?.call(event.pointer),
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        // The inner Scrollable registers first while it can still scroll.
        // Consume the remainder at either edge, or over a short translation.
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => event.respond(allowPlatformDefault: false),
        );
      },
      // A short translation or a collapsed pill has no active scrollable.
      // Claim its drags before the outer continuous page list can scroll.
      child: GestureDetector(
        excludeFromSemantics: true,
        onVerticalDragUpdate: (_) {},
        child: child,
      ),
    ),
  );
}

class _ExpandedTranslationBubble extends StatefulWidget {
  const _ExpandedTranslationBubble({
    required this.entry,
    required this.label,
    required this.sourceText,
    required this.displayTranslation,
    required this.layout,
    required this.size,
    required this.hPad,
    required this.vPad,
    required this.radius,
    required this.bg,
    required this.border,
    required this.primaryText,
    required this.secondaryText,
    required this.accent,
    required this.darkSurface,
    required this.badgeMode,
    required this.onToggle,
    this.onOpenPanel,
    this.onClaimPointer,
    this.onReleasePointer,
  });

  final ReaderTranslationOverlayEntry entry;
  final String label;
  final String sourceText;
  final String displayTranslation;
  final _BubbleTextFit layout;
  final Size size;
  final double hPad;
  final double vPad;
  final double radius;
  final Color bg;
  final Color border;
  final Color primaryText;
  final Color secondaryText;
  final Color accent;
  final bool darkSurface;
  final ReaderTranslationBubbleBadgeMode badgeMode;
  final VoidCallback onToggle;
  final VoidCallback? onOpenPanel;
  final ValueChanged<int>? onClaimPointer;
  final ValueChanged<int>? onReleasePointer;

  @override
  State<_ExpandedTranslationBubble> createState() =>
      _ExpandedTranslationBubbleState();
}

class _ExpandedTranslationBubbleState
    extends State<_ExpandedTranslationBubble> {
  bool _hovered = false;

  bool get _showBadge => switch (widget.badgeMode) {
    ReaderTranslationBubbleBadgeMode.always => true,
    ReaderTranslationBubbleBadgeMode.hidden => false,
    ReaderTranslationBubbleBadgeMode.onHover => _hovered,
  };

  static const _badgePadding = EdgeInsets.symmetric(horizontal: 5, vertical: 2);
  static const _badgeBorder = .8;
  static const _badgeOffset = 2.0;
  static const _badgeIconSize = 10.0;
  static const _badgeStyle = TextStyle(
    fontSize: 9.5,
    fontWeight: FontWeight.w700,
    height: 1,
  );

  // A badge is optional. Keep fitted text readable on hover and reserve at
  // least one full line for a translation that already needs scrolling.
  double? _badgeInset(BuildContext context) {
    if (!_showBadge) return null;
    final layout = widget.layout;
    final scaler = MediaQuery.textScalerOf(context);
    final prefix = layout.foldedSource ? tr('日') : '';
    final painter = TextPainter(
      text: TextSpan(
        text: '$prefix${widget.label}',
        style: DefaultTextStyle.of(context).style.merge(_badgeStyle),
      ),
      textScaler: scaler,
      textDirection: Directionality.of(context),
    )..layout();
    final label = painter.size;
    painter.dispose();
    final pillWidth = _badgePadding.horizontal + 2 * _badgeBorder;
    final width =
        label.width +
        pillWidth +
        2 +
        _badgeIconSize +
        (widget.entry.isManualCorrection ? 6 : 0) +
        (layout.foldedSource ? pillWidth + 2 : 0);
    if (width + 2 * _badgeOffset > widget.size.width) return null;
    final inset =
        _badgeOffset +
        math.max(label.height, _badgeIconSize) +
        _badgePadding.vertical +
        2 * _badgeBorder;
    final content =
        layout.fittedHeight ??
        (scaler.scale(layout.translationFontSize) * layout.lineHeight)
            .ceilToDouble();
    return inset + widget.vPad + 2 + content <= widget.size.height
        ? inset
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final layout = widget.layout;
    final badgeInset = _badgeInset(context);
    return _BubbleInput(
      claim: widget.onClaimPointer,
      release: widget.onReleasePointer,
      child: MouseRegion(
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Semantics(
                button: true,
                label: trf('第 {label} 条译文：{text}', {
                  'label': widget.label,
                  'text': widget.displayTranslation,
                }),
                child: Tooltip(
                  message: layout.foldedSource
                      ? trf('原文：{sourceText}\n点击隐藏此条译文', {
                          'sourceText': widget.sourceText,
                        })
                      : tr('点击隐藏此条译文'),
                  excludeFromSemantics: true,
                  child: GestureDetector(
                    key: ValueKey('translation-bubble-${entry.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onToggle,
                    onLongPress: widget.onOpenPanel,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(
                        widget.hPad,
                        badgeInset ?? widget.vPad,
                        widget.hPad,
                        widget.vPad,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: widget.bg,
                        borderRadius: BorderRadius.circular(widget.radius),
                        border: Border.all(color: widget.border, width: 0.9),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1E000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (layout.showSource) ...[
                              Text(
                                widget.sourceText,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: layout.sourceFontSize,
                                  height: layout.lineHeight,
                                  color: widget.secondaryText,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2.5,
                                ),
                                child: Divider(
                                  height: 1,
                                  thickness: 0.5,
                                  color: widget.border,
                                ),
                              ),
                            ],
                            Text(
                              widget.displayTranslation,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: layout.translationFontSize,
                                height: layout.lineHeight,
                                fontWeight: FontWeight.w500,
                                color: widget.primaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (badgeInset != null)
              Positioned(
                right: _badgeOffset,
                top: _badgeOffset,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (layout.foldedSource)
                      Tooltip(
                        message: trf('原文已折叠：{sourceText}', {
                          'sourceText': widget.sourceText,
                        }),
                        child: Container(
                          margin: const EdgeInsets.only(right: 2),
                          padding: _badgePadding,
                          decoration: BoxDecoration(
                            color: widget.bg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: widget.border,
                              width: _badgeBorder,
                            ),
                          ),
                          child: Text(
                            tr('日'),
                            style: _badgeStyle.copyWith(color: widget.accent),
                          ),
                        ),
                      ),
                    Tooltip(
                      message: trf('隐藏第 {widgetLabel} 条译文', {
                        'widgetLabel': widget.label,
                      }),
                      child: GestureDetector(
                        key: ValueKey('translation-bubble-hide-${entry.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onToggle,
                        child: Container(
                          padding: _badgePadding,
                          decoration: BoxDecoration(
                            color: widget.bg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: widget.border,
                              width: _badgeBorder,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.label,
                                style: _badgeStyle.copyWith(
                                  color: widget.accent,
                                ),
                              ),
                              if (entry.isManualCorrection) ...[
                                const SizedBox(width: 2),
                                Container(
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: widget.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                              const SizedBox(width: 2),
                              Icon(
                                CupertinoIcons.eye_slash,
                                size: _badgeIconSize,
                                color: widget.secondaryText,
                              ),
                            ],
                          ),
                        ),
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
}

class _BubbleTextFit {
  const _BubbleTextFit({
    required this.translationFontSize,
    required this.sourceFontSize,
    required this.lineHeight,
    required this.showSource,
    required this.foldedSource,
    this.fittedHeight,
  });

  final double translationFontSize;
  final double sourceFontSize;
  final double lineHeight;
  final bool showSource;
  final bool foldedSource;
  final double? fittedHeight;
}
