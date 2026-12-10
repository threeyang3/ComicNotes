part of 'official_comic_reader.dart';

typedef _PageControl = ({String id, bool active, bool disabled});

typedef _HomeLink = ({String label, Uri url});
typedef _HomeBook = ({
  String title,
  Uri url,
  Uri? cover,
  String author,
  String subtitle,
});
typedef _HomeSection = ({String title, _HomeLink? more, List<_HomeBook> books});

class _HomeContents {
  const _HomeContents(
    this.page,
    this.sections,
    this.nav,
    this.search,
    this.param,
    this.hint,
    this.controls,
    this.japaneseWorks,
  );
  final Uri page;
  final List<_HomeSection> sections;
  final List<_HomeLink> nav;
  final Uri? search;
  final String param, hint;
  final List<_PageControl> controls;
  final Set<Uri> japaneseWorks;

  static _HomeContents? parse(OfficialComicSite site, String json) {
    final data = jsonDecode(json) as Map;
    final page = Uri.tryParse(data['url'] as String);
    if (page == null || !(site.isHome(page) || site.isSearch(page))) {
      return null;
    }
    Uri? url(String? raw) {
      final value = raw == null || raw.isEmpty ? null : Uri.tryParse(raw);
      return value == null ? null : page.resolveUri(value);
    }

    _HomeLink? link(dynamic row) {
      if (row is! Map) return null;
      final dest = url(row['url'] as String?);
      final title = row['label'] as String?;
      return dest != null &&
              site.accepts(dest) &&
              title != null &&
              title.isNotEmpty
          ? (label: title, url: dest)
          : null;
    }

    final groups = <_HomeSection>[];
    final japaneseWorks = <Uri>{};
    for (final group in data['sections'] as List) {
      final books = <_HomeBook>[];
      final japaneseSection = OfficialComicSite.isJapaneseCategory(
        group['title'] as String,
      );
      for (final item in group['items'] as List) {
        final work = url(item['url'] as String?);
        final canonical = site.workPage(work);
        if (work == null || canonical == null) continue;
        final tags = item['tags'] as String?;
        if (japaneseSection ||
            (tags != null &&
                tags.split(' · ').any(OfficialComicSite.isJapaneseCategory))) {
          japaneseWorks.add(canonical);
        }
        final image = url(item['cover'] as String?);
        books.add((
          title: item['title'] as String,
          url: work,
          author: item['author'] as String? ?? '',
          cover: image != null && site.acceptsCover(image) ? image : null,
          subtitle: [
            item['update'],
            tags,
          ].whereType<String>().where((v) => v.isNotEmpty).join(' · '),
        ));
      }
      if (books.isNotEmpty || site.isSearch(page)) {
        groups.add((
          title: group['title'] as String,
          more: link(group['more']),
          books: books,
        ));
      }
    }
    if (groups.isEmpty) return null;
    final search = url(data['search'] as String?);
    return _HomeContents(
      page,
      groups,
      (data['nav'] as List).map(link).nonNulls.toList(),
      site.accepts(search) ? search : null,
      data['param'] as String,
      (data['hint'] as String?) ?? '',
      [
        for (final c in data['controls'] as List? ?? const [])
          (
            id: c['id'] as String,
            active: c['active'] == true,
            disabled: c['disabled'] == true,
          ),
      ],
      japaneseWorks,
    );
  }
}

class _OfficialHome extends StatefulWidget {
  const _OfficialHome({
    required this.content,
    required this.open,
    required this.showUpdates,
    this.turnPage,
    this.publisherCovers,
  });
  final _HomeContents content;
  final ValueChanged<Uri> open;
  final bool showUpdates;
  final ValueChanged<String>? turnPage;
  final BaoziPublisherCovers? publisherCovers;
  @override
  State<_OfficialHome> createState() => _OfficialHomeState();
}

class _OfficialHomeState extends State<_OfficialHome> {
  late final _query = TextEditingController(
    text: widget.content.page.queryParameters[widget.content.param],
  );
  final _failedCovers = <Uri>{};

