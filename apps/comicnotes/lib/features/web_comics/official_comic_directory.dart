part of 'official_comic_reader.dart';

class _WebsiteDirectory {
  _WebsiteDirectory(this.book, this.description, this.groups);
  final _HomeBook book;
  final String description;
  final Map<String, List<WebDownloadChapter>> groups;

  static _WebsiteDirectory? parse(OfficialComicSite site, String raw) {
    final data = jsonDecode(raw) as Map;
    final page = Uri.tryParse(data['url'] as String);
    final work = site.workPage(page);
    if (page == null || work == null) return null;
    final groups = <String, List<WebDownloadChapter>>{};
    final seen = <String, Set<String>>{};
    for (final group in data['groups'] as List) {
      final label = group['label'] as String;
      final known = seen.putIfAbsent(label, () => {});
      for (final row in group['links'] as List) {
        final uri = Uri.tryParse(row[0] as String)?.removeFragment();
        final chapter = site.catalogIdentity(uri);
        if (uri == null ||
            chapter == null ||
            chapter.comic != work.pathSegments[1] ||
            !known.add(chapter.episode)) {
          continue;
        }
        (groups[label] ??= []).add(
          WebDownloadChapter(uri.toString(), row[1] as String, group: label),
        );
      }
    }
    if (groups.isEmpty) return null;
    final image = Uri.tryParse(data['cover'] as String? ?? '');
    return _WebsiteDirectory(
      (
        url: page,
        title: data['title'] as String,
        cover: image != null && site.acceptsCover(image) ? image : null,
        subtitle: (data['metadata'] as List)
            .whereType<String>()
            .where((s) => s.isNotEmpty)
            .join('  ·  '),
      ),
      data['description'] as String,
      groups,
    );
  }
}

class _OfficialDirectory extends StatefulWidget {
  const _OfficialDirectory({
    required this.store,
    required this.site,
    required this.content,
    required this.open,
    required this.onGroup,
    this.initialGroup,
  });
  final ValueChanged<String> onGroup;
  final String? initialGroup;
  final _WebsiteDirectory content;
  final WebComicStore store;
  final OfficialComicSite site;
  final Future<void> Function(Uri) open;
  @override
  State<_OfficialDirectory> createState() => _OfficialDirectoryState();
}

class _OfficialDirectoryState extends State<_OfficialDirectory> {
  late String _group = widget.content.groups.containsKey(widget.initialGroup)
      ? widget.initialGroup!
      : widget.content.groups.keys.first;
  final _failed = <Uri>{};
  late var _resume = _readResume();

  ({Uri url, String title, int page, String group})? _readResume() {
    final site = widget.site;
    final comic = site.workPage(widget.content.book.url)!.pathSegments[1];
    final saved = widget.store.lastRead(site.sourceKey, comic);
    if (saved == null) return null;
    final link = site.chapter(
      Uri.tryParse(
        saved['chapter_url'] as String? ??
            widget.store.lastWebsiteChapter(site.name) ??
            '',
      ),
    );
    final episode = saved['episode'] as String;
    final id = site.catalogEpisode(episode);
    final preferred = widget.content.groups[_group]!;
    for (final rows in [
      preferred,
      ...widget.content.groups.values.where(
        (rows) => !identical(rows, preferred),
      ),
    ]) {
      for (final row in rows) {
        final url = Uri.parse(row.id!);
        final key = site.catalogIdentity(url);
        if (key != (comic: comic, episode: id)) continue;
        return (
          url:
              link != null &&
                  link.pathSegments.lastWhere((s) => s.isNotEmpty) == episode &&
                  site.catalogIdentity(link) == key
              ? link
              : url,
          title: row.title,
          page: saved['page'] as int,
          group: row.group,
        );
      }
    }
    return null;
  }

  Future<void> _open(Uri url) async {
    await widget.open(url);
    if (mounted) setState(() => _resume = _readResume());
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.content, book = content.book;
    final chapters = content.groups[_group]!;
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = mediaLibraryContentInset(bounds.maxWidth);
        return ListView.builder(
          key: PageStorageKey((book.url, _group)),
          padding: EdgeInsets.fromLTRB(inset, 16, inset, 28),
          itemCount: chapters.length + 1,
          itemBuilder: (context, i) {
            if (i > 0) {
              final chapter = chapters[i - 1];
              return CNMediaRow(
                title: chapter.title,
                onTap: () => _open(Uri.parse(chapter.id!)),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 82,
                      height: 110,
                      child: ClipRRect(
                        borderRadius: CNRadius.control,
                        child: _websiteCover(
                          book,
                          (82 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                          book.url,
                          _failed,
                          showTitle: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(book.title, style: theme.headlineSmall),
                          if (book.subtitle.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                book.subtitle,
                                style: theme.bodyMedium,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_resume case final resume?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: FilledButton.tonalIcon(
                      icon: const Icon(CupertinoIcons.play_fill, size: 15),
                      label: Text(
                        '继续阅读 · ${resume.title} · 第 ${resume.page + 1} 页',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () {
                        if (_group != resume.group) {
                          setState(() => _group = resume.group);
                          widget.onGroup(_group);
                        }
                        _open(resume.url);
                      },
                    ),
                  ),
                if (content.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(content.description, style: theme.bodyMedium),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 8),
                  child: Text('章节目录', style: theme.titleLarge),
                ),
                if (content.groups.length > 1 || _group.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final name in content.groups.keys)
                        ChoiceChip(
                          label: Text(name),
                          selected: _group == name,
                          onSelected: (_) {
                            setState(() => _group = name);
                            widget.onGroup(name);
                          },
                        ),
                    ],
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
