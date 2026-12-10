import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart'
    show getApplicationCacheDirectory;

import '../library/library_macos_chrome.dart' show mediaLibraryContentInset;
import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import 'official_comic_site.dart';
import 'baozi_publisher_covers.dart';
import 'shared_web_read.dart';
import 'web_comic_document.dart';
import 'web_comic_download.dart';
import 'web_comic_download_dialog.dart';
import 'web_comic_http.dart';
import 'web_comic_reader_route.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'web_cover_image.dart';
import 'web_favorites.dart';
import 'web_reading_history.dart';
import 'web_source_catalog.dart';
import 'web_work_directory.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'official_comic_home.dart';
part 'official_comic_search.dart';
part 'official_comic_directory.dart';
part 'official_comic_webview.dart';

class OfficialComicReader extends StatefulWidget {
  const OfficialComicReader({
    super.key,
    required this.site,
    required this.store,
    required this.preferences,
    required this.appPreferences,
    this.start,
    this.onWebViewCreated,
    this.onHome,
    this.returnToDirectory = false,
    this.readingGroup,
  }) : _preparing = null;

  OfficialComicReader._prepare(
    OfficialComicReader parent,
    Uri url,
    Completer<WebReaderChapter<Uri>> ready,
  ) : site = parent.site,
      store = parent.store,
      preferences = parent.preferences,
      appPreferences = parent.appPreferences,
      readingGroup = parent.readingGroup,
      start = url,
      returnToDirectory = false,
      onHome = null,
      onWebViewCreated = null,
      _preparing = ready;
  final Completer<WebReaderChapter<Uri>>? _preparing;
  final OfficialComicSite site;
  final WebComicStore store;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  final Uri? start;
  final VoidCallback? onHome;
  final bool returnToDirectory;
  final List<WebDownloadChapter>? readingGroup;
  final ValueChanged<InAppWebViewController>? onWebViewCreated;
  @override
  State<OfficialComicReader> createState() => _OfficialComicReaderState();
}

class _OfficialComicReaderState extends State<OfficialComicReader> {
  late Uri _initial;
  Uri? _currentChapter, _catalog;
  bool _choosingDownload = false;
  ({Uri url, Completer<WebComicDocument> ready})? _requested;
  Uri? _extracting;
  int _navigation = 0, _browserInstance = 0;
  bool _reading = false, _keepPageList = false;
  InAppWebViewController? _web;
  Uri? _failed;
  String? _message;
  bool _loading = true, _canBack = false;
  _HomeContents? _home;
  bool _refreshingHome = false;
  late bool _loadingBrowse, _backgroundWebView;
  Uri? _originalPage;
  WebComicHttp? _searchHttp;
  bool _usesNativeSearch(Uri url) =>
      widget.site.isCopyManga &&
      widget.site.isSearch(url) &&
      url != _originalPage;
  bool get _nativeSearch => _usesNativeSearch(_initial);
  _WebsiteDirectory? _directory;
  String? _directoryGroup;
  ReaderFullscreenSession? _fullscreen;
  late final _browseScript = rootBundle.loadString(
    'assets/web_comics/website_browse.js',
  );
  int? _browseGeneration;
  late final _homeScript = rootBundle.loadString(
    'assets/web_comics/website_home.js',
  );
  final _loadPercent = ValueNotifier(0);
  bool get _showLoadProgress =>
      _loading && !_reading && !_choosingDownload && _runtimeError == null;
  WebViewEnvironment? _environment;
  Future<void>? _windowsStartup;
  String? _runtimeError;

