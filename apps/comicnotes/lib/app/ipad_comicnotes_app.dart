import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../features/accounts/account_sheet.dart';
import '../features/documents/document_capabilities.dart';
import '../features/library/author_filter.dart';
import '../features/library/author_filter_button.dart';
import '../features/library/publication_status.dart';
import '../features/library/shelf_filter.dart';
import '../features/notes/note_attachments.dart';
import '../features/offline/download_queue_panel.dart';
import '../features/offline/offline_actions.dart';
import '../features/reader/reader_launcher.dart';
import '../features/reader/reader_preferences_store.dart';
import '../features/reading_stats/reading_statistics_page.dart';
import '../features/reviews/personal_review.dart';
import '../features/reviews/personal_review_card.dart';
import '../features/reviews/bangumi_personal_review.dart';
import '../features/sources/sources_screen.dart';
import '../features/sync/nutstore_sync_panel.dart';
import 'app_dependencies.dart';

class IPadComicNotesApp extends StatelessWidget {
  const IPadComicNotesApp({super.key, required this.dependencies});
  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '漫笺',
    debugShowCheckedModeBanner: false,
    theme: CNTheme.light(),
    darkTheme: CNTheme.dark(),
    home: _IPadLibrary(dependencies: dependencies),
  );
}

class _IPadLibrary extends StatefulWidget {
  const _IPadLibrary({required this.dependencies});
  final AppDependencies dependencies;

  @override
  State<_IPadLibrary> createState() => _IPadLibraryState();
}

