import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum OfficialComicSite {
  copyMangaCn('拷贝漫画（国内）', 'www.copy4000.com', {
    'www.copy4000.com',
    'copy4000.com',
  }),
  copyManga('拷贝漫画（海外）', 'www.mangacopy.com', {
    'www.mangacopy.com',
    'mangacopy.com',
    'www.copy20.com',
    'copy20.com',
    'www.2026copy.com',
    '2026copy.com',
  }),
  baozi('包子漫画', 'www.baozimh.com', {
    'www.baozimh.com',
    'www.twmanga.com',
    'www.twbzmg.com',
  });

  const OfficialComicSite(this._title, this.homeHost, this.hosts);
  final String _title, homeHost;
  String get title => tr(_title);
  final Set<String> hosts;
  bool get isCopyManga => this == copyManga || this == copyMangaCn;

  static OfficialComicSite? forSource(String key) => switch (key) {
    'copy_manga' => copyManga,
    'copy_manga_cn' => copyMangaCn,
    'baozi' => baozi,
    _ => null,
  };

  Uri work(String id) =>
      Uri(scheme: 'https', host: homeHost, pathSegments: ['comic', id]);

  Uri get home => Uri.https(homeHost, '/');

  bool isHome(Uri? uri) =>
      accepts(uri) && (uri!.path.isEmpty || uri.path == '/');

  bool isSearch(Uri? uri) =>
      accepts(uri) && (uri!.path == '/search' || uri.path == '/search/');

  bool isBrowse(Uri? uri) =>
      isHome(uri) || isSearch(uri) || workPage(uri) != null;

  static final _japaneseCategory = RegExp(
    r'^(?:(?:地[區区]|原[產产]地|分[類类])\s*[:：]\s*|推薦|推荐|熱門|热门)?(?:日漫|日本(?:漫[畫画])?)$', // l10n-ignore
  );
  static bool isJapaneseCategory(String label) =>
      _japaneseCategory.hasMatch(label.trim());

  bool acceptsCover(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.port != 443) {
      return false;
    }
    final domains = isCopyManga
        ? ['mangafunb.fun']
        : ['baozimh.com', 'bzcdn.net', 'twmanga.com'];
    return domains.any(
      (domain) => uri.host == domain || uri.host.endsWith('.$domain'),
    );
  }

  bool accepts(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      hosts.contains(uri.host) &&
      uri.userInfo.isEmpty &&
      uri.port == 443;

  String workId(Uri chapter) => chapter.pathSegments[isCopyManga ? 1 : 2];

  Uri? workPage(Uri? url) =>
      accepts(url) && RegExp(r'^/comic/[^/]+/?$').hasMatch(url!.path)
      ? work(url.pathSegments[1])
      : null;

  // Baozi's search cards use the short slug. Its directory may append a
  // six-character disambiguator. Keep the final ID for the chapter checks,
  // history and downloads, and never generalize this to arbitrary prefixes.
  bool matchesWork(Uri requested, Uri actual) {
    final from = workPage(requested), to = workPage(actual);
    if (from == null || to == null) return false;
    if (from == to) return true;
    if (this != baozi) return false;
    final slug = from.pathSegments[1], canonical = to.pathSegments[1];
    return !_suffix.hasMatch(slug) &&
        canonical.startsWith(slug) &&
        _suffix.matchAsPrefix(canonical, slug.length) != null;
  }

  static final _suffix = RegExp(r'_[a-z0-9]{6}$');

  String get sourceKey => 'website:$name';

  Uri? historyChapter(String comic, String episode, Uri? saved) {
    final verified = chapter(saved);
    if (verified != null &&
        workId(verified) == comic &&
        verified.pathSegments.where((s) => s.isNotEmpty).last == episode) {
      return verified;
    }
    // Older progress rows predate storage of the full chapter URL.
    return chapter(
      Uri(
        scheme: 'https',
        host: homeHost,
        pathSegments: [
          'comic',
          if (this == baozi) 'chapter',
          comic,
          if (isCopyManga) 'chapter',
          episode,
        ],
      ),
    );
  }

  String catalogEpisode(String episode) => this == baozi
      ? episode.split('.').first.split('_').take(2).join('_')
      : episode;

  // A directory redirect and all HTML parts of one Baozi chapter share a key.
  ({String comic, String episode})? catalogIdentity(Uri? url) {
    if (url == null || !accepts(url)) return null;
    final direct = chapter(url);
    if (direct != null) {
      final episode = direct.pathSegments.lastWhere((s) => s.isNotEmpty);
      return (comic: workId(direct), episode: catalogEpisode(episode));
    }
    if (this != baozi || url.path != '/user/page_direct') return null;
    final q = url.queryParameters;
    final comic = q['comic_id'];
    final section = q['section_slot'], chapterSlot = q['chapter_slot'];
    if (comic == null ||
        section == null ||
        chapterSlot == null ||
        !_slot.hasMatch(section) ||
        !_slot.hasMatch(chapterSlot)) {
      return null;
    }
    return (comic: comic, episode: '${section}_$chapterSlot');
  }

  static final _slot = RegExp(r'^\d+$');

  // Catalog identity groups all HTML parts. A request must also resolve
  // to the right part before it can replace or extend a reader document.
  bool matchesChapter(Uri requested, Uri actual) {
    final page = chapter(actual);
    final key = catalogIdentity(requested);
    if (page == null || key == null || catalogIdentity(page) != key) {
      return false;
    }
    if (isCopyManga) return true;
    final expected =
        chapter(requested)?.pathSegments.last ?? '${key.episode}.html';
    return page.pathSegments.last == expected;
  }

  bool isPageImage(String address) {
    final uri = Uri.tryParse(address);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        address.length > 8192) {
      return false;
    }
    final cdn = isCopyManga ? 'mangafunb.fun' : 'bzcdn.net';
    return (uri.host == cdn || uri.host.endsWith('.$cdn')) &&
        !uri.path.startsWith('/static/');
  }

  Uri? chapter(Uri? uri) {
    if (uri == null || !accepts(uri)) return null;
    final isChapter = switch (this) {
      copyManga || copyMangaCn => RegExp(
        r'^/comic/[^/]+/chapter/[a-zA-Z0-9-]+/?$',
      ).hasMatch(uri.path),
      baozi => RegExp(
        r'^/comic/chapter/[^/]+/\d+_\d+(?:_\d+)?\.html$',
      ).hasMatch(uri.path),
    };
    if (!isChapter) return null;
    final page = RegExp(r'^p=\d+$').hasMatch(uri.fragment)
        ? uri.fragment
        : null;
    return Uri(scheme: 'https', host: uri.host, path: uri.path, fragment: page);
  }
}
