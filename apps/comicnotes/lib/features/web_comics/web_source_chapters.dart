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
  });
  final VeneraSession session;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  final WebComicStore store;
  final String comic, title;
  final _SourceChapter? resume;
  @override
  State<_ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<_ChapterList> {
  List<_SourceChapter>? _chapters;
  String _description = '';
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

  Future<_SourceChapter?> _read(
    _SourceChapter chapter,
    List<_SourceChapter> group,
    ReaderFullscreenSession fullscreen,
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
    );
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
      doc.close();
      return null;
    }
    return openWebComicReader<_SourceChapter>(
      context,
      document: doc,
      source: widget.session.metadata['key'],
      title: widget.title,
      label: chapter.readerLabel,
      store: widget.store,
      preferences: widget.preferences,
      appPreferences: widget.appPreferences,
      fullscreen: fullscreen,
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
      _SourceChapter? current = chapter;
      while (current != null &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        current = await _read(current, group, fullscreen);
      }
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
    ),
  );

  @override
  Widget build(BuildContext context) {
    final chapters = _chapters ?? const <_SourceChapter>[];
    final last = _lastRead;
    final resume = last == null
        ? null
        : chapters.where((r) => (r.id ?? '') == last['episode']).firstOrNull;
    final headerCount =
        (_description.isEmpty ? 0 : 1) + (resume == null ? 0 : 1);
    return Scaffold(
      appBar: webComicBar(context, widget.title, [
        if (widget.store.importDownload != null && chapters.isNotEmpty)
          IconButton(
            tooltip: '下载章节或整卷',
            icon: const Icon(CupertinoIcons.arrow_down_circle),
            onPressed: _busy ? null : _downloadCatalog,
          ),
      ]),
      body: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          children: [
            if (_busy)
              const LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: '正在加载章节',
              ),
            if (_error != null)
              ListTile(
                title: Text(_error!),
                trailing: _chapters == null
                    ? TextButton(onPressed: _load, child: const Text('重试'))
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
                  child: const Text('打开作品目录'),
                ),
            if (!_busy && _chapters != null && chapters.isEmpty)
              const Expanded(child: CNEmptyState(title: '网站暂未提供可读章节'))
            else
              Expanded(
                child: ListView.separated(
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemCount: chapters.length + headerCount,
                  itemBuilder: (_, i) {
                    if (i == 0 && resume != null) {
                      return ListTile(
                        leading: const Icon(CupertinoIcons.play_fill),
                        title: const Text('继续阅读'),
                        subtitle: Text(
                          "${resume.title} · 第 ${last!['page'] + 1} 页",
                        ),
                        onTap: _busy ? null : () => _open(resume),
                      );
                    }
                    if (i < headerCount) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 12,
                        ),
                        child: Text(
                          _description,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }
                    final chapter = chapters[i - headerCount];
                    final subtitle = chapter.subtitle;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      title: Text(
                        chapter.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: subtitle.isEmpty
                          ? null
                          : Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: const Icon(CupertinoIcons.book, size: 18),
                      onTap: _busy ? null : () => _open(chapter),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
