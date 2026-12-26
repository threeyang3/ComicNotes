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
  // The public search form also works before any home cards arrive. Use
  // the selected site's host and preserve only the CopyManga search filter.
  factory _HomeContents.pending(OfficialComicSite site, Uri page) =>
      _HomeContents(
        page,
        const [],
        const [],
        Uri.https(
          page.host,
          '/search',
          site.isCopyManga && site.isSearch(page)
              ? {'q_type': page.queryParameters['q_type'] ?? ''}
              : null,
        ),
        'q',
        '',
        const [],
        const {},
      );

  final Uri page;
  final List<_HomeSection> sections;
  final List<_HomeLink> nav;
  final Uri search;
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
      site.accepts(search) ? search! : Uri.https(page.host, '/search'),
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
    super.key,
    required this.content,
    this.status,
    required this.open,
    required this.showUpdates,
    this.turnPage,
    this.publisherCovers,
  });
  final _HomeContents content;
  final Widget? status;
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
  bool? _compactOverride;
  bool _editing = false;
  bool get _compact => _compactOverride ?? widget.showUpdates;
  final _failedCovers = <Uri>{};

  @override
  void didUpdateWidget(_OfficialHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _failedCovers.clear();
      final before =
          oldWidget.content.page.queryParameters[oldWidget.content.param];
      final after = widget.content.page.queryParameters[widget.content.param];
      if (!_editing && before != after && _query.text != (after ?? '')) {
        _query.text = after ?? '';
      }
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final home = widget.content, text = _query.text.trim();
    if (text.isEmpty) return;
    _editing = false;
    // Baozi supplies the current results URL, including its page number.
    final params = {...home.search.queryParameters, home.param: text}
      ..remove('page');
    widget.open(home.search.replace(queryParameters: params));
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.content;
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = mediaLibraryContentInset(bounds.maxWidth);
        final width = bounds.maxWidth - inset * 2;
        const gap = 16.0;
        final columns = _compact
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
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                inset,
                CNSpace.xs,
                inset,
                CNSpace.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: WebComicSearchField(
                      controller: _query,
                      submit: _search,
                      onChanged: (_) => _editing = true,
                      reset: () => _editing = true,
                      hint: home.hint.isEmpty ? null : home.hint,
                    ),
                  ),
                  WebComicLayoutButton(
                    gallery: !_compact,
                    toggle: () => setState(() => _compactOverride = !_compact),
                  ),
                ],
              ),
            ),
            Expanded(
              child:
                  widget.status ??
                  ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    key: PageStorageKey((
                      home.page,
                      _compact,
                      home.controls.where((c) => c.active).firstOrNull?.id,
                    )),
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                    itemCount:
                        rows.length + 1 + (home.controls.isEmpty ? 0 : 1),
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return Wrap(
                          spacing: 4,
                          children: [
                            for (final item in home.nav)
                              TextButton(
                                onPressed: () => widget.open(item.url),
                                child: Text(item.label),
                              ),
                          ],
                        );
                      }
                      if (i > rows.length) {
                        final labels = {
                          'prev-all': tr('首页'),
                          'next-all': tr('末页'),
                          'prev': tr('上一页'),
                          'next': tr('下一页'),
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
                                      ? const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        )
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
                        padding: EdgeInsets.only(bottom: _compact ? 4 : 16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var c = 0; c < columns; c++) ...[
                              if (c > 0) const SizedBox(width: gap),
                              Expanded(
                                child: row.start + c >= section.books.length
                                    ? const SizedBox.shrink()
                                    : _compact
                                    ? _updateTile(section.books[row.start + c])
                                    : _card(
                                        section.books[row.start + c],
                                        pixels,
                                      ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
            ),
          ],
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
      showTitle: !_compact,
      publisherCovers: widget.publisherCovers,
      author: hasCredit ? book.author : '',
    );
  }

  String? _detail(_HomeBook book) {
    final label = [
      book.subtitle,
      book.author,
    ].where((s) => s.isNotEmpty).toSet().join(' · ');
    return label.isEmpty ? null : label;
  }

  Widget _card(_HomeBook book, int pixels) => CNPosterCard(
    title: book.title,
    titleMaxLines: 2,
    subtitle: _detail(book),
    cover: _cover(book, pixels),
    onTap: () => widget.open(book.url),
  );

  Widget _updateTile(_HomeBook book) => WebComicMediaRow(
    title: book.title,
    subtitle: _detail(book),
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
  // This artwork has a fixed aspect ratio. The adjacent title remains
  // accessible and follows the reader's preferred text size.
  final placeholder = ExcludeSemantics(
    child: MediaQuery.withNoTextScaling(
      child: CNPosterPlaceholder(
        title: book.title,
        seed: book.url.toString(),
        showTitle: showTitle,
      ),
    ),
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
