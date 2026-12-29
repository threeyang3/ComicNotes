import 'package:comicnotes_design/comicnotes_design.dart'
    show CNPalette, CNPosterPlaceholder, CNSkin;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'app_preferences.dart' show SeriesVolumeLayout;

class SkinSettingPreview extends StatelessWidget {
  const SkinSettingPreview({
    super.key,
    required this.skin,
    this.compact = false,
  });

  final CNSkin skin;
  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: compact ? 4 : 10,
    children: [
      for (final dark in [false, true])
        Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            _SkinWindow(
              palette: CNPalette.forSkin(skin, dark: dark),
              compact: compact,
            ),
            if (!compact)
              Text(
                dark ? tr('深色') : tr('浅色'),
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
    ],
  );
}

class LibrarySettingPreview extends StatelessWidget {
  const LibrarySettingPreview(this.id, this.value, {super.key});

  final String id;
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final size = double.tryParse(value.toString()) ?? 160;
    final volumeLayout = id == 'seriesVolumeLayout'
        ? SeriesVolumeLayout.values.byName(value as String)
        : null;
    final gallery = volumeLayout?.galleryCoverWidth;
    Widget book(int index, double width, {bool badge = false}) => SizedBox(
      width: width,
      height: width * 1.43,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CNPosterPlaceholder(
              title: [tr('月与海'), tr('纸飞机'), tr('星际旅人')][index % 3],
              seed: 'settings-book-$index',
              showTitle: false,
            ),
            if (badge)
              Positioned(
                top: 2,
                left: 2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.canvas.withValues(alpha: .9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 1,
                    ),
                    child: SizedBox(
                      width: 10,
                      height: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    Widget caption(String value, {Color? color}) => Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 8, height: 1.1, color: color),
    );

    Widget volume(int index, double width) {
      final reading = id == 'volumeReadingStyle';
      final card = Row(
        spacing: 4,
        children: [
          book(index, width),
          Expanded(child: caption(trf('第 {number} 卷', {'number': index + 1}))),
          if (reading)
            value == 'buttons'
                ? Icon(
                    index == 0
                        ? CupertinoIcons.circle
                        : CupertinoIcons.circle_filled,
                    size: 9,
                    color: index == 0 ? palette.textTertiary : palette.success,
                  )
                : caption(
                    index == 0 ? tr('未读') : tr('已读'),
                    color: palette.textSecondary,
                  ),
        ],
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          color: reading && value == 'tinted' && index == 1
              ? palette.success.withValues(alpha: .18)
              : palette.sidebar.withValues(alpha: .65),
        ),
        child: Padding(padding: const EdgeInsets.all(2), child: card),
      );
    }

