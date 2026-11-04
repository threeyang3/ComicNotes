import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  });
  final ComicDiscovery model;
  final String seriesId, title;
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

  Future<void> _openSource(Map<String, dynamic> data) async {
    final link = 'https://bgm.tv/subject/${data['id']}';
    try {
      await openSeriesMetadataLink(Uri.parse(link));
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: link));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      final dark = Theme.of(context).brightness == Brightness.dark;
      final palette = CNPalette.of(context);
      final gold = dark ? const Color(0xFFF1C46D) : const Color(0xFF996700);
      final score = data?['score'] as num?;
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
                if (score != null && score > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, color: gold, size: 15),
                      const SizedBox(width: 4),
                      Text(
                        score.toStringAsFixed(1),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: gold,
                        ),
                      ),
                    ],
                  ),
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
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        height: 30,
                        value: 'match',
                        child: Text('重新匹配'),
                      ),
                      PopupMenuItem(
                        height: 30,
                        value: 'refresh',
                        child: Text('刷新在线资料'),
                      ),
                    ],
                    onSelected: (action) {
                      if (action == 'match') match(context);
                      if (action == 'refresh') model.refreshMetadata(seriesId);
                    },
                  ),
                ),
              ],
            ),
            if ((data['votes'] as num? ?? 0) > 0)
              Text(
                '${data['votes']} 人评分',
                style: TextStyle(fontSize: 11, color: palette.textSecondary),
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
    this.showUnknown = false,
  });

  final ComicDiscovery model;
  final String seriesId;
  final bool showUnknown;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      final label = data == null ? null : SeriesMetadata(data).publicationLabel;
      if (label == null) {
        return showUnknown ? const Text('暂无出版参考') : const SizedBox.shrink();
      }
      final color = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFFA0DECB)
          : const Color(0xFF1B6956);
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 6, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: CNTypography.bodySecondary.copyWith(color: color),
              ),
            ),
          ],
        ),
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
      final palette = CNPalette.of(context);
      final style = TextStyle(fontSize: 11, color: palette.textSecondary);
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.only(top: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.separator)),
        ),
        child: Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('出版参考：Bangumi', style: style),
            if (time != null)
              Text(
                '记录于 ${time.toIso8601String().substring(0, 16).replaceFirst('T', ' ')}',
                style: style,
              ),
            Text('未注明版别', style: style),
          ],
        ),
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
