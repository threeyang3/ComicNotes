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
import 'website_content_probe.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'official_comic_home.dart';
part 'official_comic_search.dart';
part 'official_comic_directory.dart';
part 'official_comic_webview.dart';

// A website visit spans several navigator routes and warmup overlays. Keep
// one pool alive across chapter changes, and skip it for catalog-only visits.
class _WebsiteImages {
  WebComicHttp? _client;
  bool _closed = false;

  WebComicHttp get client {
    if (_closed) throw StateError(tr('阅读已结束。'));
    return _client ??= WebComicHttp.websiteImages();
  }

  void close() {
    _closed = true;
    _client?.close();
  }
}

// A complete Baozi page no longer needs its DOM. Keep only the current
// controller, for one requested neighbor at a time. No URL is synthesized.
class _BaoziPage {
  _BaoziPage(this.web, this.chapter, this.previous, this.next);
  final InAppWebViewController web;
  final Uri chapter;
  final Uri? previous, next;
  Timer? idle;
  bool stopped = false;
  ({
    Uri url,
    Completer<WebReaderChapter<Uri>> ready,
    List<WebDownloadChapter>? group,
  })?
  turn;

  bool canNavigate(Uri url) {
    const site = OfficialComicSite.baozi;
    final target = site.catalogIdentity(url);
    final current = site.catalogIdentity(chapter)!;
    final direct = site.chapter(url);
    return stopped &&
        turn == null &&
        (url == previous || url == next) &&
        target != null &&
        target.comic == current.comic &&
        target.episode != current.episode &&
        (direct == null ||
            direct.pathSegments.last == '${target.episode}.html');
  }
}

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
  }) : _preparing = null,
       _sharedImages = null;

  OfficialComicReader._nested(
    OfficialComicReader parent,
    _WebsiteImages images, {
    required Uri url,
    this.readingGroup,
    this.onHome,
    this.returnToDirectory = false,
    Completer<WebReaderChapter<Uri>>? preparing,
  }) : site = parent.site,
       store = parent.store,
       preferences = parent.preferences,
       appPreferences = parent.appPreferences,
       start = url,
       onWebViewCreated = null,
       _sharedImages = images,
       _preparing = preparing;

  final _WebsiteImages? _sharedImages;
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

