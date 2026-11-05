import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import '../settings/app_preferences.dart';
import 'bangumi_collection_panel.dart';
import 'bangumi_match_dialog.dart';
import 'comic_discovery.dart';
import 'series_metadata.dart';

Future<bool> openSeriesMetadataLink(Uri link) async =>
    await const MethodChannel(
      'comicnotes/platform',
    ).invokeMethod<bool>('openMetadataLink', {'url': link.toString()}) ==
    true;

class SeriesMetadataPanel extends StatelessWidget {
  const SeriesMetadataPanel({
    super.key,
    required this.model,
    required this.seriesId,
    required this.title,
    this.appPreferences,
  });
  final ComicDiscovery model;
  final String seriesId, title;
  final AppPreferencesStore? appPreferences;
  Future<void> match(BuildContext context) async {
    if (model.busy) return;
    final previous = model.store.metadata(seriesId);
    final original = previous == null
        ? ''
        : SeriesMetadata(previous).originalTitle;
    final selected = await showBangumiMatchDialog(
      context,
      title: original.isEmpty ? title : original,
      search: (query) => model.searchMetadata(query, refresh: true),
    );
    if (selected != null && context.mounted) {
      await model.bindMetadata(seriesId, selected);
    }
  }

  Future<void> _unlink(BuildContext context) async {
    final confirmed = await cnConfirm(
      context,
      title: '解除 Bangumi 关联？',
      message: '已采纳的在线资料和题材会移除，作品资料及人工编辑会保留。',
      confirm: '解除关联',
    );
    if (confirmed && context.mounted) model.removeMetadata(seriesId);
  }

  Future<void> _openSource(Map<String, dynamic> data) async {
    final link = 'https://bgm.tv/subject/${data['id']}';
    try {
      await openSeriesMetadataLink(Uri.parse(link));
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: link));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model, model.bangumiAccount, appPreferences]),
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      final onlineDescription = data?['summary'];
      final canRestoreDescription =
          onlineDescription is String &&
          onlineDescription.trim().isNotEmpty &&
          model.catalog
                  .findSeries(SeriesId(seriesId))
                  ?.description
                  ?.trim()
                  .isNotEmpty !=
              true;
      final dark = Theme.of(context).brightness == Brightness.dark;
      final palette = CNPalette.of(context);
      final gold = dark ? const Color(0xFFF1C46D) : const Color(0xFF996700);
      final community = switch (data?['score']) {
        final num score when score > 0 => score,
        _ => null,
      };
      final personal = switch (data?['id']) {
        final int id => model.bangumiAccount?.cachedCollection(id)?.rating,
        _ => null,
      };
      final usePersonal =
          personal != null &&
          (community == null ||
              appPreferences?.value.seriesRatingSource ==
                  SeriesRatingSource.personal);
      final score = usePersonal ? personal : community;
      final canChoose =
          community != null && personal != null && appPreferences != null;
      final ratingValue = score?.toStringAsFixed(usePersonal ? 0 : 1);
      final rating = ratingValue == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, color: gold, size: 15),
                const SizedBox(width: 4),
                Text(
                  ratingValue,
                  semanticsLabel:
                      '${usePersonal ? '我的评分' : '社区评分'} $ratingValue',
                  style: TextStyle(fontWeight: FontWeight.w600, color: gold),
                ),
                if (usePersonal || canChoose) ...[
                  const SizedBox(width: 4),
                  Text(
                    usePersonal ? '我的' : '社区',
                    style: CNTypography.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
                if (canChoose)
                  Icon(
                    Icons.expand_more_rounded,
                    size: 14,
                    color: palette.textSecondary,
                  ),
              ],
            );
      final publisher = data == null ? null : SeriesMetadata(data).publisher;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data == null)
            TextButton.icon(
              onPressed: model.busy ? null : () => match(context),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
              ),
              icon: const Icon(Icons.auto_awesome_outlined, size: 16),
              label: const Text('匹配在线资料'),
            )
          else ...[
            if (publisher != null)
              Text(
                publisher,
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (canChoose)
                  PopupMenuButton<SeriesRatingSource>(
                    tooltip: '选择评分来源',
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        checked: !usePersonal,
                        value: SeriesRatingSource.community,
                        child: const Text('社区评分'),
                      ),
                      CheckedPopupMenuItem(
                        checked: usePersonal,
                        value: SeriesRatingSource.personal,
                        child: const Text('我的评分'),
                      ),
                    ],
                    onSelected: appPreferences!.setSeriesRatingSource,
                    child: SizedBox(height: 28, child: rating),
                  )
                else
                  ?rating,
                TextButton(
                  onPressed: () => _openSource(data),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Bangumi'),
                ),
                CNGlass(
                  background: false,
                  child: PopupMenuButton<String>(
                    tooltip: '在线资料选项',
                    enabled: !model.busy,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      CupertinoIcons.ellipsis,
                      size: 17,
                      color: palette.textSecondary,
                    ),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        height: 30,
                        value: 'match',
                        child: Text('重新匹配'),
                      ),
                      const PopupMenuItem(
                        height: 30,
                        value: 'refresh',
                        child: Text('刷新在线资料'),
                      ),
                      if (canRestoreDescription)
                        const PopupMenuItem(
                          height: 30,
                          value: 'restoreDescription',
                          child: Text('使用 Bangumi 简介'),
                        ),
                      const PopupMenuItem(
                        height: 30,
                        value: 'unlink',
                        child: Text('解除关联…'),
                      ),
                    ],
                    onSelected: (action) {
                      if (action == 'match') match(context);
                      if (action == 'refresh') model.refreshMetadata(seriesId);
                      if (action == 'restoreDescription') {
                        model.restoreOnlineDescription(seriesId);
                      }
                      if (action == 'unlink') _unlink(context);
                    },
                  ),
                ),
              ],
            ),
          ],
          if (model.busy)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: SizedBox(
                width: 120,
                child: LinearProgressIndicator(minHeight: 2),
              ),
            ),
          if (model.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                model.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      );
    },
  );
}

