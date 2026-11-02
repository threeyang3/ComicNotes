import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'comic_discovery.dart';
import 'series_metadata.dart';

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
    String? query;
    if (CNNativeForms.available) {
      final values = await CNNativeForms.show(
        title: '匹配 Bangumi 漫画系列',
        fields: [
          {
            'id': 'query',
            'label': '作品名或条目链接',
            'value': title,
            'required': true,
          },
        ],
      );
      query = values?['query'] as String?;
    } else {
      query = await showDialog<String>(
        context: context,
        builder: (context) {
          var text = title;
          return CNDialog(
            title: const Text('搜索漫画系列'),
            content: TextFormField(
              initialValue: title,
              onChanged: (v) => text = v,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, text),
                child: const Text('搜索'),
              ),
            ],
          );
        },
      );
    }
    if (query == null ||
        query.trim().isEmpty ||
        !context.mounted ||
        model.busy) {
      return;
    }
    await model.lookup('series:$seriesId', title, query: query, refresh: true);
    if (!context.mounted) return;
    final key = model.groupKey('series:$seriesId', title);
    final candidates = model.candidates[key] ?? [];
    final selected = await showDialog<SeriesMetadata>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('选择作品系列'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (candidates.isEmpty)
                  Text(model.matchingErrors[key] ?? '未找到漫画系列，可以换关键词或粘贴条目链接。'),
                for (final value in candidates)
                  ListTile(
                    title: Text(value.title),
                    subtitle: Text('${value.author}\n${value.url}'),
                    onTap: () => Navigator.pop(context, value),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (selected != null && context.mounted) {
      await model.bindMetadata(seriesId, selected);
    }
  }

  Future<void> _openSource(Map<String, dynamic> data) async {
    final link = 'https://bgm.tv/subject/${data['id']}';
    try {
      await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<bool>('openMetadataLink', {'url': link});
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
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data == null)
            OutlinedButton.icon(
              onPressed: model.busy ? null : () => match(context),
              icon: const Icon(Icons.auto_awesome_outlined, size: 16),
              label: const Text('匹配在线资料'),
            )
          else ...[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: gold.withValues(alpha: dark ? .12 : .09),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, color: gold, size: 22),
                      const SizedBox(width: 5),
                      Text(
                        score != null && score > 0
                            ? score.toStringAsFixed(1)
                            : '暂无评分',
                        style: TextStyle(
                          fontSize: score != null && score > 0 ? 24 : 13,
                          fontWeight: FontWeight.w700,
                          color: gold,
                          height: 1,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${data['votes'] ?? 0} 人评分',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _openSource(data),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 13),
                  label: const Text('Bangumi'),
                ),
                CNGlass(
                  background: false,
                  child: PopupMenuButton<String>(
                    tooltip: '在线资料选项',
                    enabled: !model.busy,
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
            if ((data['tags'] as List? ?? []).isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final tag
                      in (data['tags'] as List? ?? []).whereType<String>().take(
                        8,
                      ))
                    _MetadataTag(label: tag),
                ],
              ),
            ],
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

class _MetadataTag extends StatelessWidget {
  const _MetadataTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const lightColors = [
      Color(0xFF7254A4),
      Color(0xFF2F7867),
      Color(0xFFAD526D),
      Color(0xFF456CA6),
    ];
    const darkColors = [
      Color(0xFFC5AFE9),
      Color(0xFF94CEB9),
      Color(0xFFE5A2B6),
      Color(0xFF9DBFEB),
    ];
    final index =
        label.codeUnits.fold<int>(0, (sum, value) => sum + value) %
        lightColors.length;
    final color = (dark ? darkColors : lightColors)[index];
    return Container(
      constraints: const BoxConstraints(maxWidth: 180),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? .13 : .09),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}
