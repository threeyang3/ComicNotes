import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'settings_reference_page.dart';
import 'user_guide_content.dart';

// Keep a working landing page for installations ahead of the website rollout.
String get userGuideWebsite => AppLocale.isJapanese
    ? 'https://threeyang.top/ComicNotes/#ja'
    : 'https://threeyang.top/ComicNotes/';

Future<void> showUserGuide(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const _UserGuidePage()));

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
    final query = japaneseSearchKey(_search.text.trim());
    final words = query.split(RegExp(r'\s+'));
    final topics = query.isEmpty
        ? userGuideTopics
        : userGuideTopics.where((topic) {
            final text = japaneseSearchKey(
              [
                topic.title,
                topic.summary,
                topic.keywords,
                for (final section in topic.sections) ...[
                  section.title,
                  ...section.paragraphs,
                ],
              ].join(' '),
            );
            return words.every(text.contains);
          }).toList();

    return SettingsReferencePage(
      title: tr('使用说明'),
      search: SettingsSearchField(
        fieldKey: const ValueKey('user-guide-search'),
        controller: _search,
        hint: tr('搜索使用说明'),
        clearLabel: tr('清除指南搜索'),
        onChanged: (_) => setState(() {}),
      ),
      body: SettingsReferenceList(
        itemCount: topics.length,
        emptyMessage: tr('没有找到相关说明。请试试其他关键词。'),
        itemBuilder: (context, index) {
          final topic = topics[index];
          return SettingsReferenceRow(
            title: topic.title,
            summary: topic.summary,
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => _GuideTopicPage(topic: topic)),
            ),
          );
        },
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
    return SettingsReferencePage(
      title: topic.title,
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.only(top: CNSpace.xl),
          children: [
            for (final section in topic.sections)
              Padding(
                padding: const EdgeInsets.only(bottom: CNSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CNSpace.sm,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(section.title, style: typography.titleLarge),
                    ),
                    for (final paragraph in section.paragraphs)
                      Text(
                        paragraph,
                        style: typography.bodyLarge?.copyWith(height: 1.6),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
