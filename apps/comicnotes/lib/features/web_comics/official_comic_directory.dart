part of 'official_comic_reader.dart';

class _WebsiteDirectory {
  _WebsiteDirectory(this.book, this.description, this.groups, this.japanese);
  final _HomeBook book;
  final String description;
  final bool japanese;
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
    final rawCover = data['cover'] as String?;
    final relative = rawCover == null || rawCover.isEmpty
        ? null
        : Uri.tryParse(rawCover);
    final image = relative == null ? null : page.resolveUri(relative);
    final metadata = (data['metadata'] as List).whereType<String>();
    return _WebsiteDirectory(
      (
        url: page,
        author: data['author'] as String? ?? '',
        title: data['title'] as String,
        cover: image != null && site.acceptsCover(image) ? image : null,
        subtitle: metadata.where((s) => s.isNotEmpty).join('  ·  '),
      ),
      data['description'] as String,
      groups,
      metadata.any(OfficialComicSite.isJapaneseCategory) ||
          metadata.any(
            (s) =>
                (s.startsWith('別名') || s.startsWith('别名')) && // l10n-ignore
                webComicReadsRightToLeft(site.sourceKey, s),
          ),
    );
  }
}

class _OfficialDirectory extends StatefulWidget {
  const _OfficialDirectory({
    super.key,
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

  late var _resume = _readResume();

  ({Uri url, WebDownloadChapter chapter, int page})? _readResume() {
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
          chapter: row,
          page: saved['page'] as int,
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
    final resume = _resume;
    return WebWorkDirectory<WebDownloadChapter>(
      key: ValueKey((book.url, _group)),
      title: book.title,
      metadata: book.subtitle,
      favoriteAction: WebFavoriteButton(
        store: widget.store.favorites,
        work: WebFavorite(
          source: widget.site.sourceKey,
          sourceName: widget.site.title,
          comic: widget.site.workPage(book.url)!.pathSegments[1],
          title: book.title,
          cover: book.cover,
          workUrl: book.url,
        ),
      ),
      description: content.description,
      cover: book.cover,
      alternateCover: widget.site != OfficialComicSite.baozi
          ? null
          : (pixels, placeholder, failed) => _baoziCover(
              book,
              widget.store.baoziCovers,
              book.author,
              pixels,
              placeholder,
              failed,
            ),
      referer: book.url,
      chapters: chapters,
      chapterTitle: (row) => row.title,
      current: resume?.chapter,
      progress: resume == null
          ? null
          : trf('{title} · 第 {page} 页', {
              'title': resume.chapter.title,
              'page': resume.page + 1,
            }),
      onOpen: (row) => _open(Uri.parse(row.id!)),
      onRead: () {
        if (resume == null) {
          _open(Uri.parse(chapters.first.id!));
          return;
        }
        if (_group != resume.chapter.group) _selectGroup(resume.chapter.group);
        _open(resume.url);
      },
      groups: content.groups.length <= 1 && _group.isEmpty
          ? null
          : Wrap(
              spacing: CNSpace.xs,
              runSpacing: CNSpace.xxs,
              children: [
                for (final name in content.groups.keys)
                  ChoiceChip(
                    label: Text(name),
                    selected: _group == name,
                    onSelected: (_) => _selectGroup(name),
                  ),
              ],
            ),
    );
  }

  void _selectGroup(String name) {
    setState(() {
      _group = name;
      _resume = _readResume();
    });
    widget.onGroup(name);
  }
}
