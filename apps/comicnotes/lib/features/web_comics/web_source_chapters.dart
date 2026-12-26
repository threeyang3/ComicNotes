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

// Bound to the source session and cleared whenever its settings change.
// Only keep directory metadata. Page URLs and credentials can expire.
typedef _DirectoryData = ({
  List<_SourceChapter> chapters,
  String description,
  String? language,
  DateTime fetched,
});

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
    this.directories,
  });
  final Map<String, _DirectoryData>? directories;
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
  _SourceChapter? _failedChapter;
  CancellationController? _listing;
  CancellationController? _opening;

  @override
  void initState() {
    super.initState();
    final cached = widget.directories?[widget.comic];
    if (cached != null &&
        DateTime.now().difference(cached.fetched) <
            const Duration(minutes: 2)) {
      _adopt(cached);
      _lastRead = widget.store.lastRead(
        widget.session.metadata['key'],
        widget.comic,
      );
      // ModalRoute is only available after the first build.
      if (_pendingResume != null) {
        _busy = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _resumeOrShow();
        });
      }
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _listing?.cancel();
    _opening?.cancel();
    super.dispose();
  }

  void _adopt(_DirectoryData data) {
    _chapters = data.chapters;
    _description = data.description;
    _originalLanguage = data.language;
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _failedChapter = null;
      _error = null;
    });
    final session = widget.session;
    final operation = _listing = CancellationController();
    try {
      final result = session is CancellableWebCatalogSession
          ? await session.workDetails(
              widget.comic,
              cancellation: operation.token,
              resuming: _pendingResume != null,
            )
          : await session.call('details', [widget.comic]) as Map;
      if (!mounted) return;
      final data = (
        chapters: (result['chapters'] as List)
            .cast<Map>()
            .map(_SourceChapter.fromMap)
            .toList(growable: false),
        description: result['description'] as String? ?? '',
        language: result['originalLanguage'] as String?,
        fetched: DateTime.now(),
      );
      final cache = widget.directories;
      if (cache != null) {
        cache.remove(widget.comic);
        if (data.chapters.isNotEmpty && data.chapters.length <= 3000) {
          if (cache.length >= 6) cache.remove(cache.keys.first);
          cache[widget.comic] = data;
        }
      }
      _adopt(data);
    } catch (e) {
      if (!mounted) return;
      _error = webComicError(e);
    } finally {
      operation.cancel();
      _listing = null;
    }
    _resumeOrShow();
  }

  void _resumeOrShow() {
    final resume = _pendingResume;
    _pendingResume = null;
    if (resume != null && ModalRoute.of(context)?.isCurrent == true) {
      _open(_chapters?.where((r) => r.id == resume.id).firstOrNull ?? resume);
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
      _failedChapter = null;
      if (_chapters != null) _error = null;
    });
    final operation = _opening = CancellationController();
    final fullscreen = ReaderFullscreenSession();
    try {
      final group =
          _chapters?.where((row) => row.group == chapter.group).toList() ??
          const <_SourceChapter>[];
      final first = await _prepareChapter(chapter, group, operation.token);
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
      if (mounted) {
        setState(() {
          _error = webComicError(e);
          _failedChapter = chapter;
        });
      }
    } finally {
      operation.cancel();
      _opening = null;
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
        IconButton(
          tooltip: tr('刷新'),
          icon: const Icon(CupertinoIcons.refresh),
          onPressed: _busy ? null : _load,
        ),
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
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : _failedChapter == null
                      ? _load
                      : () => _open(_failedChapter!),
                  child: Text(tr('重试')),
                ),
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
                      settings: webComicRouteSettings,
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
            if (_busy && chapters.isEmpty && _error == null)
              Expanded(
                child: CNEmptyState(
                  title: widget.title,
                  description: tr('正在加载章节目录…'),
                ),
              )
            else if (!_busy && _chapters != null && chapters.isEmpty)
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
