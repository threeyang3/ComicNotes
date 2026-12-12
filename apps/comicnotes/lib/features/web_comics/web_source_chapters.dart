part of 'web_source_browser.dart';

class _SourceChapter {
  const _SourceChapter(
    this.id,
    this.title, {
    this.group = '',
    this.credit = '',
  });

  factory _SourceChapter.fromMap(Map data) => _SourceChapter(
    data['id'] as String?,
    data['title'] as String,
    group: data['group'] as String? ?? '',
    credit: data['credit'] as String? ?? '',
  );

  final String? id;
  final String title, group, credit;

  String get creditedTitle => credit.isEmpty ? title : '$title · $credit';
  String get readerLabel =>
      group.isEmpty ? creditedTitle : '$group · $creditedTitle';
  String get subtitle => [group, credit].where((s) => s.isNotEmpty).join(' · ');
}

class _ChapterList extends StatefulWidget {
  const _ChapterList({
    required this.preferences,
    required this.appPreferences,
    required this.session,
    required this.comic,
    required this.store,
    required this.title,
    this.resume,
    this.cover,
  });
  final WebSourceSession session;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  final WebComicStore store;
  final String comic, title;
  final Uri? cover;
  final _SourceChapter? resume;
  @override
  State<_ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<_ChapterList> {
  List<_SourceChapter>? _chapters;
  String _description = '';
  String? _originalLanguage;
  bool get _rightToLeft => webComicReadsRightToLeft(
    widget.session.metadata['key'] as String,
    widget.title,
    originalLanguage: _originalLanguage,
  );
  late _SourceChapter? _pendingResume = widget.resume;
  Map? _lastRead;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result =
          await widget.session.call('details', [widget.comic]) as Map;
      if (!mounted) return;
      setState(() {
        _chapters = (result['chapters'] as List)
            .cast<Map>()
            .map(_SourceChapter.fromMap)
            .toList();
        _description = result['description'] as String? ?? '';
        _originalLanguage = result['originalLanguage'] as String?;
      });
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    }
    if (!mounted) return;
    final resume = _pendingResume;
    _pendingResume = null;
    if (resume != null && ModalRoute.of(context)?.isCurrent == true) {
      await _open(
        _chapters?.where((r) => r.id == resume.id).firstOrNull ?? resume,
      );
    } else {
      _refreshPosition();
    }
  }

  void _refreshPosition() {
    setState(() {
      _busy = false;
      _lastRead = widget.store.lastRead(
        widget.session.metadata['key'],
        widget.comic,
      );
    });
  }

  Future<WebReaderChapter<_SourceChapter>> _prepareChapter(
    _SourceChapter chapter,
    List<_SourceChapter> group,
    CancellationToken token,
  ) async {
    final index = group.indexOf(chapter);
    final previous = index > 0 ? group[index - 1] : null;
    final next = index >= 0 && index + 1 < group.length
        ? group[index + 1]
        : null;
    final doc = await WebComicDocument.openSourceChapter(
      widget.session,
      widget.comic,
      chapter.id,
      token: token,
      rightToLeft: _rightToLeft,
      pageCache: widget.store.pageCache,
    );
    return WebReaderChapter<_SourceChapter>(
      document: doc,
      title: widget.title,
      label: chapter.readerLabel,
      chapters: index < 0
          ? null
          : (
              selected: index,
              count: group.length,
              title: (i) => group[i].creditedTitle,
              at: (int i) => group[i],
            ),
      previous: previous,
      next: next,
      previousTitle: previous?.title,
      nextTitle: next?.title,
    );
  }

  Future<void> _open(_SourceChapter chapter) async {
    setState(() {
      _busy = true;
      if (_chapters != null) _error = null;
    });
    final fullscreen = ReaderFullscreenSession();
    try {
      final group =
          _chapters?.where((row) => row.group == chapter.group).toList() ??
          const <_SourceChapter>[];
      final first = await _prepareChapter(
        chapter,
        group,
        CancellationController().token,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
        first.document.close();
        return;
      }
      await openWebComicReader<_SourceChapter>(
        context,
        first: first,
        load: (target, token) => _prepareChapter(target, group, token),
        source: widget.session.metadata['key'],
        store: widget.store,
        preferences: widget.preferences,
        appPreferences: widget.appPreferences,
        fullscreen: fullscreen,
      );
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    } finally {
      fullscreen.close();
      if (mounted) _refreshPosition();
    }
  }

  Future<void> _downloadCatalog() => chooseWebDownload(
    context,
    series: widget.title,
    chapters: [
      for (final chapter in _chapters!)
        WebDownloadChapter(
          chapter.id,
          chapter.creditedTitle,
          group: chapter.group,
        ),
    ],
    importFile: widget.store.importDownload!,
    open: (chapter, token) => WebComicDocument.openSourceChapter(
      widget.session,
      widget.comic,
      chapter.id,
      token: token,
      rightToLeft: _rightToLeft,
      pageCache: widget.store.pageCache,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final chapters = _chapters ?? const <_SourceChapter>[];
    final last = _lastRead;
    final resume = last == null
        ? null
        : chapters.where((r) => (r.id ?? '') == last['episode']).firstOrNull;

    return Scaffold(
      backgroundColor: CNPalette.of(context).canvas,
      appBar: webComicBar(context, widget.session.metadata['name'], [
        if (widget.store.importDownload != null && chapters.isNotEmpty)
          IconButton(
            tooltip: tr('下载章节或整卷'),
            icon: const Icon(CupertinoIcons.arrow_down_circle),
            onPressed: _busy ? null : _downloadCatalog,
          ),
      ]),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: tr('正在加载章节'),
              ),
            if (_error != null)
              ListTile(
                title: Text(_error!),
                trailing: _chapters == null
                    ? TextButton(onPressed: _load, child: Text(tr('重试')))
                    : null,
              ),
            if (_error != null)
              if (OfficialComicSite.forSource(
                    widget.session.metadata['key'] as String,
                  )
                  case final site?)
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => OfficialComicReader(
                        site: site,
                        store: widget.store,
                        preferences: widget.preferences,
                        appPreferences: widget.appPreferences,
                        start: site.work(widget.comic),
                      ),
                    ),
                  ),
                  child: Text(tr('打开作品目录')),
                ),
            if (!_busy && _chapters != null && chapters.isEmpty)
              Expanded(child: CNEmptyState(title: tr('网站暂未提供可读章节')))
            else if (chapters.isNotEmpty)
              Expanded(
                child: WebWorkDirectory<_SourceChapter>(
                  title: widget.title,
                  cover: widget.cover,
                  description: _description,
                  favoriteAction: WebFavoriteButton(
                    store: widget.store.favorites,
                    work: WebFavorite(
                      source: widget.session.metadata['key'],
                      sourceName: widget.session.metadata['name'],
                      comic: widget.comic,
                      title: widget.title,
                      cover: widget.cover,
                    ),
                  ),
                  chapters: chapters,
                  chapterTitle: (chapter) => chapter.title,
                  chapterSubtitle: (chapter) => chapter.subtitle,
                  current: resume,
                  progress: resume == null
                      ? null
                      : trf('{title} · 第 {page} 页', {
                          'title': resume.title,
                          'page': last!['page'] + 1,
                        }),
                  onOpen: _busy ? null : _open,
                  onRead: _busy ? null : () => _open(resume ?? chapters.first),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