  @override
  void didUpdateWidget(_OfficialHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _failedCovers.clear();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final home = widget.content, text = _query.text.trim();
    if (text.isEmpty || home.search == null) return;
    widget.open(
      home.search!.replace(
        queryParameters: {...home.search!.queryParameters, home.param: text},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.content;
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = mediaLibraryContentInset(bounds.maxWidth);
        final width = bounds.maxWidth - inset * 2;
        const gap = 16.0;
        final columns = widget.showUpdates
            ? ((width + gap) / 340).floor().clamp(1, 3)
            : ((width + gap) / 162).floor().clamp(width >= 230 ? 2 : 1, 9);
        final pixels =
            ((width - gap * (columns - 1)) /
                    columns *
                    MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(64, 480);
        final rows = [
          for (final group in home.sections)
            for (
              var start = -columns;
              start < group.books.length;
              start += columns
            )
              (group: group, start: start),
        ];
        return ListView.builder(
          key: PageStorageKey((
            home.page,
            home.controls.where((c) => c.active).firstOrNull?.id,
          )),
          padding: EdgeInsets.fromLTRB(inset, 12, inset, 28),
          itemCount: rows.length + 1 + (home.controls.isEmpty ? 0 : 1),
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (home.search != null)
                    TextField(
                      controller: _query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: home.hint.isEmpty ? tr('搜索作品') : home.hint,
                        suffixIcon: IconButton(
                          tooltip: tr('搜索'),
                          onPressed: _search,
                          icon: const Icon(CupertinoIcons.search, size: 18),
                        ),
                      ),
                    ),
                  if (home.nav.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 4,
                        children: [
                          for (final item in home.nav)
                            TextButton(
                              onPressed: () => widget.open(item.url),
                              child: Text(item.label),
                            ),
                        ],
                      ),
                    ),
                ],
              );
            }
            if (i > rows.length) {
              final labels = {
                'prev-all': tr('首页'),
                'next-all': tr('末页'),
                'prev': '上一页',
                'next': '下一页',
              };
              return Wrap(
                spacing: 4,
                children: [
                  for (final c in home.controls)
                    TextButton(
                      onPressed: c.active || c.disabled
                          ? null
                          : () => widget.turnPage?.call(c.id),
                      child: Text(
                        labels[c.id] ?? c.id,
                        style: c.active
                            ? const TextStyle(fontWeight: FontWeight.bold)
                            : null,
                      ),
                    ),
                ],
              );
            }
            final row = rows[i - 1], section = row.group;
            if (section.books.isEmpty) {
              return CNEmptyState(
                title: tr('没有找到相关作品'),
                description: section.title,
              );
            }
            if (row.start < 0) {
              return Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        section.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (section.more case final more?)
                      TextButton(
                        onPressed: () => widget.open(more.url),
                        child: Text(more.label),
                      ),
                  ],
                ),
              );
            }
            return Padding(
              padding: EdgeInsets.only(bottom: widget.showUpdates ? 4 : 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var c = 0; c < columns; c++) ...[
                    if (c > 0) const SizedBox(width: gap),
                    Expanded(
                      child: row.start + c >= section.books.length
                          ? const SizedBox.shrink()
                          : widget.showUpdates
                          ? _updateTile(section.books[row.start + c])
                          : _card(section.books[row.start + c], pixels),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _cover(_HomeBook book, int pixels) {
    final content = widget.content;
    final query = content.page.queryParameters[content.param]?.trim();
    // A publisher search is limited to the exact or sole search result.
    final hasCredit =
        query != null &&
        query.isNotEmpty &&
        (query == book.title ||
            (content.sections.length == 1 &&
                content.sections.single.books.length == 1));
    return _websiteCover(
      book,
      pixels,
      content.page,
      _failedCovers,
      showTitle: !widget.showUpdates,
      publisherCovers: widget.publisherCovers,
      author: hasCredit ? book.author : '',
    );
  }

  Widget _card(_HomeBook book, int pixels) => CNPosterCard(
    title: book.title,
    titleMaxLines: 1,
    subtitle: book.subtitle.isEmpty ? null : book.subtitle,
    cover: _cover(book, pixels),
    onTap: () => widget.open(book.url),
  );

  Widget _updateTile(_HomeBook book) => CNMediaRow(
    title: book.title,
    subtitle: book.subtitle.isEmpty ? null : book.subtitle,
    leading: SizedBox(
      width: 40,
      height: 54,
      child: ClipRRect(
        borderRadius: CNRadius.control,
        child: _cover(
          book,
          (40 * MediaQuery.devicePixelRatioOf(context)).ceil(),
        ),
      ),
    ),
    onTap: () => widget.open(book.url),
  );
}

Widget _websiteCover(
  _HomeBook book,
  int pixels,
  Uri page,
  Set<Uri> failed, {
  required bool showTitle,
  BaoziPublisherCovers? publisherCovers,
  required String author,
}) {
  final placeholder = CNPosterPlaceholder(
    title: book.title,
    seed: book.url.toString(),
    showTitle: showTitle,
  );
  final url = book.cover;
  Widget alternate(bool failed) => publisherCovers == null
      ? placeholder
      : _baoziCover(book, publisherCovers, author, pixels, placeholder, failed);
  if (url == null || failed.contains(url)) return alternate(true);
  return Image.network(
    url.toString(),
    cacheWidth: pixels,
    fit: BoxFit.cover,
    headers: {'Referer': page.toString()},
    excludeFromSemantics: true,
    frameBuilder: (_, child, frame, _) =>
        frame == null ? alternate(false) : child,
    errorBuilder: (_, _, _) {
      failed.add(url);
      return alternate(true);
    },
  );
}

Widget _baoziCover(
  _HomeBook book,
  BaoziPublisherCovers covers,
  String author,
  int pixels,
  Widget placeholder,
  bool failed,
) {
  final key = BaoziPublisherCovers.workKey(book.url, book.cover, book.title);
  return BaoziCoverFallback(
    key: ValueKey(key),
    workKey: key,
    covers: covers,
    title: book.title,
    author: author,
    pixels: pixels,
    placeholder: placeholder,
    failed: failed,
  );
}
