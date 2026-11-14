import 'dart:async';
import '../platform/local_file_access.dart';
import '../features/folders/folder_settings.dart';
import '../features/folders/folder_settings_editor.dart';
import '../features/folders/folder_settings_scope.dart';
import '../features/library/add_comic_menu.dart';
import '../features/library/local_comic_import.dart';
import '../features/library/local_import_dialog.dart';
import '../features/remarks/library_remark_card.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart'
    show ReaderOpeningIndicator;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../features/accounts/account_sheet.dart';
import '../features/documents/document_capabilities.dart';
import '../features/covers/comic_cover.dart';
import '../features/library/author_filter.dart';
import '../features/library/author_filter_button.dart';
import '../features/library/publication_status.dart';
import '../features/library/shelf_filter.dart';
import '../features/library/series_cover.dart';
import '../features/library/series_cover_picker.dart';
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

class IPadComicNotesApp extends StatefulWidget {
  const IPadComicNotesApp({super.key, required this.dependencies});
  final AppDependencies dependencies;
  @override
  State<IPadComicNotesApp> createState() => _IPadAppState();
}

class _IPadAppState extends State<IPadComicNotesApp> {
  late final preferences = ReaderPreferencesStore(
    file: File(
      p.join(
        p.dirname(widget.dependencies.documentsDirectory),
        'reader-preferences.json',
      ),
    ),
  );
  @override
  void dispose() {
    preferences.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FolderSettingsScope(
    store: preferences,
    catalog: widget.dependencies.catalog,
    child: MaterialApp(
      title: '漫笺',
      debugShowCheckedModeBanner: false,
      theme: CNTheme.light(),
      darkTheme: CNTheme.dark(),
      home: _IPadLibrary(
        dependencies: widget.dependencies,
        preferences: preferences,
      ),
    ),
  );
}

class _IPadLibrary extends StatefulWidget {
  const _IPadLibrary({required this.dependencies, required this.preferences});
  final ReaderPreferencesStore preferences;
  final AppDependencies dependencies;