class SeriesPublicationStatus extends StatelessWidget {
  const SeriesPublicationStatus({
    super.key,
    required this.model,
    required this.seriesId,
    required this.onPressed,
  });

  final ComicDiscovery model;
  final String seriesId;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final count = model.wikipedia?.publicationVolumeCount(seriesId);
      if (count == null) return const SizedBox.shrink();
      return TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: CNPalette.of(context).textSecondary,
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text('$count 卷', semanticsLabel: '查看出版参考，$count 卷'),
      );
    },
  );
}

class SeriesPublicationReferenceDetails extends StatelessWidget {
  const SeriesPublicationReferenceDetails({
    super.key,
    required this.model,
    required this.seriesId,
  });

  final ComicDiscovery model;
  final String seriesId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final record = model.store.metadataRecord(seriesId);
      if (record == null) return const SizedBox.shrink();
      final time = DateTime.tryParse(record.recordedAt)?.toLocal();
      final data = record.data;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Bangumi · 已保存资料'),
          const Text('日版普通单行本口径未核实。'),
          if (data['volumeCount'] case final int count when count > 0)
            Text('条目卷数记录：$count'),
          if (data['legacyVolumeCount'] case final int legacy
              when legacy > 0 && legacy != data['volumeCount'])
            Text('历史卷数记录：$legacy'),
          if (data['latestVerifiedVolume'] case final int latest
              when latest > 0)
            Text('条目最高卷号记录：$latest'),
          if (data['releaseDate'] case final String date when date.isNotEmpty)
            Text('系列条目日期：$date'),
          if (time != null)
            Text(
              '记录于 ${time.toIso8601String().substring(0, 16).replaceFirst('T', ' ')}',
            ),
          if (data['id'] case final int id when id > 0)
            TextButton(
              onPressed: () async {
                final link = Uri.https('bgm.tv', '/subject/$id');
                try {
                  if (await openSeriesMetadataLink(link)) return;
                } on MissingPluginException {
                  // Copy the link when a native opener is unavailable.
                }
                await Clipboard.setData(ClipboardData(text: link.toString()));
              },
              child: const Text('查看 Bangumi 原文'),
            ),
        ],
      );
    },
  );
}

class SeriesMetadataTagsPanel extends StatelessWidget {
  const SeriesMetadataTagsPanel({
    super.key,
    required this.model,
    required this.seriesId,
    this.appPreferences,
  });

  final ComicDiscovery model;
  final String seriesId;
  final AppPreferencesStore? appPreferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      if (data == null) return const SizedBox.shrink();
      final subjectId = data['id'];
      final tags = data['tags'];
      return BangumiCollectionPanel(
        account: model.bangumiAccount,
        subjectId: subjectId is int ? subjectId : null,
        communityTags: tags is List
            ? tags.whereType<String>().take(8).toList(growable: false)
            : const [],
        appPreferences: appPreferences,
      );
    },
  );
}
