import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'bangumi_account.dart';
import 'bangumi_account_dialog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class BangumiCollectionPanel extends StatelessWidget {
  const BangumiCollectionPanel({
    super.key,
    required this.account,
    required this.subjectId,
    required this.communityTags,
    this.appPreferences,
  });

  final BangumiAccount? account;
  final int? subjectId;
  final List<String> communityTags;
  final AppPreferencesStore? appPreferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([account, appPreferences]),
    builder: (context, _) {
      final account = this.account;
      final profile = account?.profile;
      final subjectId = this.subjectId;
      final preferences = appPreferences?.value ?? const AppPreferences();
      final visibility = preferences.communityTagVisibility;
      final limit = preferences.communityTagLimit.maximum;
      final displayedCommunityTags =
          limit == null || communityTags.length <= limit
          ? communityTags
          : communityTags.take(limit).toList(growable: false);
      final showStatus =
          preferences.seriesReadingStatusSource ==
          SeriesReadingStatusSource.bangumi;
      final Widget content;
      if (account != null && profile != null && subjectId != null) {
        content = _CollectionDetails(
          key: ValueKey((account, profile, subjectId)),
          account: account,
          subjectId: subjectId,
          communityTags: displayedCommunityTags,
          visibility: visibility,
          showStatus: showStatus,
        );
      } else {
        final canConnect =
            account != null && subjectId != null && !account.busy;
        final showCommunity =
            displayedCommunityTags.isNotEmpty &&
            visibility.shows(hasPersonalTags: false);
        if (!canConnect && !showCommunity) {
          return const SizedBox.shrink();
        }
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            if (canConnect)
              TextButton.icon(
                onPressed: () => showBangumiAccountDialog(context, account),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  alignment: Alignment.centerLeft,
                ),
                icon: const Icon(CupertinoIcons.link, size: 14),
                label: Text(
                  account.restoreError == null
                      ? tr('连接 Bangumi 账号…')
                      : tr('重新连接 Bangumi 账号…'),
                ),
              ),
            if (showCommunity) _CommunityTags(tags: displayedCommunityTags),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showStatus) ...[
            const SizedBox(height: 16),
            Divider(height: 1, color: CNPalette.of(context).separator),
            const SizedBox(height: 12),
          ],
          content,
        ],
      );
    },
  );
}

class _CollectionDetails extends StatefulWidget {
  const _CollectionDetails({
    super.key,
    required this.account,
    required this.subjectId,
    required this.communityTags,
    required this.visibility,
    required this.showStatus,
  });

  final BangumiAccount account;
  final int subjectId;
  final List<String> communityTags;
  final CommunityTagVisibility visibility;
  final bool showStatus;

  @override
  State<_CollectionDetails> createState() => _CollectionDetailsState();
}

class _CollectionDetailsState extends State<_CollectionDetails> {
  late Future<BangumiCollection?> _collection = widget.account.collection(
    widget.subjectId,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<BangumiCollection?>(
    future: _collection,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      final collection = snapshot.data;
      final error = snapshot.error;
      final palette = CNPalette.of(context);
      final secondary = CNTypography.bodySecondary.copyWith(
        color: palette.textSecondary,
      );
      final progress = [
        if (collection?.isReading == true) ...[
          if ((collection?.volumes ?? 0) > 0)
            trf('已读 {volumes} 卷', {'volumes': collection!.volumes}),
          if ((collection?.chapters ?? 0) > 0)
            trf('已读 {chapters} 话', {'chapters': collection!.chapters}),
        ],
      ];
      final personalTags = collection?.tags ?? const <String>[];
      final hasPersonalTags = personalTags.isNotEmpty;
      final showCommunity =
          widget.communityTags.isNotEmpty &&
          widget.visibility.shows(hasPersonalTags: hasPersonalTags) &&
          (!loading || widget.visibility == CommunityTagVisibility.alwaysShow);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showStatus &&
              (collection?.statusLabel != null || error != null))
            Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (collection?.statusLabel case final String status)
                  Text([status, ...progress].join(' · '), style: secondary),
                IconButton(
                  tooltip: tr('刷新 Bangumi 收藏'),
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(28),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(CupertinoIcons.arrow_clockwise, size: 15),
                  onPressed: loading
                      ? null
                      : () => setState(() {
                          _collection = widget.account.collection(
                            widget.subjectId,
                            refresh: true,
                          );
                        }),
                ),
              ],
            ),
          if (widget.showStatus && loading)
            const SizedBox(
              width: 120,
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (widget.showStatus && error != null)
            Text(
              error is BangumiAccountException
                  ? error.message
                  : tr('暂时无法读取 Bangumi 收藏，请重试。'),
              style: secondary,
            ),
          if (hasPersonalTags) ...[
            const SizedBox(height: 4),
            _ColoredTags(tags: personalTags),
          ],
          if (showCommunity) ...[
            const SizedBox(height: 8),
            _CommunityTags(tags: widget.communityTags),
          ],
        ],
      );
    },
  );
}

class _CommunityTags extends StatelessWidget {
  const _CommunityTags({required this.tags});

  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('社区'),
          style: CNTypography.label.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 4),
        _ColoredTags(tags: tags, muted: true),
      ],
    );
  }
}

class _ColoredTags extends StatelessWidget {
  const _ColoredTags({required this.tags, this.muted = false});

  final List<String> tags;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = CNPalette.of(context);
    const lightColors = [
      Color(0xFF6B4BA0),
      Color(0xFF256D5C),
      Color(0xFF9F3E5D),
      Color(0xFF395F99),
    ];
    const darkColors = [
      Color(0xFFC5AFE9),
      Color(0xFF94CEB9),
      Color(0xFFE5A2B6),
      Color(0xFF9DBFEB),
    ];
    final colors = dark ? darkColors : lightColors;
    final highContrast = MediaQuery.highContrastOf(context);
    return Wrap(
      spacing: 7,
      runSpacing: 6,
      children: tags
          .map((tag) {
            final index = tag.codeUnits.fold(0, (sum, code) => sum + code);
            final color = muted
                ? palette.textSecondary
                : highContrast
                ? palette.textPrimary
                : palette.readableTextOn(
                    colors[index % colors.length],
                    palette.canvas,
                  );
            return Container(
              constraints: const BoxConstraints(maxWidth: 180),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: dark ? .13 : .09),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CNTypography.label.copyWith(color: color, fontSize: 11),
              ),
            );
          })
          .toList(growable: false),
    );
  }
}
