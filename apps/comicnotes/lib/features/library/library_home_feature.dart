import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

const _fontFallback = ['PingFang SC'];

/// The most recently read volume, with its original artwork and resume action.
class HomeReadingFeature extends StatelessWidget {
  const HomeReadingFeature({
    super.key,
    required this.cover,
    required this.title,
    required this.volume,
    required this.position,
    required this.progress,
    required this.percentageOnly,
    required this.onContinue,
    required this.onDetails,
    required this.onMenu,
  });

  final Widget cover;
  final String title, volume, position;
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
        const CustomSemanticsAction(label: '更多作品操作'): () {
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
            palette.dark ? .04 : .06,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            side: BorderSide(color: palette.separator),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 600;
              final coverWidth = wide
                  ? (constraints.maxWidth >= 820 ? 176.0 : 160.0)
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
              return Padding(
                padding: EdgeInsets.all(wide ? CNSpace.xl : CNSpace.sm),
                child: wide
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
                    .copyWith(
                      color: palette.textPrimary,
                      fontFamilyFallback: _fontFallback,
                    ),
          ),
        ),
        if (volume.isNotEmpty && volume != title) ...[
          SizedBox(height: wide ? CNSpace.xs : CNSpace.xxs),
          Text(
            volume,
            style: CNTypography.body.copyWith(
              color: palette.textSecondary,
              fontFamilyFallback: _fontFallback,
            ),
          ),
        ],
        SizedBox(height: wide ? CNSpace.md : CNSpace.xs),
        Semantics(
          label: '阅读进度',
          value: !percentageOnly && percent != null
              ? '$position，$percent'
              : progressLabel,
          excludeSemantics: true,
          child: Text(
            progressLabel,
            style: CNTypography.label.copyWith(
              color: palette.textSecondary,
              fontFamilyFallback: _fontFallback,
            ),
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
        CNTypography.body.copyWith(fontFamilyFallback: _fontFallback),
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
          child: const Text('继续阅读'),
        ),
        TextButton(
          style: style.copyWith(
            foregroundColor: WidgetStatePropertyAll(palette.accent),
          ),
          onPressed: onDetails,
          child: const Text('查看作品详情'),
        ),
      ],
    );
  }
}
