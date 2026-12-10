import 'dart:math' as math;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/cupertino.dart';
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
    this.darkSurface = false,
  });

  final List<PositionedTranslationOverlay> items;
  final ReaderTranslationOverlayMode mode;
  final Set<String> collapsedIds;
  final ValueChanged<String> onToggleBubble;
  final ReaderTranslationBubbleBadgeMode badgeMode;
  final VoidCallback? onOpenPanel;
  final bool darkSurface;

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

    if (collapsed) {
      const badgeW = 24.0;
      const badgeH = 18.0;
      final left = (rawLeft + math.max(0.0, rawWidth - badgeW))
          .clamp(3.0, math.max(3.0, pageWidth - badgeW - 3.0))
          .toDouble();
      final top = rawTop
          .clamp(3.0, math.max(3.0, pageHeight - badgeH - 3.0))
          .toDouble();
      return Positioned(
        left: left,
        top: top,
        child: Tooltip(
          message: trf('显示第 {label} 条译文', {'label': label}),
          child: GestureDetector(
            key: ValueKey('translation-bubble-expand-${entry.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onToggleBubble(entry.id),
            child: Container(
              height: badgeH,
              constraints: const BoxConstraints(minWidth: badgeW),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: darkSurface
                    ? const Color(0xE0182430)
                    : const Color(0xEBFFFFFF),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: darkSurface
                      ? const Color(0xAA6EB0DE)
                      : const Color(0xCC1B6CA3),
                  width: 1,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 4,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  color: darkSurface
                      ? const Color(0xFFEAF4FB)
                      : const Color(0xFF14527B),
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
        .clamp(28.0, math.max(28.0, pageWidth - 6.0))
        .toDouble();
    final bubbleH = (rawHeight + padOut * 2)
        .clamp(24.0, math.max(24.0, pageHeight - 6.0))
        .toDouble();
    final left = (rawLeft - padOut)
        .clamp(3.0, math.max(3.0, pageWidth - bubbleW - 3.0))
        .toDouble();
    final top = (rawTop - padOut)
        .clamp(3.0, math.max(3.0, pageHeight - bubbleH - 3.0))
        .toDouble();

    final hPad = bubbleW < 54 ? 3.5 : 5.5;
    final vPad = bubbleH < 44 ? 3.0 : 5.0;
    // Account for border stroke and subtle glyph descent so the last line never clips.
    final innerW = math.max(16.0, bubbleW - hPad * 2 - 2.0);
    final innerH = math.max(14.0, bubbleH - vPad * 2 - 4.0);

    final bg = darkSurface ? const Color(0xF015212D) : const Color(0xF7FFFFFF);
    final border = darkSurface
        ? const Color(0x4D94C2E2)
        : const Color(0x42142333);
    final primaryText = darkSurface
        ? const Color(0xFFF3F6F9)
        : const Color(0xFF142333);
    final secondaryText = darkSurface
        ? const Color(0xFF9EB1C2)
        : const Color(0xFF5D6C7B);
    final accent = darkSurface
        ? const Color(0xFF7CBCE8)
        : const Color(0xFF14527B);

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
        hPad: hPad,
        vPad: vPad,
        radius: radius,
        bg: bg,
        border: border,
        primaryText: primaryText,
        secondaryText: secondaryText,
        accent: accent,
        darkSurface: darkSurface,
        badgeMode: badgeMode,
        onToggle: () => onToggleBubble(entry.id),
        onOpenPanel: onOpenPanel,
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
    const candidates = [13.0, 12.0, 11.0, 10.0, 9.2, 8.5, 7.8];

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
      return painter.height;
    }

    if (source != null) {
      for (final size in candidates) {
        final lineH = size <= 9.2 ? 1.15 : 1.24;
        final srcSize = math.max(7.0, size * 0.82);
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
          );
        }
      }
      // Bilingual text did not fit inside the bubble even at minimum legible
      // size: fold the original line behind the compact `日` indicator and fit
      // the Chinese translation cleanly without spilling outside the bubble.
      for (final size in candidates) {
        final lineH = size <= 9.2 ? 1.16 : 1.25;
        if (measure(translation, size, lineH, FontWeight.w500) <= maxHeight) {
          return _BubbleTextFit(
            translationFontSize: size,
            sourceFontSize: 7.0,
            lineHeight: lineH,
            showSource: false,
            foldedSource: true,
          );
        }
      }
      return const _BubbleTextFit(
        translationFontSize: 7.8,
        sourceFontSize: 7.0,
        lineHeight: 1.14,
        showSource: false,
        foldedSource: true,
      );
    }

    for (final size in candidates) {
      final lineH = size <= 9.2 ? 1.16 : 1.26;
      if (measure(translation, size, lineH, FontWeight.w500) <= maxHeight) {
        return _BubbleTextFit(
          translationFontSize: size,
          sourceFontSize: 7.0,
          lineHeight: lineH,
          showSource: false,
          foldedSource: false,
        );
      }
    }
    return const _BubbleTextFit(
      translationFontSize: 7.8,
      sourceFontSize: 7.0,
      lineHeight: 1.14,
      showSource: false,
      foldedSource: false,
    );
  }
}

class _ExpandedTranslationBubble extends StatefulWidget {
  const _ExpandedTranslationBubble({
    required this.entry,
    required this.label,
    required this.sourceText,
    required this.displayTranslation,
    required this.layout,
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
  });

  final ReaderTranslationOverlayEntry entry;
  final String label;
  final String sourceText;
  final String displayTranslation;
  final _BubbleTextFit layout;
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

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final layout = widget.layout;
    final showBadge = _showBadge;
    return MouseRegion(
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
            child: Tooltip(
              message: layout.foldedSource
                  ? trf('原文：{sourceText}\n点击隐藏此条译文', {
                      'sourceText': widget.sourceText,
                    })
                  : tr('点击隐藏此条译文'),
              child: GestureDetector(
                key: ValueKey('translation-bubble-${entry.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.onToggle,
                onLongPress: widget.onOpenPanel,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.hPad,
                    vertical: widget.vPad,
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
                            padding: const EdgeInsets.symmetric(vertical: 2.5),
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
          if (showBadge)
            Positioned(
              right: -4,
              top: -7,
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: widget.darkSurface
                              ? const Color(0xE6223446)
                              : const Color(0xF0E6F0F7),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: widget.border, width: 0.8),
                        ),
                        child: Text(
                          '日',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                            color: widget.accent,
                          ),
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: widget.darkSurface
                              ? const Color(0xE6182430)
                              : const Color(0xF2FFFFFF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: widget.border, width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.label,
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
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
                              size: 9.5,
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
  });

  final double translationFontSize;
  final double sourceFontSize;
  final double lineHeight;
  final bool showSource;
  final bool foldedSource;
}