class _OfficialComicReaderState extends State<OfficialComicReader>
    with WidgetsBindingObserver {
  late Uri _initial;
  Uri? _currentChapter, _catalog;
  bool _choosingDownload = false;
  ({Uri url, Completer<WebComicDocument> ready})? _requested;
  Uri? _extracting;
  int _navigation = 0, _browserInstance = 0;
  bool _reading = false, _keepPageList = false;
  InAppWebViewController? _web;
  _BaoziPage? _retained;
  Uri? _failed;
  String? _message;
  bool _loading = true, _canBack = false;
  _HomeContents? _home;
  bool _refreshingHome = false;
  late bool _loadingBrowse, _backgroundWebView;
  Uri? _originalPage;
  WebComicHttp? _searchHttp;
  _WebsiteImages? _ownImages;
  _WebsiteImages get _images =>
      widget._sharedImages ?? (_ownImages ??= _WebsiteImages());
  CancellationController? _searchRequest;
  final _searchPages = _SearchPages();
  late final _directories = _DirectoryCache.of(widget.store);
  bool _openingRoute = false, _refreshingDirectory = false;
  Timer? _deadline, _redirectGrace, _chapterLimit;
  VoidCallback? _cancelPoll;

  // Fall back to a poll when the site has no observer or returns incomplete
  // metadata. Don't wake a superseded route or a cancelled chapter later.
  Future<bool> _nextPoll(Duration delay) {
    _cancelPoll?.call();
    final pending = Completer<bool>();
    final timer = Timer(delay, () {
      _cancelPoll = null;
      pending.complete(true);
    });
    _cancelPoll = () {
      timer.cancel();
      _cancelPoll = null;
      pending.complete(false);
    };
    return pending.future;
  }

  void _stopExtraction() {
    _cancelPoll?.call();
    _chapterLimit?.cancel();
    _chapterLimit = null;
  }

  // Some platform loads never report a document or a network error. Arm
  // once per request so a chain of redirects cannot keep a reader waiting.
  void _startDeadline(Uri page) {
    _deadline ??= Timer(const Duration(seconds: 30), () {
      if (mounted && _canLoadChapter) {
        _failure(page, tr('网站响应超时。'));
      }
    });
  }

  void _stopDeadline() {
    _stopExtraction();
    _deadline?.cancel();
    _deadline = null;
    _redirectGrace?.cancel();
    _redirectGrace = null;
  }

  bool _usesNativeSearch(Uri url) =>
      widget.site.isCopyManga &&
      widget.site.isSearch(url) &&
      url != _originalPage;
  bool get _nativeSearch => _usesNativeSearch(_initial);
  bool get _refreshingSearch => _loading && widget.site.isSearch(_home?.page);
  bool get _pendingBrowse =>
      _loadingBrowse ||
      _refreshingHome ||
      _refreshingDirectory ||
      _refreshingSearch;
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
  bool _startingWindows = false;
  String? _runtimeError;

  // Environment creation is shared by subsequent navigations on Windows.
  // Cached pages and native searches do not depend on it. A late startup
  // error must not displace them or overwrite an existing timeout.
  bool get _waitingForBrowser =>
      mounted &&
      _loading &&
      !_nativeSearch &&
      _message == null &&
      _canLoadChapter;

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
      if (_waitingForBrowser) {
        _runtimeError = tr('请确认已安装 Microsoft Edge WebView2 运行时，再返回重试。');
        _failure(
          _initial,
          widget._preparing == null ? _runtimeError! : tr('无法启动章节加载器。'),
        );
      }
    } finally {
      _startingWindows = false;
    }
  }

  @override
  void didHaveMemoryPressure() => _discardPage();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _discardPage();
    }
  }

  void _detachPage() {
    if (_retained == null) return;
    WidgetsBinding.instance.removeObserver(this);
    _retained!.idle?.cancel();
    // The outgoing chapter's release callback may live until the reader
    // closes. Don't let a completed turn retain every subsequent document.
    _retained!.turn = null;
    _retained = null;
  }

  void _discardPage({String? reason, bool rebuild = true}) {
    final held = _retained;
    if (held == null) return;
    final request = held.turn;
    _detachPage();
    _stopDeadline();
    _navigation++;
    _extracting = null;
    _web = null;
    if (request != null) {
      // Ignore all callbacks from this controller before aborting navigation.
      Future<void>.sync(held.web.stopLoading).ignore();
      request.ready.completeError(
        ComicDocumentException(reason ?? tr('章节加载已结束。')),
      );
    }
    if (rebuild && mounted) setState(() {});
  }

  void _retainPage(
    InAppWebViewController web,
    Uri chapter,
    WebReaderChapter<Uri> result,
  ) {
    final held = _retained = _BaoziPage(
      web,
      chapter,
      result.previous,
      result.next,
    );
    WidgetsBinding.instance.addObserver(this);
    void discard() {
      if (identical(_retained, held)) _discardPage();
    }

    result.release = discard;
    held.idle = Timer(const Duration(seconds: 45), discard);
    // Don't delay first paint for outstanding AMP resources. Only reuse
    // after WebKit has acknowledged the stop, never race it with loadUrl.
    Future<void>.sync(web.stopLoading).then<void>((_) {
      held.stopped = true;
    }, onError: (Object _) => discard());
  }

  @override
  void dispose() {
    _discardPage(rebuild: false);
    _stopDeadline();
    _searchRequest?.cancel();
    _searchHttp?.close();
    _ownImages?.close();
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
    // Scan the index while WebKit fetches the chapter, before any page URL
    // is known. Cache failures must never prevent opening an online chapter.
    if (widget.site.catalogIdentity(_initial) != null) {
      widget.store.pageCache?.warmIndex().ignore();
    }
    _catalog = widget.site.workPage(_initial);
    _loadingBrowse = widget.site.isBrowse(_initial);
    _backgroundWebView = _needsBackgroundWebView(_initial);
    if (_catalog case final work?) {
      _directory = _directories.read(widget.site, work.pathSegments[1]);
      if (_directory != null) {
        _catalog = widget.site.workPage(_directory!.book.url);
        _loading = _loadingBrowse = false;
        return;
      }
    }
    if (widget.site.isHome(_initial)) {
      final saved = _savedHome();
      if (saved != null) {
        _home = saved.home;
        _loading = _refreshingHome = saved.stale;
        _loadingBrowse = false;
      }
    }
    if (_nativeSearch) {
      unawaited(_searchCopy());
    } else if (_home == null || _refreshingHome) {
      _startDeadline(_initial);
      _ensureEnvironment();
    }
  }

  ({_HomeContents home, bool stale})? _savedHome() {
    final cached = widget.store.cachedHome(widget.site.name);
    if (cached == null) return null;
    try {
      final home = _HomeContents.parse(widget.site, cached.snapshot);
      if (home != null &&
          widget.site.isHome(home.page) &&
          home.controls.isEmpty) {
        return (
          home: home,
          stale:
              DateTime.now().difference(cached.updated) >=
              const Duration(minutes: 10),
        );
      }
    } on Object {
      // Reload snapshots that no longer match the site's card structure.
    }
    return null;
  }

  Future<void> _searchCopy() async {
    // Reuse the site's connection between pages. Cancel only the superseded
    // request, and never allow its late response to replace a newer query.
    final http = _searchHttp ??= WebComicHttp();
    final request = _searchRequest = CancellationController();
    final page = _initial;
    try {
      final results = await _copySearchPage(
        http,
        page,
        site: widget.site,
        cancellation: request.token,
      );
      if (!mounted || _searchRequest != request) return;
      _searchPages.save(results);
      setState(() {
        _home = results;
        _loading = _loadingBrowse = false;
      });
    } catch (error) {
      if (mounted && _searchRequest == request) {
        _failure(
          page,
          error is ComicDocumentException ? error.message : tr('未能取得搜索结果，请重试。'),
        );
      }
    } finally {
      if (_searchRequest == request) _searchRequest = null;
    }
  }

  void _ensureEnvironment() {
    if (!Platform.isWindows || _environment != null || _startingWindows) return;
    _startingWindows = true;
    unawaited(_prepareWindows());
  }

  bool _needsBackgroundWebView(Uri? url) =>
      url != null &&
      _originalPage?.toString() != url.toString() &&
      (widget.site.isBrowse(url) || widget.site.catalogIdentity(url) != null);

  Future<void> _visit(Uri url, {bool refreshDirectory = false}) async {
    if (!mounted || !widget.site.accepts(url)) return;
    final search = _usesNativeSearch(url);
    if (_loading &&
        widget.site.isSearch(url) &&
        url == _initial &&
        _backgroundWebView) {
      return;
    }
    if (search &&
        _searchRequest != null &&
        _searchKey(url) == _searchKey(_initial)) {
      return;
    }
    _stopDeadline();
    _searchRequest?.cancel();
    _searchRequest = null;
    final cache = search && _failed != url && _home?.page != url
        ? _searchPages.take(url)
        : null;
    final background = _needsBackgroundWebView(url);
    // A direct link or a reader opened from history may reach Home
    // without a parent home route. Reuse its snapshot just as on launch.
    final savedHome =
        background && widget.site.isHome(url) && !widget.site.isHome(_initial)
        ? _savedHome()
        : null;
    final catalog = widget.site.workPage(url);
    final savedDirectory = !refreshDirectory && background && catalog != null
        ? _directories.read(widget.site, catalog.pathSegments[1])
        : null;
    final web =
        !search &&
            savedHome == null &&
            // A superseded browser navigation can still post a load-start
            // event. Do not let it take ownership of a newer search.
            !(_loading && widget.site.isSearch(_initial)) &&
            savedDirectory == null &&
            _failed == null &&
            background == _backgroundWebView
        ? _web
        : null;
    setState(() {
      _web = web;
      _runtimeError = null;
      _loadPercent.value = 0;
      _refreshingHome =
          background &&
          widget.site.isHome(url) &&
          widget.site.isHome(_home?.page);
      // Keep the last successful results visible while loading another page.
      if (savedHome != null) {
        _home = savedHome.home;
        _refreshingHome = savedHome.stale;
      } else if (cache != null) {
        _home = cache;
      } else if (!_refreshingHome &&
          !(background &&
              widget.site.isSearch(url) &&
              widget.site.isSearch(_home?.page))) {
        _home = null;
      }
      _refreshingDirectory = refreshDirectory && _directory != null;
      if (!_refreshingDirectory) _directory = savedDirectory;
      _catalog = widget.site.workPage(savedDirectory?.book.url) ?? catalog;
      _backgroundWebView = background;
      _loadingBrowse =
          background &&
          widget.site.isBrowse(url) &&
          _home == null &&
          _directory == null;
      _initial = url;
      if (web == null) _browserInstance++;
      _navigation++;
      _extracting = null;
      _currentChapter = widget.site.chapter(url);
      _message = null;
      _failed = null;
      _loading =
          cache == null && savedDirectory == null && savedHome?.stale != false;
    });
    if (!_loading) return;
    if (search) {
      await _searchCopy();
      return;
    }
    _startDeadline(url);
    _ensureEnvironment();
    final generation = _navigation;
    try {
      await web?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
    } catch (_) {
      if (mounted && generation == _navigation) {
        _failure(url, tr('无法启动后台网页。'));
      }
    }
  }

  Future<void> _openPage(InAppWebViewController controller, Uri? url) async {
    if (!mounted ||
        !_canLoadChapter ||
        !_owns(controller) ||
        !_matchesChapterEvent(url)) {
      return;
    }
    if (url == null ||
        !widget.site.isBrowse(url) ||
        _originalPage?.toString() == url.toString()) {
      await _openChapter(controller, url);
      return;
    }
    final generation = _navigation;
    if (_browseGeneration == generation) return;
    final work = widget.site.workPage(_initial);
    if (_backgroundWebView &&
        (widget.site.catalogIdentity(_initial) != null ||
            (work != null && !widget.site.matchesWork(work, url)) ||
            (widget.site.isSearch(_initial) && !widget.site.isSearch(url)))) {
      _failure(_initial, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
      return;
    }
    _browseGeneration = generation;
    final timer = Stopwatch()..start();
    try {
      final isWork = widget.site.workPage(url) != null;
      final script = await (widget.site.isHome(url)
          ? _homeScript
          : _browseScript);
      var first = true;
      while (_active(controller, generation)) {
        final raw = first
            ? await _readAtDocumentReady(controller, script)
            : await controller.evaluateJavascript(source: script);
        first = false;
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
            _stopDeadline();
            if (directory != null) {
              _directories.save(
                widget.site,
                directory,
                raw.length,
                requested: _initial,
              );
            }
            setState(() {
              _refreshingDirectory = _refreshingHome = false;
              _home = content;
              _directory = directory;
              if (directory != null &&
                  !directory.groups.containsKey(_directoryGroup)) {
                _directoryGroup = null;
              }
              _catalog = widget.site.workPage(url);
              if (directory?.japanese == true ||
                  (work != null &&
                      _catalog != null &&
                      work != _catalog &&
                      widget.store.isJapaneseWork(
                        widget.site.sourceKey,
                        work.pathSegments[1],
                      ))) {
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
        if (!await _nextPoll(const Duration(milliseconds: 500))) return;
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
      final shown = _home?.page ?? _initial;
      await _visit(
        shown.replace(queryParameters: {...shown.queryParameters, 'page': id}),
      );
      return;
    }
    final web = _web, content = _home;
    if (web == null || content == null || _loading) return;
    final generation = ++_navigation;
    _browseGeneration = generation;
    _startDeadline(content.page);
    setState(() => _loading = true);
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

  Future<void> _openFromHome(Uri url, {bool resume = false}) async {
    final navigator = Navigator.of(context);
    final work = widget.site.workPage(url);
    if (work != null && _home?.japaneseWorks.contains(work) == true) {
      widget.store.rememberJapaneseWork(
        widget.site.sourceKey,
        work.pathSegments[1],
      );
    }
    if (widget.site.isSearch(_initial) && widget.site.isSearch(url)) {
      await _visit(url);
      return;
    }
    if (_openingRoute || _choosingDownload) return;
    _openingRoute = true;
    final homeRoute = ModalRoute.of(context)!;
    final parent = widget, images = _images;
    final directory = _directory;
    final group =
        directory?.groups[_directoryGroup ?? directory.groups.keys.first];
    try {
      await navigator.push(
        webComicEntryRoute<void>(
          (_) => OfficialComicReader._nested(
            parent,
            images,
            url: url,
            returnToDirectory: directory != null || resume,
            readingGroup: group,
            onHome:
                parent.onHome ??
                () {
                  navigator.popUntil((route) => route == homeRoute);
                  if (mounted && !widget.site.isHome(_initial)) {
                    _originalPage = null;
                    _visit(widget.site.home);
                  }
                },
          ),
        ),
      );
    } finally {
      _openingRoute = false;
    }
    if (mounted &&
        (resume ||
            (work != null &&
                _home != null &&
                widget.site == OfficialComicSite.baozi))) {
      setState(() {});
    }
  }

  void _failure(Uri? url, String reason) {
    if (!mounted || !widget.site.accepts(url)) return;
    if (_retained != null) {
      _discardPage(reason: reason);
      return;
    }
    _stopDeadline();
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
      if (_backgroundWebView && widget.site.catalogIdentity(_initial) != null) {
        _failed = _initial;
        _loadingBrowse = false;
      } else {
        _failed = url;
      }
      if (_refreshingDirectory) _catalog = widget.site.workPage(_initial);
      _refreshingHome = _refreshingDirectory = false;
      if (!_reading) _web = null;
      if (_home != null || _directory != null) _loadingBrowse = false;
      _message = reason;
      _loading = false;
    });
  }

  // Removing a cancelled warmup's overlay takes another frame. Ignore
  // native callbacks immediately, including those queued before removal.
  bool get _canLoadChapter =>
      _retained?.turn != null ||
      _requested != null ||
      (!_reading && widget._preparing?.isCompleted != true);

  // A late commit or main-frame error for a prior chapter must not
  // restart extraction, or fail a turn or a multipart download.
  bool _matchesChapterEvent(Uri? event) {
    if (!mounted) return false;
    final requested = _retained?.turn?.url ?? _requested?.url;
    if (requested == null) return _retained == null;
    if (widget.site != OfficialComicSite.baozi) return true;
    return event != null &&
        (requested.toString() == event.toString() ||
            widget.site.matchesChapter(requested, event));
  }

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
    void unavailable() {
      if (_active(controller, generation) && _extracting == chapter) {
        _failure(chapter, tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
      }
    }

    // Browser timers can be throttled. Bound the complete manifest wait
    // from outside WebView, even if the bridge never returns a value.
    _chapterLimit?.cancel();
    _chapterLimit = Timer(const Duration(seconds: 15), unavailable);
    try {
      final script = site.pageManifestScript;
      var first = true;
      while (_active(controller, generation)) {
        final result = first
            ? await _readAtDocumentReady(controller, script, chapter: true)
            : await controller.evaluateJavascript(source: script);
        first = false;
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
        if (!await _nextPoll(const Duration(milliseconds: 450))) return;
      }
    } catch (_) {
      unavailable();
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
      return target != null &&
              !site.matchesChapter(chapter, target) &&
              site.workId(target) == comic
          ? target
          : null;
    }

    final request = _requested;
    final turn = _retained?.turn;
    if (turn != null) {
      if (!site.matchesChapter(turn.url, chapter) || images.length != total) {
        _discardPage(reason: tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
        return;
      }
    } else if (_choosingDownload || request != null) {
      if (request == null || request.ready.isCompleted) return;
      if (!site.matchesChapter(request.url, chapter)) {
        // A late callback from a preceding navigation must not fulfill this request.
        return;
      }
    } else if (_backgroundWebView &&
        (site.isBrowse(_initial) ||
            (site.catalogIdentity(_initial) != null &&
                !site.matchesChapter(_initial, chapter)))) {
      _failure(_initial, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
      return;
    }
    _stopDeadline();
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
      chapterHttp: _images.client,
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
    final identity = site.catalogIdentity(chapter)!;
    final group =
        turn?.group ??
        widget.readingGroup ??
        _directories.read(site, comic)?.groupFor(identity.episode);
    final index = group is _WebsiteChapters
        ? group.indices[identity.episode] ?? -1
        : group?.indexWhere(
                (entry) =>
                    site.catalogIdentity(Uri.tryParse(entry.id!)) == identity,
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
    // A newly discovered multipart chapter keeps the existing controller
    // exclusively for its download callbacks. No subsequent turn borrows it.
    _detachPage();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (site == OfficialComicSite.baozi &&
        _backgroundWebView &&
        preparing == null &&
        !partial &&
        !multipart &&
        !_choosingDownload &&
        (prepared.previous != null || prepared.next != null) &&
        lifecycle != AppLifecycleState.hidden &&
        lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.detached) {
      _retainPage(controller, chapter, prepared);
    }
    setState(() {
      _reading = true;
      _keepPageList = partial || multipart;
      if (!_keepPageList && _retained == null) _web = null;
      _canBack = false;
    });
    if (preparing != null) {
      if (preparing.isCompleted) {
        document.close();
      } else {
        preparing.complete(prepared);
      }
      return;
    }
    if (_keepPageList) {
      prepared.release = () {
        if (mounted && _keepPageList) {
          setState(() {
            _keepPageList = false;
            _web = null;
          });
        }
      };
    }
    if (turn != null) {
      turn.ready.complete(prepared);
      return;
    }
    try {
      await openWebComicReader<Uri>(
        context,
        first: prepared,
        load: (target, token) => _prepareAdjacent(target, token, group),
        source: source,
        store: widget.store,
        preferences: widget.preferences,
        appPreferences: widget.appPreferences,
        fullscreen: _fullscreen ??= ReaderFullscreenSession(),
      );
    } finally {
      _discardPage();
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
          _directory = _directories.read(site, comic);
          if (_directory != null) {
            _catalog = work;
            _loading = _loadingBrowse = false;
          } else {
            _startDeadline(work);
          }
        });
      }
    }
  }

  Future<WebReaderChapter<Uri>> _turnInPage(
    _BaoziPage held,
    Uri url,
    CancellationToken token,
    List<WebDownloadChapter>? group,
  ) async {
    final ready = Completer<WebReaderChapter<Uri>>();
    held.idle?.cancel();
    held.turn = (url: url, ready: ready, group: group);
    _navigation++;
    _extracting = null;
    _startDeadline(url);
    final remove = token.onCancel(() {
      if (identical(_retained, held)) _discardPage();
    });
    try {
      // Navigation errors and timeouts retire this instance. Retrying must
      // be an explicit reader action, not a second speculative request.
      Future<void>.sync(
        () => held.web.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url))),
      ).catchError((Object _) {
        if (identical(_retained, held)) _discardPage(reason: tr('无法启动后台网页。'));
      });
      return await ready.future;
    } finally {
      remove();
    }
  }

  // CopyManga's lazy list, multipart pages and downloads must keep their
  // own browser. A cancelled or expired Baozi instance also falls back here.
  Future<WebReaderChapter<Uri>> _prepareAdjacent(
    Uri url,
    CancellationToken token,
    List<WebDownloadChapter>? group,
  ) async {
    token.throwIfCancelled();
    if (_retained case final held?) {
      if (_owns(held.web) &&
          !_keepPageList &&
          !_choosingDownload &&
          _requested == null &&
          held.canNavigate(url)) {
        return _turnInPage(held, url, token, group);
      }
      _discardPage();
    }
    final ready = Completer<WebReaderChapter<Uri>>();
    final parent = widget;
    final images = _images;
    final entry = OverlayEntry(
      builder: (_) => Offstage(
        child: OfficialComicReader._nested(
          parent,
          images,
          url: url,
          preparing: ready,
          readingGroup: group,
        ),
      ),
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
    if (catalog == null || _choosingDownload || _refreshingDirectory) return;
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
          _stopDeadline();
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

  InAppWebView _websiteView(int instance) => InAppWebView(
    key: ValueKey(instance),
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
      if (!mounted || instance != _browserInstance || _failed != null) return;
      _web = controller;
      widget.onWebViewCreated?.call(controller);
    },
    shouldOverrideUrlLoading: (_, action) async =>
        !mounted ||
            (action.isForMainFrame &&
                (!widget.site.accepts(action.request.url) ||
                    (_retained != null && _retained!.turn == null)))
        ? NavigationActionPolicy.CANCEL
        : NavigationActionPolicy.ALLOW,
    onCreateWindow: (controller, action) async {
      final url = action.request.url;
      if (mounted &&
          _retained == null &&
          _canLoadChapter &&
          _matchesChapterEvent(url) &&
          _owns(controller) &&
          url != null &&
          widget.site.accepts(url)) {
        await _visit(url);
      }
      return false;
    },
    onLoadStart: (controller, url) {
      if (!_matchesChapterEvent(url)) return;
      if (_retained != null) {
        if (_owns(controller)) {
          _redirectGrace?.cancel();
          _redirectGrace = null;
        }
        return;
      }
      if (mounted &&
          _canLoadChapter &&
          _owns(controller) &&
          widget.site.accepts(url)) {
        if (!_backgroundWebView && _needsBackgroundWebView(url)) {
          // A new link from the original page can use the native search
          // endpoint or a cached directory. Dispatch it like any other link.
          _originalPage = null;
          unawaited(_visit(url!));
          return;
        }
        _stopExtraction();
        _redirectGrace?.cancel();
        _redirectGrace = null;
        _startDeadline(url!);
        _loadPercent.value = 0;
        setState(() {
          _navigation++;
          _extracting = null;
          _loadingBrowse =
              !_refreshingHome &&
              !_refreshingSearch &&
              !_refreshingDirectory &&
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
      if (!mounted ||
          !_canLoadChapter ||
          !_owns(controller) ||
          !_matchesChapterEvent(url)) {
        return;
      }
      if (_retained != null) {
        unawaited(_openPage(controller, url));
        return;
      }
      if (_pendingBrowse &&
          widget.site.accepts(url) &&
          !widget.site.isBrowse(url)) {
        _failure(url, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
        return;
      }
      unawaited(_openPage(controller, url));
      if (_backgroundWebView) {
        if (!_pendingBrowse &&
            _currentChapter == null &&
            widget.site.accepts(url) &&
            widget.site.chapter(url) == null &&
            !widget.site.isBrowse(url)) {
          final nav = _navigation;
          _redirectGrace ??= Timer(const Duration(seconds: 5), () {
            if (_active(controller, nav) &&
                _loading &&
                _currentChapter == null) {
              _failure(url, tr('网站跳转到了其他页面，可以重试或查看原网页。'));
            }
          });
        }
        return;
      }
      final generation = _navigation;
      final back = await controller.canGoBack().catchError((Object _) => false);
      if (_active(controller, generation) && widget.site.chapter(url) == null) {
        _stopDeadline();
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
    onReceivedHttpError: (controller, request, response) {
      if (!_matchesChapterEvent(request.url)) return;
      if (mounted &&
          _canLoadChapter &&
          _owns(controller) &&
          request.isForMainFrame == true) {
        // A homepage may briefly return a browser verification
        // document before normal navigation publishes the cards.
        if (_pendingBrowse &&
            widget.site.isBrowse(request.url) &&
            !const {404, 410, 500, 502, 504}.contains(response.statusCode)) {
          unawaited(_openPage(controller, request.url));
          return;
        }
        // Baozi's public chapter link can show a temporary status
        // document and then navigate itself to the chapter. Give
        // that navigation time before completing a download in error.
        final message = trf('网站返回 HTTP {statusCode}。', {
          'statusCode': response.statusCode,
        });
        if (widget.site == OfficialComicSite.baozi &&
            response.statusCode == 403 &&
            (request.url.path == '/user/page_direct' ||
                widget.site.chapter(request.url) != null)) {
          final generation = _navigation;
          _redirectGrace?.cancel();
          _redirectGrace = Timer(const Duration(seconds: 12), () async {
            if (!_active(controller, generation) ||
                _requested?.ready.isCompleted == true) {
              return;
            }
            final current = await controller.getUrl().catchError(
              (Object _) => null,
            );
            if (_active(controller, generation) &&
                current?.toString() == request.url.toString()) {
              _failure(request.url, message);
            }
          });
          return;
        }
        _failure(request.url, message);
      }
    },
    onReceivedError: (controller, request, error) {
      if (!_matchesChapterEvent(request.url)) return;
      if (mounted &&
          _canLoadChapter &&
          _owns(controller) &&
          request.isForMainFrame == true &&
          error.type != WebResourceErrorType.CANCELLED) {
        _failure(request.url, error.description);
      }
    },
  );

  Widget _backgroundView(BuildContext context) {
    final instance = _browserInstance;
    return _BackgroundWebsiteView(
      key: ValueKey(instance),
      configuration: _websiteView(instance).platform.params,
      size: MediaQuery.sizeOf(context),
      onError: () {
        if (instance == _browserInstance && _waitingForBrowser) {
          _failure(_initial, tr('无法启动后台网页。'));
        }
      },
    );
  }

  Future<void> _resumeEntry(WebHistoryEntry entry) {
    final target = widget.site.historyChapter(
      entry.comic,
      entry.episode,
      entry.chapterUrl,
    );
    return _openFromHome(
      target ?? widget.site.work(entry.comic),
      resume: target != null,
    );
  }

  Future<void> _showHistory() async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await showWebReadingHistory(
      context,
      store: widget.store,
      source: widget.site.sourceKey,
      sourceNames: {widget.site.sourceKey: widget.site.title},
      resume: (_, entry) => _resumeEntry(entry),
    );
    if (mounted && _home == null) setState(() {});
  }

  Widget _failurePage() {
    final failedWork = widget.site.catalogIdentity(_failed)?.comic;
    final target = _loadingBrowse && !widget.site.isBrowse(_failed)
        ? _initial
        : _failed ?? _initial;
    return CNEmptyState(
      title: _runtimeError == null
          ? trf('无法打开{title}', {'title': widget.site.title})
          : tr('无法启动网站阅读器'),
      description:
          _runtimeError ??
          '${_failed?.host ?? widget.site.homeHost}\n$_message',
      primaryAction: FilledButton(
        onPressed: () => _visit(target),
        child: Text(tr('重试')),
      ),
      secondaryAction: _loadingBrowse && _runtimeError == null
          ? TextButton(
              onPressed: () {
                final url = _failed ?? _initial;
                _originalPage = url;
                _web = null;
                _visit(url);
              },
              child: Text(tr('查看原网页')),
            )
          : failedWork == null
          ? null
          : TextButton(
              onPressed: () {
                if (widget.returnToDirectory && widget.readingGroup != null) {
                  Navigator.of(context).pop();
                } else {
                  _visit(widget.site.work(failedWork));
                }
              },
              child: Text(tr('返回作品目录')),
            ),
    );
  }

  Widget _statusPage(BuildContext context) {
    final recent = _backgroundWebView && widget.site.isHome(_initial)
        ? widget.store.continueReading([widget.site.sourceKey])
        : const <WebHistoryEntry>[];
    return Material(
      color: CNPalette.of(context).canvas,
      child: Center(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(CNSpace.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_message != null)
                  _failurePage()
                else
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                      const SizedBox(height: CNSpace.sm),
                      Text(_loadingBrowse ? tr('正在读取网站内容…') : tr('正在打开章节…')),
                    ],
                  ),
                if (recent.isNotEmpty) ...[
                  const SizedBox(height: CNSpace.lg),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      tr('最近阅读'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  for (final entry in recent)
                    WebComicMediaRow(
                      title: entry.title,
                      subtitle: entry.chapter,
                      leading: const Icon(
                        CupertinoIcons.bookmark_fill,
                        size: 18,
                      ),
                      progress: trf('第 {page} 页', {'page': entry.page + 1}),
                      onTap: () => _resumeEntry(entry),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget._preparing != null) {
      if ((_reading && !_keepPageList) ||
          (Platform.isWindows && _environment == null)) {
        return const SizedBox.shrink();
      }
      return _backgroundView(context);
    }
    final searchable =
        _backgroundWebView &&
        _directory == null &&
        (widget.site.isHome(_initial) || widget.site.isSearch(_initial));
    final contents =
        _home ??
        (searchable ? _HomeContents.pending(widget.site, _initial) : null);
    final status =
        _home == null &&
            _directory == null &&
            (_message != null ||
                _currentChapter != null ||
                _loadingBrowse ||
                _backgroundWebView ||
                widget.returnToDirectory)
        ? _statusPage(context)
        : null;
    return Scaffold(
      backgroundColor: CNPalette.of(context).canvas,
      appBar: webComicBar(context, widget.site.title, [
        if (widget.site.isHome(_initial) || searchable)
          IconButton(
            tooltip: tr('阅读历史'),
            icon: const Icon(CupertinoIcons.clock),
            onPressed: _showHistory,
          ),
        if (_directory != null && _catalog != null)
          IconButton(
            tooltip: tr('刷新目录'),
            onPressed: _refreshingDirectory || _choosingDownload
                ? null
                : () => _visit(_catalog!, refreshDirectory: true),
            icon: const Icon(CupertinoIcons.arrow_clockwise),
          ),
        if (widget.store.importDownload != null &&
            (_directory != null || (_originalPage != null && _catalog != null)))
          IconButton(
            tooltip: tr('下载章节或整卷'),
            icon: const Icon(CupertinoIcons.arrow_down_circle),
            onPressed: _choosingDownload || _refreshingDirectory
                ? null
                : _downloadCatalog,
          ),
        if (_home == null && _directory == null && !_loadingBrowse)
          IconButton(
            tooltip: tr('网站上一页'),
            onPressed: _canBack ? () => _web?.goBack() : null,
            icon: const Icon(CupertinoIcons.chevron_left),
          ),
        if (searchable && widget.site.isHome(_initial))
          IconButton(
            tooltip: tr('刷新首页'),
            icon: const Icon(CupertinoIcons.arrow_clockwise),
            onPressed: _loading ? null : () => _visit(widget.site.home),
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
            if (_message != null &&
                (_directory != null || widget.site.isSearch(_home?.page)))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: CNSpace.md),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _message!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _visit(
                        _directory == null ? _failed ?? _initial : _initial,
                        refreshDirectory: _directory != null,
                      ),
                      icon: const Icon(
                        CupertinoIcons.arrow_clockwise,
                        size: 15,
                      ),
                      label: Text(tr('重试')),
                    ),
                  ],
                ),
              ),
            if (_showLoadProgress)
              ValueListenableBuilder<int>(
                valueListenable: _loadPercent,
                builder: (_, percent, _) => LinearProgressIndicator(
                  value: _nativeSearch || percent <= 0 || percent >= 100
                      ? null
                      : percent / 100,
                ),
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (!_nativeSearch &&
                      _message == null &&
                      (_directory == null || _refreshingDirectory) &&
                      (_refreshingHome ||
                          _refreshingSearch ||
                          _home == null ||
                          _home!.controls.isNotEmpty) &&
                      (!_reading || _keepPageList || _retained != null) &&
                      (!Platform.isWindows || _environment != null))
                    if (_backgroundWebView)
                      _backgroundView(context)
                    else
                      _websiteView(_browserInstance),
                  if (contents != null)
                    _OfficialHome(
                      key: ValueKey((
                        widget.site,
                        widget.site.isSearch(_initial),
                      )),
                      content: contents,
                      status: status,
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
                  if (contents == null && status != null) status,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
