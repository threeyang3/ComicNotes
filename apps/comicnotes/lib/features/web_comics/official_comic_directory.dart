part of 'official_comic_reader.dart';

// Reopening a work or returning from history should not require another
// browser start. Keep validated public directory links only for this store.
final class _DirectoryCache {
  static final _stores = Expando<_DirectoryCache>();
  static _DirectoryCache of(WebComicStore store) =>
      _stores[store] ??= _DirectoryCache();

  final _works =
      <
        (OfficialComicSite, String),
        ({Stopwatch age, _WebsiteDirectory directory, String? alias})
      >{};

  _WebsiteDirectory? read(OfficialComicSite site, String comic) {
    var key = (site, comic);
    if (site == OfficialComicSite.baozi && !_works.containsKey(key)) {
      // Only reuse an alias observed during a verified directory redirect.
      for (final item in _works.entries) {
        if (item.key.$1 == site && item.value.alias == comic) {
          key = item.key;
          break;
        }
      }
    }
    final entry = _works.remove(key);
    if (entry == null || entry.age.elapsed >= const Duration(minutes: 5)) {
      return null;
    }
    _works[key] = entry;
    return entry.directory;
  }

  void save(
    OfficialComicSite site,
    _WebsiteDirectory directory,
    int size, {
    required Uri requested,
  }) {
    final key = (site, directory.book.url.pathSegments[1]);
    final previous = _works.remove(key);
    final alias =
        site.matchesWork(requested, directory.book.url) &&
            requested.pathSegments[1] != key.$2
        ? requested.pathSegments[1]
        : previous?.alias;
    if (size > 512 * 1024) return;
    if (_works.length >= 6) _works.remove(_works.keys.first);
    _works[key] = (
      age: Stopwatch()..start(),
      directory: directory,
      alias: alias,
    );
  }
}

// Reuse the parser's duplicate check to locate a saved chapter or its
// neighbors without parsing the entire directory again on every page turn.
class _WebsiteChapters extends UnmodifiableListView<WebDownloadChapter> {
  _WebsiteChapters(super.entries, this.indices);
  final Map<String, int> indices;
}

class _WebsiteDirectory {
  _WebsiteDirectory(this.book, this.description, this.groups, this.japanese);
  final _HomeBook book;
  final String description;
  final bool japanese;
  final Map<String, _WebsiteChapters> groups;

  _WebsiteChapters? groupFor(String episode, {String? preferred}) {
    final selected = groups[preferred];
    if (selected != null && selected.indices.containsKey(episode)) {
      return selected;
    }
    return groups.values
        .where((group) => group.indices.containsKey(episode))
        .firstOrNull;
  }

  static _WebsiteDirectory? parse(OfficialComicSite site, String raw) {
    final data = jsonDecode(raw) as Map;
    final page = Uri.tryParse(data['url'] as String);
    final work = site.workPage(page);
    if (page == null || work == null) return null;
    final groups = <String, List<WebDownloadChapter>>{};
    final indices = <String, Map<String, int>>{};
    for (final group in data['groups'] as List) {
      final label = group['label'] as String;
      final known = indices.putIfAbsent(label, () => {});
      for (final row in group['links'] as List) {
        final uri = Uri.tryParse(row[0] as String)?.removeFragment();
        final chapter = site.catalogIdentity(uri);
        if (uri == null ||
            chapter == null ||
            chapter.comic != work.pathSegments[1] ||
            known.containsKey(chapter.episode)) {
          continue;
        }
        known[chapter.episode] = known.length;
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
      {
        for (final entry in groups.entries)
          entry.key: _WebsiteChapters(entry.value, indices[entry.key]!),
      },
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

  @override
  void initState() {
    super.initState();
    if (!widget.content.groups.containsKey(widget.initialGroup)) {
      _group = _resume?.chapter.group ?? _group;
    }
    widget.onGroup(_group);
  }

  @override
  void didUpdateWidget(_OfficialDirectory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content == widget.content) return;
    final removed = !widget.content.groups.containsKey(_group);
    if (removed) _group = widget.content.groups.keys.first;
    _resume = _readResume();
    if (removed) {
      _group = _resume?.chapter.group ?? _group;
      widget.onGroup(_group);
    }
  }

  ({Uri url, WebDownloadChapter chapter, int page})? _readResume() {
    final site = widget.site;
    final comic = site.workPage(widget.content.book.url)!.pathSegments[1];
    final saved = widget.store.lastRead(site.sourceKey, comic);
    if (saved == null) return null;
    final episode = saved['episode'] as String;
    final link = site.historyChapter(
      comic,
      episode,
      Uri.tryParse(
        saved['chapter_url'] as String? ??
            widget.store.lastWebsiteChapter(site.name) ??
            '',
      ),
    );
    final id = site.catalogEpisode(episode);
    final group = widget.content.groupFor(id, preferred: _group);
    if (group == null) return null;
    final row = group[group.indices[id]!];
    return (
      url:
          link != null &&
              site.catalogIdentity(link) == (comic: comic, episode: id)
          ? link
          : Uri.parse(row.id!),
      chapter: row,
      page: saved['page'] as int,
    );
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
