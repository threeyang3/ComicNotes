import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'user_guide_content.dart';

const userGuideWebsite =
    'https://manjian-reading-notes.threeyang9.chatgpt.site';

Future<void> showUserGuide(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const _UserGuidePage()));

PreferredSizeWidget _guideToolbar(BuildContext context, String title) {
  final label = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
  if (CNCompactWindowToolbar.available &&
      Theme.of(context).platform == TargetPlatform.macOS) {
    return CNCompactWindowToolbar(
      onBack: () => Navigator.of(context).pop(),
      title: label,
      actions: const [],
    );
  }
  return AppBar(title: label, centerTitle: true);
}

class _UserGuidePage extends StatefulWidget {
  const _UserGuidePage();

  @override
  State<_UserGuidePage> createState() => _UserGuidePageState();
}

class _UserGuidePageState extends State<_UserGuidePage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final words = query.split(RegExp(r'\s+'));
    final topics = query.isEmpty
        ? userGuideTopics
        : userGuideTopics.where((topic) {
            final text = [
              topic.title,
              topic.summary,
              topic.keywords,
              for (final section in topic.sections) ...[
                section.title,
                ...section.paragraphs,
              ],
            ].join(' ').toLowerCase();
            return words.every(text.contains);
          }).toList();

    return Scaffold(
      appBar: _guideToolbar(context, '使用说明'),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: TextField(
                    key: const ValueKey('user-guide-search'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: '搜索使用说明',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除指南搜索',
                              onPressed: () => setState(_search.clear),
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                ),
                Expanded(
                  child: topics.isEmpty
                      ? const Center(child: Text('没有找到相关说明。请试试其他关键词。'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: topics.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final topic = topics[index];
                            return ListTile(
                              title: Text(topic.title),
                              subtitle: Text(topic.summary),
                              trailing: const Icon(
                                Icons.chevron_right,
                                size: 20,
                              ),
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        _GuideTopicPage(topic: topic),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideTopicPage extends StatelessWidget {
  const _GuideTopicPage({required this.topic});

  final GuideTopic topic;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    return Scaffold(
      appBar: _guideToolbar(context, topic.title),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SelectionArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
                children: [
                  for (final section in topic.sections)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 10,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              section.title,
                              style: typography.titleLarge,
                            ),
                          ),
                          for (final paragraph in section.paragraphs)
                            Text(
                              paragraph,
                              style: typography.bodyLarge?.copyWith(
                                height: 1.6,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