    final width = gallery != null
        ? (gallery / 6.5).clamp(15.0, 29.0)
        : id.endsWith('CoverWidth')
        ? (size / 8.4).clamp(15.0, 29.0)
        : 24.0;
    final content = switch (id) {
      'volumeReadingStyle' => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 3,
        children: [volume(0, 9), volume(1, 9)],
      ),
      'seriesVolumeLayout' when gallery == null => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 3,
        children: [
          for (
            var i = 0;
            i < (volumeLayout == SeriesVolumeLayout.compact ? 3 : 2);
            i++
          )
            if (volumeLayout == SeriesVolumeLayout.adaptive)
              Row(
                spacing: 3,
                children: [
                  Expanded(child: volume(i * 2, 8)),
                  Expanded(child: volume(i * 2 + 1, 8)),
                ],
              )
            else
              volume(i, volumeLayout == SeriesVolumeLayout.compact ? 6.5 : 11),
        ],
      ),
      'homeProgressStyle' => Row(
        spacing: 6,
        children: [
          book(0, 24),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (value == 'percentage')
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      caption(tr('第 1 卷')),
                      caption('64%', color: palette.accent),
                    ],
                  )
                else ...[
                  caption(tr('第 1 卷')),
                  LinearProgressIndicator(
                    value: .64,
                    minHeight: 2,
                    color: palette.accent,
                  ),
                  caption(tr('第 64 / 100 页')),
                ],
              ],
            ),
          ),
        ],
      ),
      _ => Row(
        spacing: 4,
        children: [
          for (var i = 0; i < (100 / (width + 4)).floor(); i++)
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 2,
              children: [
                book(
                  i,
                  width,
                  badge: id == 'showPublicationStatusOnCovers' && value == true,
                ),
                if (id == 'showHomeComicTitles' && value == true)
                  SizedBox(
                    width: width,
                    child: Text(
                      [tr('月与海'), tr('纸飞机'), tr('星际旅人')][i % 3],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 7, color: palette.textPrimary),
                    ),
                  ),
              ],
            ),
        ],
      ),
    };
    return ExcludeSemantics(
      child: MediaQuery.withNoTextScaling(
        child: Container(
          width: 130,
          height: 58,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.canvas,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: palette.separator),
          ),
          child: Row(
            children: [
              ColoredBox(
                color: palette.sidebar,
                child: SizedBox(
                  width: 18,
                  height: double.infinity,
                  child: Icon(
                    CupertinoIcons.book,
                    size: 9,
                    color: palette.accent,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: content,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkinWindow extends StatelessWidget {
  const _SkinWindow({required this.palette, required this.compact});

  final CNPalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final radius = compact ? 3.5 : 7.0;
    return Container(
      width: compact ? 28 : 96,
      height: compact ? 18 : 50,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.canvas,
        border: Border.all(
          color: palette.separator.withValues(alpha: .9),
          width: compact ? .75 : 1,
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Row(
        children: [
          Container(
            width: compact ? 8 : 26,
            height: double.infinity,
            decoration: BoxDecoration(
              color: palette.sidebar,
              border: Border(
                right: BorderSide(
                  color: palette.separator.withValues(alpha: .65),
                  width: .5,
                ),
              ),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 1.5 : 4,
              vertical: compact ? 3 : 6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: compact ? 1.5 : 3.5,
              children: [
                Container(
                  height: compact ? 3 : 6,
                  decoration: BoxDecoration(
                    color: palette.selected,
                    borderRadius: BorderRadius.circular(compact ? 1 : 2.5),
                  ),
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.only(left: compact ? 1 : 2),
                  child: Container(
                    width: compact ? 2 : 3.5,
                    height: compact ? 1.5 : 3,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
                if (!compact) ...[
                  _line(palette.textTertiary.withValues(alpha: .35), 2.5),
                  _line(palette.textTertiary.withValues(alpha: .25), 2.5),
                ],
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(compact ? 2.5 : 6.5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: compact ? 2 : 4.5,
                children: [
                  Row(
                    spacing: compact ? 2 : 4,
                    children: [
                      Container(
                        width: compact ? 8 : 22,
                        height: compact ? 2.5 : 4.5,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(compact ? 1 : 2),
                        ),
                      ),
                      if (!compact)
                        Container(
                          width: 14,
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: palette.textSecondary.withValues(alpha: .35),
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                    ],
                  ),
                  Expanded(
                    child: Row(
                      spacing: compact ? 1.5 : 4,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < 3; i++)
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: palette.surfaceElevated,
                                borderRadius: BorderRadius.circular(
                                  compact ? 1 : 3,
                                ),
                                border: Border.all(
                                  color: palette.separator.withValues(
                                    alpha: .5,
                                  ),
                                  width: .5,
                                ),
                              ),
                              padding: compact
                                  ? EdgeInsets.zero
                                  : const EdgeInsets.all(2.5),
                              child: compact
                                  ? null
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      spacing: 1.5,
                                      children: [
                                        _line(
                                          palette.textPrimary.withValues(
                                            alpha: .42,
                                          ),
                                          2,
                                        ),
                                        FractionallySizedBox(
                                          widthFactor: i == 1 ? .6 : .8,
                                          child: _line(
                                            palette.textSecondary.withValues(
                                              alpha: .3,
                                            ),
                                            1.5,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(Color color, double height) => Container(
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );
}