  Future<void> _prepareWindows() async {
    try {
      final db = widget.store.path;
      final base = db == null
          ? (await getApplicationCacheDirectory()).path
          : p.dirname(db);
      final environment = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: p.join(base, 'WebsiteWebView2'),
        ),
      );
      if (mounted) {
        setState(() => _environment = environment);
      } else {
        await environment.dispose();
      }
    } catch (_) {
      if (mounted) {
        final ready = widget._preparing;
        if (ready != null && !ready.isCompleted) {
          ready.completeError(ComicDocumentException(tr('无法启动章节加载器。')));
        }
        setState(
          () => _runtimeError = tr('请确认已安装 Microsoft Edge WebView2 运行时，再返回重试。'),
        );
      }
    }
  }

  @override
  void dispose() {
    _searchHttp?.close();
    _fullscreen?.close();
    final pending = _requested?.ready;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(ComicDocumentException(tr('网站已关闭。')));
    }
    final environment = _environment;
    if (environment != null) unawaited(environment.dispose());
    _loadPercent.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final lastChapter = widget.store.lastWebsiteChapter(widget.site.name);
    _initial = widget.start != null && widget.site.accepts(widget.start)
        ? widget.start!
        : widget.site.chapter(Uri.tryParse(lastChapter ?? '')) ??
              widget.site.home;
    _currentChapter = widget.site.chapter(_initial);
    _catalog = widget.site.workPage(_initial);
    _loadingBrowse = widget.site.isBrowse(_initial);
    _backgroundWebView = _needsBackgroundWebView(_initial);
    if (widget.site.isHome(_initial)) {
      final cached = widget.store.cachedHome(widget.site.name);
      if (cached != null) {
        try {
          final home = _HomeContents.parse(widget.site, cached.snapshot);
          if (home != null &&
              widget.site.isHome(home.page) &&
              home.controls.isEmpty) {
            _home = home;
            _refreshingHome =
                DateTime.now().difference(cached.updated) >=
                const Duration(minutes: 10);
            _loading = _refreshingHome;
            _loadingBrowse = false;
          }
        } on Object {
          // Reload snapshots that no longer match the site's card structure.
        }
      }
    }
    if (_nativeSearch) {
      unawaited(_searchCopy());
    } else if (_home == null || _refreshingHome) {
      _ensureEnvironment();
    }
  }

  Future<void> _searchCopy() async {
    final http = _searchHttp = WebComicHttp();
    final page = _initial;
    try {
      final results = await _copySearchPage(http, page, site: widget.site);
      if (!mounted || _searchHttp != http) return;
      setState(() {
        _home = results;
        _loading = _loadingBrowse = false;
      });
    } catch (error) {
      if (mounted && _searchHttp == http) {
        _failure(
          page,
          error is ComicDocumentException ? error.message : tr('未能取得搜索结果，请重试。'),
        );
      }
    } finally {
      if (_searchHttp == http) _searchHttp = null;
      http.close();
    }
  }

  void _ensureEnvironment() {
    if (Platform.isWindows) _windowsStartup ??= _prepareWindows();
  }

  bool _needsBackgroundWebView(Uri? url) =>
      url != null &&
      _originalPage?.toString() != url.toString() &&
      (widget.site.isBrowse(url) || widget.site.catalogIdentity(url) != null);

  Future<void> _visit(Uri url) async {
    _searchHttp?.close();
    _searchHttp = null;
    final background = _needsBackgroundWebView(url);
    final web = !_usesNativeSearch(url) && background == _backgroundWebView
        ? _web
        : null;
    setState(() {
      _web = web;
      _refreshingHome =
          background &&
          widget.site.isHome(url) &&
          widget.site.isHome(_home?.page);
      if (!_refreshingHome) _home = null;
      _directory = null;
      _catalog = widget.site.workPage(url);
      _backgroundWebView = background;
      _loadingBrowse =
          background && widget.site.isBrowse(url) && !_refreshingHome;
      _initial = url;
      if (web == null) _browserInstance++;
      _navigation++;
      _extracting = null;
      _currentChapter = widget.site.chapter(url);
      _message = null;
      _failed = null;
      _loading = true;
    });
    if (_nativeSearch) {
      await _searchCopy();
      return;
    }
    _ensureEnvironment();
    await web?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
  }

  Future<void> _openPage(InAppWebViewController controller, Uri? url) async {
    if (url == null ||
        !widget.site.isBrowse(url) ||
        _originalPage?.toString() == url.toString()) {
      await _openChapter(controller, url);
      return;
    }
    final generation = _navigation;
    if (!_active(controller, generation) || _browseGeneration == generation) {
      return;
    }
    _browseGeneration = generation;
    final timer = Stopwatch()..start();
    try {
      final isWork = widget.site.workPage(url) != null;
      final script = await (widget.site.isHome(url)
          ? _homeScript
          : _browseScript);
      var waitForDom = widget.site.isHome(url);
      while (_active(controller, generation)) {
        final raw = waitForDom
            ? (await controller.callAsyncJavaScript(
                functionBody:
                    '''
                if (document.readyState === 'loading') {
                  await new Promise(resolve => {
                    const done = () => {
                      clearTimeout(timer);
                      document.removeEventListener('DOMContentLoaded', done);
                      resolve();
                    };
                    const timer = setTimeout(done, 1500);
                    document.addEventListener('DOMContentLoaded', done, {once:true});
                  });
                }
                return (
                  $script
                );
              ''',
              ))?.value
            : await controller.evaluateJavascript(source: script);
        waitForDom = false;
        if (!_active(controller, generation)) return;
        if (raw is String) {
          final content = isWork ? null : _HomeContents.parse(widget.site, raw);
          final directory = isWork
              ? _WebsiteDirectory.parse(widget.site, raw)
              : null;
          if ((content?.page ?? directory?.book.url) ==
                  Uri.parse(url.toString()) &&
              (content != null || directory != null)) {
            if (content != null &&
                widget.site.isHome(content.page) &&
                content.controls.isEmpty) {
              widget.store.cacheHome(widget.site.name, raw);
            }
            setState(() {
              _refreshingHome = false;
              _home = content;
              _directory = directory;
              _catalog = widget.site.workPage(url);
              if (directory?.japanese == true) {
                widget.store.rememberJapaneseWork(
                  widget.site.sourceKey,
                  _catalog!.pathSegments[1],
                );
              }
              if (content == null || content.controls.isEmpty) _web = null;
              _canBack = _loading = _loadingBrowse = false;
              _failed = null;
              _message = null;
            });
            return;
          }
        }
        if (timer.elapsed >= const Duration(seconds: 12)) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } catch (_) {
      if (!_active(controller, generation)) return;
    }
    if (_active(controller, generation)) {
      _failure(url, tr('暂未取得网站内容。可以重试，或打开原网页查看。'));
    }
  }

  Future<void> _turnPage(String id) async {
    if (_nativeSearch) {
      await _visit(
        _initial.replace(
          queryParameters: {..._initial.queryParameters, 'page': id},
        ),
      );
      return;
    }
    final web = _web, content = _home;
    if (web == null || content == null || _loadingBrowse) return;
    final generation = ++_navigation;
    _browseGeneration = generation;
    setState(() => _loadingBrowse = true);
    try {
      // The public pager replaces the result list in place. Observe that one
      // update so the bridge never returns the preceding page's cards.
      final result = await web.callAsyncJavaScript(
        arguments: {'id': id},
        functionBody: '''
        const list = document.querySelector('#comic');
        const previous = list?.querySelector('.exemptComic_Item');
        const item = [...document.querySelectorAll('#comic .page-all li')].find(li =>
          li.classList.contains('page-all-item') ? li.textContent.trim() === id : li.classList.contains(id));
        const link = item?.querySelector('a');
        if (!list || !link) return false;
        return await new Promise(resolve => {
          const finish = ok => { observer.disconnect(); clearTimeout(timer); resolve(ok); };
          const observer = new MutationObserver(() => {
            const first = document.querySelector('#comic .exemptComic_Item');
            if (first && first !== previous) finish(true);
          });
          observer.observe(list.parentElement, {childList:true, subtree:true});
          const timer = setTimeout(() => finish(false), 12000);
          link.click();
        });
      ''',
      );
      if (!_active(web, generation)) return;
      if (result?.value == true) {
        _browseGeneration = null;
        await _openPage(web, content.page);
        return;
      }
    } catch (_) {
      if (!_active(web, generation)) return;
    }
    _failure(content.page, tr('未能取得这一页的搜索结果。'));
  }

  Future<void> _openFromHome(Uri url) async {
    final navigator = Navigator.of(context);
    final work = widget.site.workPage(url);
    if (work != null && _home?.japaneseWorks.contains(work) == true) {
      widget.store.rememberJapaneseWork(
        widget.site.sourceKey,
        work.pathSegments[1],
      );
    }
    if (widget.site.isSearch(_home?.page) && widget.site.isSearch(url)) {
      await _visit(url);
      return;
    }
    final homeRoute = ModalRoute.of(context)!;
    await navigator.push(
      webComicEntryRoute<void>(
        (_) => OfficialComicReader(
          site: widget.site,
          store: widget.store,
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          start: url,
          returnToDirectory: _directory != null,
          readingGroup: _directory
              ?.groups[_directoryGroup ?? _directory!.groups.keys.first],
          onHome:
              widget.onHome ??
              () {
                navigator.popUntil((route) => route == homeRoute);
                if (mounted && !widget.site.isHome(_home?.page)) {
                  _originalPage = null;
                  _visit(widget.site.home);
                }
              },
        ),
      ),
    );
    if (mounted &&
        work != null &&
        _home != null &&
        widget.site == OfficialComicSite.baozi) {
      setState(() {});
    }
  }

  void _failure(Uri? url, String reason) {
    if (!mounted || !widget.site.accepts(url)) return;
    final preparing = widget._preparing;
    if (preparing != null && !preparing.isCompleted) {
      preparing.completeError(ComicDocumentException(reason));
      return;
    }
    if (!_reading && _requested == null) {
      _fullscreen?.close();
      _fullscreen = null;
    }
    final pending = _requested?.ready;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(ComicDocumentException(reason));
    }
    setState(() {
      _navigation++;
      _extracting = null;
      _failed = url;
      if (_refreshingHome) {
        _refreshingHome = false;
        _web = null;
      }
      _message = reason;
      _loading = false;
    });
  }

  bool get _canLoadChapter => !_reading || _requested != null;

  // The plugin wraps the same platform controller separately for creation and
  // navigation events on macOS and iOS.
  bool _owns(InAppWebViewController controller) =>
      identical(_web?.platform, controller.platform);

  bool _active(InAppWebViewController controller, int generation) =>
      mounted &&
      _canLoadChapter &&
      _owns(controller) &&
      generation == _navigation;

  Future<void> _openChapter(InAppWebViewController controller, Uri? url) async {
    final site = widget.site;
    final chapter = site.chapter(url)?.removeFragment();
    if (chapter == null ||
        !_owns(controller) ||
        !_canLoadChapter ||
        _failed != null ||
        _extracting == chapter) {
      return;
    }
    _extracting = chapter;
    final generation = _navigation;
    final clock = Stopwatch()..start();
    try {
      while (_active(controller, generation)) {
        final result = await controller.evaluateJavascript(
          source: site.pageManifestScript,
        );
        if (!_active(controller, generation)) return;
        if (result is String) {
          final manifest = jsonDecode(result) as Map;
          final url = site.chapter(Uri.tryParse(manifest['url'] as String));
          final images = List<String>.from(manifest['images'] as List);
          final total = manifest['total'] as int? ?? 0;
          if (url?.removeFragment() == chapter &&
              images.isNotEmpty &&
              total >= images.length &&
              total <= 2000 &&
              images.length == images.toSet().length &&
              images.every(site.isPageImage)) {
            await _presentChapter(
              chapter,
              manifest,
              images,
              total,
              controller,
              generation,
            );
            return;
          }
        }
        if (clock.elapsed > const Duration(seconds: 15)) break;
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
    } catch (_) {
      if (!_active(controller, generation)) return;
    }
    if (_active(controller, generation)) {
      _failure(chapter, tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
    }
  }

  Future<void> _presentChapter(
    Uri chapter,
    Map manifest,
    List<String> images,
    int total,
    InAppWebViewController controller,
    int generation,
  ) async {
    final site = widget.site;
    final comic = site.workId(chapter);
    final work = site.work(comic);
    Uri? neighbor(String key) {
      final value = manifest[key] as String?;
      if (value == null) return null;
      final target = site.chapter(Uri.tryParse(value))?.removeFragment();
      return target != null && target != chapter && site.workId(target) == comic
          ? target
          : null;
    }

    final request = _requested;
    if (_choosingDownload || request != null) {
      if (request == null || request.ready.isCompleted) return;
      final expected = site.chapter(request.url);
      final q = request.url.queryParameters;
      final matches = expected == null
          ? comic == q['comic_id'] &&
                chapter.pathSegments.last ==
                    '${q['section_slot']}_${q['chapter_slot']}.html'
          : expected.path == chapter.path;
      if (!matches) {
        // A late callback from a preceding navigation must not fulfill this request.
        return;
      }
    }
    final previous = neighbor('previous'), next = neighbor('next');
    Uri? sameChapterPart(Uri? link) {
      if (site != OfficialComicSite.baozi || link == null) return null;
      return site.catalogEpisode(link.pathSegments.last) ==
              site.catalogEpisode(chapter.pathSegments.last)
          ? link
          : null;
    }

    final prevPart = sameChapterPart(previous),
        nextPart = sameChapterPart(next);
    final multipart = prevPart != null || nextPart != null;
    final source = site.sourceKey;
    final partial = images.length < total;
    final pageList = partial
        ? _CopyPageList(
            controller,
            chapter,
            total,
            images,
            () => request != null
                ? identical(_requested?.ready, request.ready) &&
                      _active(controller, generation)
                : mounted &&
                      _reading &&
                      _keepPageList &&
                      _owns(controller) &&
                      generation == _navigation,
            () {
              if (request == null) {
                setState(() {
                  _keepPageList = false;
                  _web = null;
                });
              }
            },
          )
        : null;
    final document = WebComicDocument.website(
      source,
      comic,
      chapter.pathSegments.lastWhere((segment) => segment.isNotEmpty),
      images,
      rightToLeft:
          widget.store.isJapaneseWork(source, comic) ||
          webComicReadsRightToLeft(source, manifest['title'] as String),
      chapterUrl: chapter,
      publishedCount: site.isCopyManga ? total : null,
      resolve: pageList?.resolve,
      pageCache: widget.store.pageCache,
      pagination: multipart
          ? (url: chapter, previous: prevPart, next: nextPart)
          : null,
    );
    if (request != null) {
      request.ready.complete(document);
      return;
    }
    setState(() {
      _reading = true;
      _keepPageList = partial || multipart;
      if (!_keepPageList) _web = null;
      _canBack = false;
    });
    final group = widget.readingGroup;
    final identity = site.catalogIdentity(chapter);
    final index =
        group?.indexWhere(
          (entry) => site.catalogIdentity(Uri.tryParse(entry.id!)) == identity,
        ) ??
        -1;
    WebDownloadChapter? listed(int offset) {
      final i = index + offset;
      return group != null && index >= 0 && i >= 0 && i < group.length
          ? group[i]
          : null;
    }

    final before = listed(-1), after = listed(1);
    Uri? linkFor(WebDownloadChapter? entry) =>
        entry == null ? null : Uri.parse(entry.id!);
    final store = widget.store;
    final prepared = WebReaderChapter<Uri>(
      document: document,
      chapterUrl: chapter,
      chapters: index < 0 || group == null
          ? null
          : (
              selected: index,
              count: group.length,
              at: (int i) => Uri.parse(group[i].id!),
              title: (int i) => group[i].title,
            ),
      openCompleteChapter: !multipart
          ? null
          : (_, token) async {
              try {
                return await document.completeWebsiteChapter(
                  source,
                  token,
                  _loadDownloadPage,
                );
              } finally {
                _requested = null;
              }
            },
      onOpened: () =>
          store.rememberWebsiteChapter(site.name, chapter.toString()),
      title: manifest['title'] as String,
      label: manifest['label'] as String,
      previous: prevPart ?? (index >= 0 ? linkFor(before) : previous),
      next: nextPart ?? (index >= 0 ? linkFor(after) : next),
      previousTitle: index >= 0 && prevPart == null
          ? before?.title
          : manifest['previousTitle'] as String?,
      nextTitle: index >= 0 && nextPart == null
          ? after?.title
          : manifest['nextTitle'] as String?,
    );
    final preparing = widget._preparing;
    if (preparing != null) {
      if (preparing.isCompleted) {
        document.close();
      } else {
        preparing.complete(prepared);
      }
      return;
    }
    prepared.release = () {
      if (mounted && _keepPageList) {
        setState(() {
          _keepPageList = false;
          _web = null;
        });
      }
    };
    try {
      await openWebComicReader<Uri>(
        context,
        first: prepared,
        load: _prepareAdjacent,
        source: source,
        store: widget.store,
        preferences: widget.preferences,
        appPreferences: widget.appPreferences,
        fullscreen: _fullscreen ??= ReaderFullscreenSession(),
      );
    } finally {
      _fullscreen?.close();
      _fullscreen = null;
      if (mounted && widget.returnToDirectory) {
        Navigator.of(context).pop();
      } else if (mounted) {
        setState(() {
          _browserInstance++;
          _initial = work;
          _loadingBrowse = site.isBrowse(_initial);
          _backgroundWebView = _needsBackgroundWebView(_initial);
          _currentChapter = site.chapter(_initial);
          _extracting = null;
          _navigation++;
          _loading = true;
          _reading = false;
          _web = null;
          _keepPageList = false;
        });
      }
    }
  }

  // Prepare the next chapter using its own headless browser. The currently
  // open chapter keeps its lazy-page resolver if the new load fails or is cancelled.
  Future<WebReaderChapter<Uri>> _prepareAdjacent(
    Uri url,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    final ready = Completer<WebReaderChapter<Uri>>();
    final parent = widget;
    final entry = OverlayEntry(
      builder: (_) =>
          Offstage(child: OfficialComicReader._prepare(parent, url, ready)),
    );
    Overlay.of(context).insert(entry);
    void release() {
      entry.remove();
      entry.dispose();
    }

    try {
      final result = await token.wait(
        ready.future.timeout(const Duration(seconds: 45)),
      );
      if (result.document.pagination != null ||
          result.document.pageCount > result.document.images.length) {
        result.release = release;
      } else {
        release();
      }
      return result;
    } catch (_) {
      if (!ready.isCompleted) {
        ready.completeError(ComicDocumentException(tr('章节加载已结束。')));
      }
      // A completed result can race cancellation before ownership transfers.
      ready.future.then((chapter) => chapter.document.close()).ignore();
      release();
      rethrow;
    }
  }

  Future<WebComicDocument> _loadDownloadPage(
    Uri uri,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    final ready = Completer<WebComicDocument>();
    _requested = (url: uri, ready: ready);
    unawaited(
      _visit(uri).catchError((Object error, StackTrace stack) {
        if (!ready.isCompleted) ready.completeError(error, stack);
      }),
    );
    try {
      return await token.wait(
        ready.future.timeout(const Duration(seconds: 45)),
      );
    } catch (_) {
      _requested = null;
      if (!ready.isCompleted) {
        ready.completeError(ComicDocumentException(tr('章节加载已结束。')));
      }
      ready.future.then((doc) => doc.close()).ignore();
      rethrow;
    }
  }

  Future<void> _downloadCatalog() async {
    final catalog = _catalog;
    if (catalog == null || _choosingDownload) return;
    setState(() => _choosingDownload = true);
    var visited = false;
    final snapshot = _directory;
    try {
      var directory = snapshot;
      if (directory == null && _web != null) {
        final result = await _web!.evaluateJavascript(
          source: await _browseScript,
        );
        if (result is String) {
          directory = _WebsiteDirectory.parse(widget.site, result);
        }
      }
      if (!mounted ||
          directory == null ||
          widget.site.workPage(directory.book.url) != catalog) {
        return;
      }
      await chooseWebDownload(
        context,
        series: directory.book.title,
        initialGroup: _directoryGroup,
        chapters: directory.groups.values.expand((rows) => rows).toList(),
        importFile: widget.store.importDownload!,
        open: (entry, token) async {
          token.throwIfCancelled();
          visited = true;
          final document = await _loadDownloadPage(Uri.parse(entry.id!), token);
          if (document.pagination == null) return document;
          try {
            return await document.completeWebsiteChapter(
              widget.site.sourceKey,
              token,
              _loadDownloadPage,
            );
          } finally {
            document.close();
          }
        },
      );
    } catch (_) {
      if (mounted) {
        cnShowNotice(context, CNNotice(title: tr('无法读取当前作品目录，请重新打开后重试。')));
      }
    } finally {
      _requested = null;
      if (mounted) {
        if (visited && snapshot != null) {
          setState(() {
            _navigation++;
            _directory = snapshot;
            _catalog = catalog;
            _currentChapter = null;
            _web = null;
            _loadingBrowse = _loading = false;
            _message = null;
            _failed = null;
          });
        } else if (visited) {
          await _visit(catalog);
        }
        if (mounted) setState(() => _choosingDownload = false);
      }
    }
  }

  InAppWebView _websiteView() => InAppWebView(
    key: ValueKey(_browserInstance),
    webViewEnvironment: _environment,
    initialUrlRequest: URLRequest(url: WebUri.uri(_initial)),
    initialSettings: InAppWebViewSettings(
      allowFileAccess: false,
      allowContentAccess: false,
      contentBlockers: [
        ...widget.site.chapterImageRules,
        if (_backgroundWebView) ...widget.site.browseCoverRules,
      ],
      supportMultipleWindows: true,
      useShouldOverrideUrlLoading: true,
      disableDefaultErrorPage: true,
      incognito: !Platform.isAndroid,
    ),
    onWebViewCreated: (controller) {
      _web = controller;
      widget.onWebViewCreated?.call(controller);
    },
    shouldOverrideUrlLoading: (_, action) async =>
        action.isForMainFrame && !widget.site.accepts(action.request.url)
        ? NavigationActionPolicy.CANCEL
        : NavigationActionPolicy.ALLOW,
    onCreateWindow: (controller, action) async {
      final url = action.request.url;
      if (mounted &&
          _canLoadChapter &&
          _owns(controller) &&
          url != null &&
          widget.site.accepts(url)) {
        await _visit(url);
      }
      return false;
    },
    onLoadStart: (controller, url) {
      if (mounted &&
          _canLoadChapter &&
          _owns(controller) &&
          widget.site.accepts(url)) {
        _loadPercent.value = 0;
        setState(() {
          _navigation++;
          _extracting = null;
          if (!_backgroundWebView && _needsBackgroundWebView(url)) {
            _backgroundWebView = true;
            _initial = url!;
            _web = null;
            _browserInstance++;
          }
          _loadingBrowse =
              !_refreshingHome &&
              _originalPage?.toString() != url.toString() &&
              (widget.site.isBrowse(url) ||
                  (_loadingBrowse && widget.site.catalogIdentity(url) == null));
          _currentChapter = widget.site.chapter(url);
          _catalog = widget.site.workPage(url);
          _loading = true;
          _failed = null;
          _message = null;
        });
      }
    },
    onProgressChanged: (controller, percent) {
      if (mounted && _showLoadProgress && _owns(controller)) {
        _loadPercent.value = percent;
      }
    },
    onPageCommitVisible: (controller, url) => _openPage(controller, url),
    onLoadStop: (controller, url) async {
      if (!mounted || !_canLoadChapter || !_owns(controller)) {
        return;
      }
      if ((_loadingBrowse || _refreshingHome) &&
          widget.site.accepts(url) &&
          !widget.site.isBrowse(url)) {
        _failure(url, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
        return;
      }
      unawaited(_openPage(controller, url));
      if (_backgroundWebView) {
        if (!_loadingBrowse &&
            !_refreshingHome &&
            _currentChapter == null &&
            widget.site.accepts(url) &&
            widget.site.chapter(url) == null &&
            !widget.site.isBrowse(url)) {
          final nav = _navigation;
          unawaited(
            Future<void>.delayed(const Duration(seconds: 5), () {
              if (!mounted ||
                  _navigation != nav ||
                  !_loading ||
                  !_backgroundWebView ||
                  _currentChapter != null ||
                  _message != null) {
                return;
              }
              _failure(url, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
            }),
          );
        }
        return;
      }
      final back = await controller.canGoBack();
      if (mounted && _owns(controller)) {
        setState(() {
          _catalog = widget.site.workPage(url);
          _canBack = back;
          _loading = false;
        });
      }
    },
    onUpdateVisitedHistory: (controller, url, _) {
      if (!_loading && mounted && _owns(controller)) {
        unawaited(_openPage(controller, url));
      }
    },
    onReceivedHttpError: (controller, request, response) async {
      if (_canLoadChapter &&
          _owns(controller) &&
          request.isForMainFrame == true) {
        // A homepage may briefly return a browser verification
        // document before normal navigation publishes the cards.
        if ((_loadingBrowse || _refreshingHome) &&
            widget.site.isBrowse(request.url)) {
          unawaited(_openPage(controller, request.url));
          return;
        }
        // Baozi's public chapter link can show a temporary status
        // document and then navigate itself to the chapter. Give
        // that navigation time before completing a download in error.
        if (widget.site == OfficialComicSite.baozi &&
            response.statusCode == 403 &&
            (request.url.path == '/user/page_direct' ||
                widget.site.chapter(request.url) != null)) {
          final generation = _navigation;
          await Future<void>.delayed(const Duration(seconds: 12));
          if (!_active(controller, generation) ||
              _requested?.ready.isCompleted == true) {
            return;
          }
          final current = await controller.getUrl();
          if (!_active(controller, generation) ||
              current?.toString() != request.url.toString()) {
            return;
          }
        }
        _failure(
          request.url,
          trf('网站返回 HTTP {statusCode}。', {'statusCode': response.statusCode}),
        );
      }
    },
    onReceivedError: (controller, request, error) {
      if (_canLoadChapter &&
          _owns(controller) &&
          request.isForMainFrame == true &&
          error.type != WebResourceErrorType.CANCELLED) {
        _failure(request.url, error.description);
      }
    },
  );

  Widget _backgroundView(BuildContext context) => _BackgroundWebsiteView(
    key: ValueKey(_browserInstance),
    configuration: _websiteView().platform.params,
    size: MediaQuery.sizeOf(context),
    onError: () => _failure(_initial, tr('无法启动后台网页。')),
  );

  @override
  Widget build(BuildContext context) {
    if (widget._preparing != null) {
      if ((_reading && !_keepPageList) ||
          (Platform.isWindows && _environment == null)) {
        return const SizedBox.shrink();
      }
      return _backgroundView(context);
    }
    return Scaffold(
      backgroundColor: CNPalette.of(context).canvas,
      appBar: webComicBar(context, widget.site.title, [
        if (widget.site.isHome(_initial))
          IconButton(
            tooltip: tr('阅读历史'),
            icon: const Icon(CupertinoIcons.clock),
            onPressed: () => showWebReadingHistory(
              context,
              store: widget.store,
              source: widget.site.sourceKey,
              sourceNames: {widget.site.sourceKey: widget.site.title},
              resume: (from, entry) => Navigator.push(
                from,
                webComicEntryRoute<void>(
                  (_) => OfficialComicReader(
                    site: widget.site,
                    store: widget.store,
                    preferences: widget.preferences,
                    appPreferences: widget.appPreferences,
                    start:
                        widget.site.historyChapter(
                          entry.comic,
                          entry.episode,
                          entry.chapterUrl,
                        ) ??
                        widget.site.work(entry.comic),
                    returnToDirectory: true,
                  ),
                ),
              ),
            ),
          ),

        if (widget.store.importDownload != null &&
            (_directory != null || (_originalPage != null && _catalog != null)))
          IconButton(
            tooltip: tr('下载章节或整卷'),
            icon: const Icon(CupertinoIcons.arrow_down_circle),
            onPressed: _choosingDownload ? null : _downloadCatalog,
          ),
        if (_home == null && _directory == null && !_loadingBrowse)
          IconButton(
            tooltip: tr('网站上一页'),
            onPressed: _canBack ? () => _web?.goBack() : null,
            icon: const Icon(CupertinoIcons.chevron_left),
          ),
        if (widget.site.isHome(_home?.page))
          IconButton(
            tooltip: tr('刷新首页'),
            icon: const Icon(CupertinoIcons.arrow_clockwise),
            onPressed: _refreshingHome ? null : () => _visit(widget.site.home),
          )
        else
          IconButton(
            tooltip: tr('网站首页'),
            onPressed:
                widget.onHome ??
                () {
                  _originalPage = null;
                  _visit(widget.site.home);
                },
            icon: const Icon(CupertinoIcons.house),
          ),
      ]),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.site.isHome(_home?.page) && _message != null)
              TextButton.icon(
                onPressed: () => _visit(widget.site.home),
                icon: const Icon(CupertinoIcons.arrow_clockwise, size: 15),
                label: Text(tr('首页更新失败，重试')),
              ),
            if (_showLoadProgress && _home == null)
              ValueListenableBuilder<int>(
                valueListenable: _loadPercent,
                builder: (_, percent, _) => LinearProgressIndicator(
                  value: _nativeSearch ? null : percent / 100,
                ),
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_runtimeError != null)
                    CNEmptyState(
                      title: tr('无法启动网站阅读器'),
                      description: _runtimeError,
                    )
                  else if (!_nativeSearch &&
                      _directory == null &&
                      (_refreshingHome ||
                          _home == null ||
                          _home!.controls.isNotEmpty) &&
                      (!_reading || _keepPageList) &&
                      (!Platform.isWindows || _environment != null))
                    if (_backgroundWebView)
                      _backgroundView(context)
                    else
                      _websiteView(),
                  if (_home case final home?)
                    _OfficialHome(
                      content: home,
                      publisherCovers: widget.site == OfficialComicSite.baozi
                          ? widget.store.baoziCovers
                          : null,
                      open: _openFromHome,
                      showUpdates: widget.site == OfficialComicSite.baozi,
                      turnPage: _turnPage,
                    ),
                  if (_directory case final directory?)
                    _OfficialDirectory(
                      key: ValueKey(directory.book.url),
                      store: widget.store,
                      site: widget.site,
                      content: directory,
                      open: _openFromHome,
                      initialGroup: _directoryGroup,
                      onGroup: (name) => _directoryGroup = name,
                    ),
                  if ((_currentChapter != null ||
                          _loadingBrowse ||
                          ((_backgroundWebView || widget.returnToDirectory) &&
                              _directory == null &&
                              _home == null)) &&
                      _runtimeError == null &&
                      _message == null)
                    ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: Center(
                        child: Text(
                          _loadingBrowse ? tr('正在读取网站内容…') : tr('正在打开章节…'),
                        ),
                      ),
                    ),
                  if (_message != null && !widget.site.isHome(_home?.page))
                    ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: CNEmptyState(
                        title: trf('无法打开{title}', {'title': widget.site.title}),
                        description:
                            '${_failed?.host ?? widget.site.homeHost}\n$_message',
                        secondaryAction: _loadingBrowse
                            ? TextButton(
                                onPressed: () {
                                  final url = _failed ?? _initial;
                                  _originalPage = url;
                                  _web = null;
                                  _visit(url);
                                },
                                child: Text(tr('查看原网页')),
                              )
                            : _currentChapter == null
                            ? null
                            : TextButton(
                                onPressed: () {
                                  _visit(
                                    widget.site.work(
                                      widget.site.workId(_currentChapter!),
                                    ),
                                  );
                                },
                                child: Text(tr('返回作品目录')),
                              ),
                        primaryAction: FilledButton(
                          onPressed: () => _visit(
                            _loadingBrowse && !widget.site.isBrowse(_failed)
                                ? _initial
                                : _failed ?? _initial,
                          ),
                          child: Text(tr('重试')),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