  @override
  State<_IPadLibrary> createState() => _IPadLibraryState();
}

class _IPadLibraryState extends State<_IPadLibrary>
    with WidgetsBindingObserver {
  AppDependencies get deps => widget.dependencies;
  static const _capabilities = DocumentCapabilities.ipad;
  ReaderPreferencesStore get _readerPreferences => widget.preferences;
  final _localFiles = LocalFileAccess();
  bool _importing = false;
  Future<bool> Function()? _closeReader;
  int _tab = 0;
  String? _openingTitle;
  CancellationController? _openingRequest;
  bool get _opening => _openingTitle != null;
  LibraryAuthorFilter _authorFilter = const LibraryAuthorFilter.all();
  LibraryReadingFilter _readingFilter = LibraryReadingFilter.all;
  LibraryPublicationFilter _publicationFilter = LibraryPublicationFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_localFiles.start(_openExternal));
    });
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
    _openingRequest?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _localFiles.dispose();
    super.dispose();
  }

  Future<void> _accounts() =>
      showAccountPanel(context, deps.accounts, cloud: deps.accounts.cloud);

  void _cancelReaderOpening() {
    final request = _openingRequest;
    if (request == null) return;
    _openingRequest = null;
    request.cancel();
    if (_opening) setState(() => _openingTitle = null);
  }

  Future<void> _read(LibraryEntry entry, {VoidCallback? onReaderShown}) async {
    if (_openingRequest != null || !_canUse(entry)) return;
    final request = _openingRequest = CancellationController();
    Future<bool> Function()? closeThisReader;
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
      openingCancellation: request,
      onReaderShown: () {
        if (identical(_openingRequest, request)) _openingRequest = null;
        onReaderShown?.call();
      },
      onSourceCloseAvailable: (close) => _closeReader = closeThisReader = close,
      onReturnHome: () {
        if (mounted) setState(() => _tab = 0);
      },
      onLoading: (loading) {
        if (mounted && identical(_openingRequest, request)) {
          setState(() => _openingTitle = loading ? entry.series.title : null);
        }
      },
    );
    if (identical(_openingRequest, request)) _openingRequest = null;
    if (identical(_closeReader, closeThisReader)) _closeReader = null;
    if (mounted) setState(() {});
  }

  LocalComicImporter _importer() => LocalComicImporter(
    catalog: deps.catalog,
    directory: deps.documentsDirectory,
    covers: deps.preparations.covers,
    capabilities: _capabilities,
    copyFile: _localFiles.copyFile,
    listDirectory: _localFiles.listDirectory,
  );

  void _rememberFolders(LocalComicImporter importer) {
    if (importer.importedOrigins.isEmpty) return;
    try {
      _readerPreferences.rememberDocumentFolders({
        for (final item in importer.importedOrigins.entries)
          item.key: FolderLocation.local(p.dirname(item.value)),
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('漫画已导入，文件夹阅读设置未能保存。')));
      }
    }
  }

  Future<void> _addComics() async {
    if (_importing) return;
    final method = await showAddComicMenu(context, manual: false);
    if (!mounted || method == null) return;
    if (method == AddComicMethod.cloud) {
      setState(() => _tab = 1);
      return;
    }
    LocalFileSelection? selection;
    _importing = true;
    final importer = _importer();
    try {
      selection = await _localFiles.pick(
        folder: method == AddComicMethod.folder,
      );
      if (selection == null || !mounted) return;
      await showLocalImportDialog(
        context,
        importer: importer,
        folder: method == AddComicMethod.folder ? selection.paths.single : null,
        files: method == AddComicMethod.folder
            ? const []
            : selection.paths.where(isLocalComicPath).toList(),
        onFolderSettings: (path) async {
          await editFolderSettings(
            context,
            _readerPreferences,
            FolderLocation.local(path),
          );
        },
        onChanged: () {
          if (mounted) setState(() => _tab = 0);
        },
      );
      _rememberFolders(importer);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ComicDocumentException
                  ? error.message
                  : '无法导入，请检查文件访问权限和剩余空间。',
            ),
          ),
        );
      }
    } finally {
      if (selection != null) await _localFiles.release(selection);
      _importing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _openExternal(LocalFileSelection selection) async {
    if (!mounted || _importing) return;
    if (_closeReader case final close?) {
      if (!await close() || !mounted) return;
    } else if (ModalRoute.of(context)?.isCurrent != true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先完成当前编辑，再打开漫画文件。')));
      return;
    }
    _importing = true;
    final importer = _importer();
    try {
      if (selection.paths.length == 1 &&
          await Directory(selection.paths.single).exists()) {
        if (!mounted) return;
        await showLocalImportDialog(
          context,
          importer: importer,
          folder: selection.paths.single,
          onChanged: () {
            if (mounted) setState(() => _tab = 0);
          },
          onFolderSettings: (path) async {
            await editFolderSettings(
              context,
              _readerPreferences,
              FolderLocation.local(path),
            );
          },
        );
      } else {
        final files = selection.paths.where(isLocalComicPath).toList();
        if (files.length == 1) {
          final result = await importer.importFile(files.single);
          _rememberFolders(importer);
          if (mounted) {
            setState(() => _tab = 0);
            final shown = Completer<void>();
            final closed = _read(result.entry, onReaderShown: shown.complete);
            // Subsequent Files requests may replace this reader while its
            // normal completion continues to own document cleanup.
            await Future.any([shown.future, closed]);
          }
        } else if (files.isNotEmpty && mounted) {
          await showLocalImportDialog(
            context,
            importer: importer,
            files: files,
            onChanged: () {
              if (mounted) setState(() => _tab = 0);
            },
          );
        }
      }
      _rememberFolders(importer);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ComicDocumentException
                  ? error.message
                  : '无法打开所选漫画，请检查访问权限。',
            ),
          ),
        );
      }
    } finally {
      _importing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _remark(LibraryEntry entry, {required bool series}) async {
    if (deps.catalog is! LibraryRemarksStore) return;
    await showLibraryRemarkEditor(
      context,
      store: deps.catalog as LibraryRemarksStore,
      target: series
          ? LibraryRemarkTarget.series(entry.series.id)
          : LibraryRemarkTarget.publication(entry.publication.id),
      title: series ? entry.series.title : entry.publication.title,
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
          tooltip: '添加漫画',
          onPressed: _importing ? null : _addComics,
          icon: const Icon(CupertinoIcons.plus),
        ),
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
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
          if (_openingTitle case final title?)
            ReaderOpeningIndicator(
              title: title,
              onCancel: _cancelReaderOpening,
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

  Future<void> _chooseCover(LibraryEntry entry) async {
    final summary = deps.catalog.seriesSummaries
        .where((summary) => summary.series.id == entry.series.id)
        .firstOrNull;
    if (summary == null) return;
    final choice = await chooseSeriesCover(
      context,
      summary: summary,
      covers: deps.preparations.covers,
      applicationSupport: Directory(p.dirname(deps.documentsDirectory)),
    );
    if (mounted && choice != null) {
      saveSeriesCover(deps.catalog, summary.series.id, choice.uri);
      setState(() {});
    }
  }

  Widget _library() {
    final allEntries = deps.catalog.browseEntries;
    if (allEntries.isEmpty) {
      return CNEmptyState(
        title: '书库还没有漫画',
        description: '导入本地文件、扫描本地文件夹，或从网盘添加漫画。',
        primaryAction: FilledButton(
          onPressed: _addComics,
          child: const Text('添加漫画'),
        ),
      );
    }
    final customCovers = {
      for (final summary in summarizeSeries(allEntries))
        if (summary.series.coverUri != null) summary.series.id: summary,
    };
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
              final cover = customCovers[entry.series.id];
              return ListTile(
                leading: cover == null
                    ? const Icon(Icons.auto_stories_outlined)
                    : SizedBox(
                        width: 30,
                        height: 44,
                        child: ComicCover(
                          document: seriesCoverEntry(cover).document,
                          title: cover.series.title,
                          cache: deps.preparations.covers,
                          seriesCover: seriesArtworkUri(cover),
                          applyFolderCover: false,
                          centerInFrame: true,
                        ),
                      ),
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
                        PopupMenuItem(
                          value: 'seriesCover',
                          child: Text('选择系列封面…'),
                        ),
                        PopupMenuItem(
                          value: 'volumeRemark',
                          child: Text('卷册备注…'),
                        ),
                        PopupMenuItem(
                          value: 'seriesRemark',
                          child: Text('系列备注…'),
                        ),
                        PopupMenuItem(
                          value: 'folderSettings',
                          child: Text('所属文件夹设置…'),
                        ),
                        PopupMenuItem(value: 'volume', child: Text('单本评价…')),
                        PopupMenuItem(value: 'series', child: Text('系列评价…')),
                        PopupMenuItem(
                          value: 'statistics',
                          child: Text('系列阅读统计'),
                        ),
                      ],
                      onSelected: (value) {
                        if (value == 'volumeRemark' ||
                            value == 'seriesRemark') {
                          _remark(entry, series: value == 'seriesRemark');
                        } else if (value == 'folderSettings') {
                          final folder = _readerPreferences.folderForEntry(
                            entry,
                          );
                          if (folder != null) {
                            editFolderSettings(
                              context,
                              _readerPreferences,
                              folder,
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('请在网盘中打开所属目录后设置。')),
                            );
                          }
                        } else if (value == 'seriesCover') {
                          unawaited(_chooseCover(entry));
                        } else if (value == 'statistics') {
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
