import 'package:comicnotes_design/comicnotes_design.dart'
    show CNColors, CNPalette, CNPosterPlaceholder, CNSkin;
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
                dark ? '深色' : '浅色',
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
              title: const ['月与海', '纸飞机', '星际旅人'][index % 3],
              seed: 'settings-book-$index',
              showTitle: false,
            ),
            if (badge)
              Positioned(
                top: 2,
                left: 2,
                child: ColoredBox(
                  color: palette.canvas,
                  child: Text(
                    '连载中',
                    style: TextStyle(fontSize: 5, color: palette.accent),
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
          Expanded(child: caption('第 ${index + 1} 卷')),
          if (reading)
            value == 'buttons'
                ? Icon(
                    index == 0
                        ? CupertinoIcons.circle
                        : CupertinoIcons.circle_filled,
                    size: 9,
                    color: index == 0 ? palette.textTertiary : CNColors.success,
                  )
                : caption(
                    index == 0 ? '未读' : '已读',
                    color: palette.textSecondary,
                  ),
        ],
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          color: reading && value == 'tinted' && index == 1
              ? CNColors.success.withValues(alpha: .18)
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
                      caption('第 1 卷'),
                      caption('64%', color: palette.accent),
                    ],
                  )
                else ...[
                  caption('第 1 卷'),
                  LinearProgressIndicator(
                    value: .64,
                    minHeight: 2,
                    color: palette.accent,
                  ),
                  caption('第 64 / 100 页'),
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
                  Text(
                    const ['月与海', '纸飞机', '星际旅人'][i % 3],
                    style: const TextStyle(fontSize: 5.5),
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
  Widget build(BuildContext context) => Container(
    width: compact ? 26 : 94,
    height: compact ? 16 : 48,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: palette.canvas,
      border: Border.all(color: palette.separator),
      borderRadius: BorderRadius.circular(compact ? 3 : 6),
    ),
    child: Row(
      children: [
        ColoredBox(
          color: palette.sidebar,
          child: SizedBox(width: compact ? 7 : 25, height: double.infinity),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.all(compact ? 3 : 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: compact ? 2 : 4,
              children: [
                ColoredBox(
                  color: palette.accent,
                  child: SizedBox(
                    width: compact ? 8 : 23,
                    height: compact ? 2 : 4,
                  ),
                ),
                Expanded(
                  child: Row(
                    spacing: compact ? 2 : 4,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < 3; i++)
                        Expanded(
                          child: ColoredBox(color: palette.surfaceElevated),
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
