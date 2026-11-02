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

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (data != null) ...[
              Text(
                'Bangumi · ${data['score'] ?? '暂无评分'} 分 · ${data['votes'] ?? 0} 人评分',
              ),
              SelectableText('https://bgm.tv/subject/${data['id']}'),
              Wrap(
                spacing: 8,
                children: [
                  for (final tag in (data['tags'] as List? ?? []).take(8))
                    Text('#$tag'),
                ],
              ),
            ],
            Wrap(
              children: [
                TextButton(
                  onPressed: model.busy ? null : () => match(context),
                  child: Text(data == null ? '匹配在线资料' : '重新匹配'),
                ),
                if (data != null)
                  TextButton(
                    onPressed: model.busy
                        ? null
                        : () => model.refreshMetadata(seriesId),
                    child: const Text('刷新在线资料'),
                  ),
                if (data != null)
                  TextButton(
                    onPressed: () async {
                      final link = 'https://bgm.tv/subject/${data['id']}';
                      try {
                        await const MethodChannel(
                          'comicnotes/platform',
                        ).invokeMethod<bool>('openMetadataLink', {'url': link});
                      } on MissingPluginException {
                        await Clipboard.setData(ClipboardData(text: link));
                      }
                    },
                    child: const Text('打开来源页面'),
                  ),
              ],
            ),
            if (model.error != null) Text(model.error!),
          ],
        ),
      );
    },
  );
}
