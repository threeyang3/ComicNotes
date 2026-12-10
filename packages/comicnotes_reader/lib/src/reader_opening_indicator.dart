import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// The same opening feedback in the library and while the first page renders.
class ReaderOpeningIndicator extends StatelessWidget {
  const ReaderOpeningIndicator({
    super.key,
    this.title,
    this.onCancel,
    this.blockBackground = false,
  });

  final String? title;
  final VoidCallback? onCancel;
  final bool blockBackground;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    const radius = 14.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (onCancel != null)
          if (blockBackground)
            const ModalBarrier(dismissible: false, color: Color(0x24000000))
          else
            const IgnorePointer(child: ColoredBox(color: Color(0x24000000))),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Semantics(
              liveRegion: true,
              child: CNLiquidGlass(
                radius: radius,
                enabled: ModalRoute.isCurrentOf(context) != false,
                fallbackDecoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: highContrast
                        ? palette.textSecondary
                        : Theme.of(context).colorScheme.outlineVariant,
                    width: highContrast ? 1 : .5,
                  ),
                  boxShadow: [
                    if (!highContrast)
                      const BoxShadow(
                        color: Color(0x33000000),
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                  ],
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 300),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _OpeningPulse(color: palette.accent),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('正在打开漫画…'),
                                  style: TextStyle(
                                    color: palette.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (title case final String name
                                    when name.isNotEmpty)
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (onCancel != null) ...[
                            const SizedBox(width: 12),
                            TextButton(
                              key: const ValueKey('reader-cancel-opening'),
                              onPressed: onCancel,
                              child: Text(tr('取消')),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OpeningPulse extends StatefulWidget {
  const _OpeningPulse({required this.color});

  final Color color;

  @override
  State<_OpeningPulse> createState() => _OpeningPulseState();
}

class _OpeningPulseState extends State<_OpeningPulse> {
  Timer? _pulse;
  int _active = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _pulse?.cancel();
      _pulse = null;
    } else {
      _pulse ??= Timer.periodic(const Duration(milliseconds: 280), (_) {
        setState(() => _active = (_active + 1) % 3);
      });
    }
  }

  @override
  void dispose() {
    _pulse?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 3,
    children: [
      for (var dot = 0; dot < 3; dot++)
        AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: dot == _active ? 1 : .24,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: 5),
          ),
        ),
    ],
  );
}