class _IPadLibraryState extends State<_IPadLibrary>
    with WidgetsBindingObserver {
  AppDependencies get deps => widget.dependencies;
  static const _capabilities = DocumentCapabilities.ipad;
  late final _readerPreferences = ReaderPreferencesStore(
    file: File(
      p.join(p.dirname(deps.documentsDirectory), 'reader-preferences.json'),
    ),
  );
  int _tab = 0;
  bool _opening = false;
  LibraryAuthorFilter _authorFilter = const LibraryAuthorFilter.all();
  LibraryReadingFilter _readingFilter = LibraryReadingFilter.all;
  LibraryPublicationFilter _publicationFilter = LibraryPublicationFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    deps.preparations.setWindowHidden(hidden);
    deps.nutstoreSync.setPollingPaused(hidden);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _accounts() =>
      showAccountPanel(context, deps.accounts, cloud: deps.accounts.cloud);

  Future<void> _read(LibraryEntry entry) async {
    if (_opening) return;
    if (!_canUse(entry)) return;
    await ReaderLauncher(
      catalog: deps.catalog,
      annotationStore: deps.annotationStore,
      preferences: _readerPreferences,
      readingStatistics: deps.readingStatistics,
      attachments: NoteAttachments(
        p.join(p.dirname(deps.documentsDirectory), 'note-attachments'),
      ),
      openDocument: deps.preparations.open,
      openVolumeDocument: (id, token) =>
          deps.preparations.open(id, cancellation: token),
    ).open(
      context,
      entry.document.id,
      onReturnHome: () {
        if (mounted) setState(() => _tab = 0);
      },
      onLoading: (loading) {
        if (mounted) setState(() => _opening = loading);
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _review(LibraryEntry entry, {required bool series}) async {
    final discovery = deps.sources.discovery;
    final account = discovery?.bangumiAccount;
    final subjectId = discovery?.store.metadata(entry.series.id.value)?['id'];
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(series ? '系列评价' : '单本评价')),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              PersonalReviewCard(
                store: deps.personalReviews,
                target: series
                    ? ReviewTarget.series(entry.series.id)
                    : ReviewTarget.publication(entry.publication.id),
                title: series ? entry.series.title : entry.publication.title,
                loadBangumi:
                    series &&
                        discovery != null &&
                        account != null &&
                        subjectId is int &&
                        subjectId > 0
                    ? () => loadBangumiPersonalReview(
                        account: account,
                        subjectId: subjectId,
                        isCurrent: () =>
                            mounted &&
                            discovery.store.metadata(
                                  entry.series.id.value,
                                )?['id'] ==
                                subjectId,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _statistics([LibraryEntry? entry]) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReadingStatisticsPage(
          store: deps.readingStatistics,
          seriesId: entry?.series.id.value,
          seriesTitle: entry?.series.title,
        ),
      ),
    );
  }

  bool _canUse(LibraryEntry entry) {
    final reason = _capabilities.unavailableReason(entry.document.format);
    if (reason == null) return true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    return false;
  }

  Future<void> _downloads(LibraryEntry entry) async {
    if (!_canUse(entry)) return;
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(entry.publication.title),
        content: OfflineActions(
          coordinator: deps.offline,
          queue: deps.downloadQueue,
          documentId: entry.document.id,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('漫笺'),
      actions: [
        IconButton(
          tooltip: '阅读统计',
          onPressed: _statistics,
          icon: const Icon(Icons.query_stats),
        ),
        IconButton(
          tooltip: '坚果云同步',
          onPressed: () => showNutstoreSyncPanel(
            context,
            deps.nutstoreSync,
            sources: deps.sources,
          ),
          icon: const Icon(Icons.cloud_sync_outlined),
        ),
        IconButton(
          tooltip: '网盘账号',
          onPressed: _accounts,
          icon: const Icon(Icons.manage_accounts_outlined),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          if (_opening) const LinearProgressIndicator(),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                ListenableBuilder(
                  listenable: deps.nutstoreSync,
                  builder: (context, _) => _library(),
                ),
                SourcesScreen(
                  controller: deps.sources,
                  capabilities: _capabilities,
                  onSettings: _accounts,
                  onShow: _read,
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(24, 12, 24, 4),
                      child: Text('下载时请保持漫笺在前台。若下载中断，可以在这里重试。'),
                    ),
                    Expanded(
                      child: DownloadQueuePanel(
                        queue: deps.downloadQueue,
                        catalog: deps.catalog,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.book_outlined), label: '书库'),
        NavigationDestination(icon: Icon(Icons.cloud_outlined), label: '网盘'),
        NavigationDestination(icon: Icon(Icons.download_outlined), label: '下载'),
      ],
    ),
  );

  Widget _library() {
    final allEntries = deps.catalog.browseEntries;
    if (allEntries.isEmpty) {
      return CNEmptyState(
        title: '书库还没有漫画',
        description: '连接网盘后，可以浏览目录并把漫画加入书库。',
        primaryAction: FilledButton(
          onPressed: () => setState(() => _tab = 1),
          child: const Text('浏览网盘'),
        ),
      );
    }
    final entries = filterLibraryEntries(
      allEntries,
      '全部',
      author: _authorFilter,
      reading: _readingFilter,
      publication: _publicationFilter,
    );
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                LibraryAuthorFilterButton(
                  filter: _authorFilter,
                  series: allEntries.map((entry) => entry.series),
                  onChanged: (value) => setState(() => _authorFilter = value),
                ),
                CNPopupMenuButton<LibraryReadingFilter>(
                  tooltip: '筛选阅读状态',
                  initialValue: _readingFilter,
                  onSelected: (value) => setState(() => _readingFilter = value),
                  itemBuilder: (_) => [
                    for (final value in LibraryReadingFilter.values)
                      CheckedPopupMenuItem(
                        value: value,
                        checked: value == _readingFilter,
                        child: Text(value.label),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(_readingFilter.label),
                  ),
                ),
                CNPopupMenuButton<LibraryPublicationFilter>(
                  tooltip: '筛选连载状态',
                  initialValue: _publicationFilter,
                  onSelected: (value) =>
                      setState(() => _publicationFilter = value),
                  itemBuilder: (_) => [
                    for (final value in LibraryPublicationFilter.values)
                      CheckedPopupMenuItem(
                        value: value,
                        checked: value == _publicationFilter,
                        child: Text(value.label),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(_publicationFilter.label),
                  ),
                ),
                Text('${entries.length} 本漫画'),
              ],
            ),
          ),
        ),
        if (entries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: CNEmptyState(
              title: '没有符合条件的漫画',
              description: '可以调整作者、阅读状态或连载状态筛选。',
              primaryAction: TextButton(
                onPressed: () => setState(() {
                  _authorFilter = const LibraryAuthorFilter.all();
                  _readingFilter = LibraryReadingFilter.all;
                  _publicationFilter = LibraryPublicationFilter.all;
                }),
                child: const Text('清除筛选'),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final progress = entry.progress;
              final unavailable = _capabilities.unavailableReason(
                entry.document.format,
              );
              return ListTile(
                leading: const Icon(Icons.auto_stories_outlined),
                title: Text(entry.publication.title),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      unavailable ??
                          (progress == null
                              ? entry.series.title
                              : '${entry.series.title} · 上次读到第 ${progress.pageIndex + 1} 页'),
                    ),
                    if (entry.series.author?.trim() case final author?
                        when author.isNotEmpty)
                      TextButton(
                        key: ValueKey('ipad-author:${entry.document.id.value}'),
                        onPressed: () => setState(
                          () => _authorFilter = LibraryAuthorFilter([author]),
                        ),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          alignment: Alignment.centerLeft,
                        ),
                        child: Text(author),
                      ),
                  ],
                ),
                onTap: _opening || unavailable != null
                    ? null
                    : () => _read(entry),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: unavailable ?? '管理本机下载',
                      icon: const Icon(Icons.download_for_offline_outlined),
                      onPressed: unavailable == null
                          ? () => _downloads(entry)
                          : null,
                    ),
                    CNPopupMenuButton<String>(
                      tooltip: '作品操作',
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'volume', child: Text('单本评价…')),
                        PopupMenuItem(value: 'series', child: Text('系列评价…')),
                        PopupMenuItem(
                          value: 'statistics',
                          child: Text('系列阅读统计'),
                        ),
                      ],
                      onSelected: (value) {
                        if (value == 'statistics') {
                          _statistics(entry);
                        } else {
                          _review(entry, series: value == 'series');
                        }
                      },
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
