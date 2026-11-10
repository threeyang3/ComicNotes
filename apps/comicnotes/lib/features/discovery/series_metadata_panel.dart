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

class SeriesCredits extends StatelessWidget {
  const SeriesCredits({
    super.key,
    this.author,
    this.publisher,
    this.onBrowseAuthor,
  });

  final String? author, publisher;
  final ValueChanged<String>? onBrowseAuthor;

  @override
  Widget build(BuildContext context) {
    final author = this.author?.trim() ?? '';
    final publisher = this.publisher?.trim() ?? '';
    if (author.isEmpty && publisher.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: CNSpace.xxs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (author.isNotEmpty)
            onBrowseAuthor == null
                ? _SeriesCredit.author(author)
                : TextButton(
                    key: const ValueKey('series-author-link'),
                    onPressed: () => onBrowseAuthor!(author),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      alignment: Alignment.centerLeft,
                    ),
                    child: _SeriesCredit.author(author),
                  ),
          if (author.isNotEmpty && publisher.isNotEmpty)
            const SizedBox(height: CNSpace.xxs),
          if (publisher.isNotEmpty) _SeriesCredit.publisher(publisher),
        ],
      ),
    );
  }
}

class _SeriesCredit extends StatelessWidget {
  const _SeriesCredit.author(this.value)
    : _label = '作者',
      _icon = CupertinoIcons.person_crop_circle,
      _emphasized = true;

  const _SeriesCredit.publisher(this.value)
    : _label = '出版社',
      _icon = CupertinoIcons.book,
      _emphasized = false;

  final String value, _label;
  final IconData _icon;
  final bool _emphasized;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Tooltip(
      message: '$_label\n$value',
      excludeFromSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: _emphasized
                  ? palette.accent.withValues(alpha: .12)
                  : palette.hover,
              borderRadius: CNRadius.surface,
            ),
            alignment: Alignment.center,
            child: Icon(
              _icon,
              size: 12,
              color: _emphasized ? palette.accent : palette.textSecondary,
            ),
          ),
          const SizedBox(width: CNSpace.xxs),
          Flexible(
            child: Text(
              value,
              maxLines: _emphasized ? null : 1,
              overflow: _emphasized
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              semanticsLabel: '$_label，$value',
              style: CNTypography.bodySecondary.copyWith(
                color: _emphasized
                    ? palette.textPrimary
                    : palette.textSecondary,
                fontWeight: _emphasized ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum SeriesMetadataAction {
  match('匹配在线资料'),
  rematch('重新匹配'),
  refresh('刷新在线资料'),
  restoreDescription('使用 Bangumi 简介'),
  unlink('解除关联…');

  const SeriesMetadataAction(this.label);

  final String label;

  static List<SeriesMetadataAction> available(
    ComicDiscovery model,
    String seriesId,
  ) {
    final data = model.store.metadata(seriesId);
    if (data == null) return [match];
    final onlineDescription = data['summary'];
    final savedDescription = model.catalog
        .findSeries(SeriesId(seriesId))
        ?.description;
    return [
      rematch,
      refresh,
      if (onlineDescription is String &&
          onlineDescription.trim().isNotEmpty &&
          savedDescription?.trim().isNotEmpty != true)
        restoreDescription,
      unlink,
    ];
  }

  Future<void> run(
    BuildContext context, {
    required ComicDiscovery model,
    required String seriesId,
    required String title,
  }) async {
    if (model.busy) return;
    switch (this) {
      case match:
      case rematch:
        final previous = model.store.metadata(seriesId);
        final original = previous == null
            ? ''
            : SeriesMetadata(previous).originalTitle;
        final selected = await showBangumiMatchDialog(
          context,
          title: original.isEmpty ? title : original,
          search: (query) => model.searchMetadata(query, refresh: true),
          initialResults: this == match
              ? model.initialMatchCandidates(seriesId, title.trim())
              : null,
        );
        if (selected != null && context.mounted) {
          await model.bindMetadata(seriesId, selected);
        }
      case refresh:
        await model.refreshMetadata(seriesId);
      case restoreDescription:
        model.restoreOnlineDescription(seriesId);
      case unlink:
        final confirmed = await cnConfirm(
          context,
          title: '解除 Bangumi 关联？',
          message: '已采纳的在线资料和题材会移除，作品资料及人工编辑会保留。',
          confirm: '解除关联',
        );
        if (confirmed && context.mounted) model.removeMetadata(seriesId);
    }
  }
}

class SeriesMetadataPanel extends StatelessWidget {
  const SeriesMetadataPanel({
    super.key,
    required this.model,
    required this.seriesId,
    required this.title,
    this.author,
    this.onBrowseAuthor,
    this.appPreferences,
    this.relatedLinks,
  });
  final ComicDiscovery model;
  final String seriesId, title;
  final String? author;
  final ValueChanged<String>? onBrowseAuthor;
  final AppPreferencesStore? appPreferences;
  final Widget? relatedLinks;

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
          SeriesCredits(
            author: author,
            publisher: publisher,
            onBrowseAuthor: onBrowseAuthor,
          ),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (data == null)
                TextButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => SeriesMetadataAction.match.run(
                          context,
                          model: model,
                          seriesId: seriesId,
                          title: title,
                        ),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text(SeriesMetadataAction.match.label),
                )
              else ...[
                if (canChoose)
                  CNPopupMenuButton<SeriesRatingSource>(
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
                IconButton(
                  tooltip: '打开 Bangumi 条目',
                  onPressed: () => _openSource(data),
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(30),
                    fixedSize: const Size.square(30),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Image.asset(
                    'assets/series_links/bangumi.png',
                    width: 16,
                    height: 16,
                    excludeFromSemantics: true,
                  ),
                ),
              ],
              ?relatedLinks,
            ],
          ),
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
            Text('条目日期：$date'),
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
