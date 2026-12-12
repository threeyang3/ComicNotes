import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import 'official_comic_reader.dart';
import 'official_comic_site.dart';
import 'imported_web_source.dart';
import 'web_comic_http.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'web_source_browser.dart';
import 'web_favorites.dart';
import 'web_offline_library.dart';
import 'web_reading_history.dart';
import 'web_source_catalog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'official_comic_reader.dart'
    show OfficialComicReader, OfficialWebViewPolicy;
export 'official_comic_site.dart' show OfficialComicSite;

class WebComicScreen extends StatefulWidget {
  const WebComicScreen({
    super.key,
    required this.store,
    required this.preferences,
    required this.appPreferences,
    this.favoritesOnly = false,
    this.offline,
  });
  final WebComicStore store;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  final bool favoritesOnly;
  final WebOfflineLibrary? offline;
  @override
  State<WebComicScreen> createState() => _WebComicScreenState();
}

class _WebComicScreenState extends State<WebComicScreen> {
  bool _busy = false;
  String? _error;
  final _downloads = WebComicHttp();
  @override
  void dispose() {
    _downloads.close();
    super.dispose();
  }

  Future<void> _openLink() async {
    Uri? address;
    final selected = await showDialog<Uri>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => CNDialog(
          title: Text(tr('打开作品链接')),
          content: TextField(
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: tr('拷贝漫画或包子漫画的网址')),
            onChanged: (value) => update(() {
              final uri = Uri.tryParse(value.trim());
              address =
                  OfficialComicSite.values.any((site) => site.accepts(uri))
                  ? uri
                  : null;
            }),
            onSubmitted: (_) {
              if (address != null) Navigator.pop(context, address);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: address == null
                  ? null
                  : () => Navigator.pop(context, address),
              child: Text(tr('打开')),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final site = OfficialComicSite.values.firstWhere(
      (s) => s.accepts(selected),
    );
    await _openSite(site, start: selected);
  }

  Future<void> _openSite(
    OfficialComicSite site, {
    Uri? start,
    BuildContext? from,
  }) async {
    await Navigator.push(
      from ?? context,
      webComicEntryRoute<void>(
        (_) => OfficialComicReader(
          site: site,
          store: widget.store,
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          start: start,
          returnToDirectory: from != null && site.chapter(start) != null,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _import() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (_) => const _SourceImportDialog(),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    ImportedWebSource? session;
    try {
      late String script;
      if (choice == 'file') {
        final file = await openFile(
          acceptedTypeGroups: [
            XTypeGroup(
              label: tr('JavaScript 书源'),
              extensions: ['js'],
              uniformTypeIdentifiers: [
                'com.netscape.javascript-source',
                'public.javascript',
              ],
              mimeTypes: ['application/javascript', 'text/javascript'],
            ),
          ],
        );
        if (file == null) return;
        if (await file.length() > maxSourceScriptBytes) {
          throw FormatException(tr('书源脚本超过 1 MiB。'));
        }
        script = await file.readAsString();
      } else {
        script = await downloadSourceScript(_downloads, choice);
      }
      if (!mounted) return;
      if (replacementForScript(sourceScriptDigest(script)) != null) {
        throw FormatException(tr('MangaDex 已内置，请直接从在线漫画打开。'));
      }
      session = await ImportedWebSource.open(script);
      final meta = session.metadata;
      if (!mounted) return;
      final preset = BuiltInWebSource.forId(meta['key'] as String);
      final previous = widget.store.sources
          .where((r) => r['id'] == meta['key'])
          .firstOrNull;
      if (preset != null || previous != null) {
        final replace = await cnConfirm(
          context,
          title: preset != null ? tr('使用本地脚本替代内置书源？') : tr('更新同名书源？'),
          message: preset != null
              ? trf('导入后将优先使用「{script}」访问「{source}」。移除脚本可恢复内置书源，阅读记录会保留。', {
                  'script': meta['name'],
                  'source': preset.title,
                })
              : trf('将替换「{metaName}」的脚本并保留阅读记录。', {
                  'metaName': previous!['name'],
                }),
          confirm: tr('替换'),
        );
        if (!mounted || !replace) return;
      }
      widget.store.save(meta, script);
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    } finally {
      session?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(
    String id, {
    required bool installed,
    BuildContext? from,
    required String title,
    WebHistoryEntry? resume,
    WebFavorite? favorite,
  }) async {
    final preset = BuiltInWebSource.forId(id);
    await Navigator.push(
      from ?? context,
      webComicEntryRoute<void>(
        (_) => WebSourceEntry(
          title: title,
          openSession: () => openWebSource(
            id,
            script: installed ? widget.store.script(id) : null,
          ),
          browseCatalog: preset?.browseCatalog == true,
          store: widget.store,
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          resume: resume,
          favorite: favorite,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Map<String, String> get _sourceNames => {
    for (final preset in BuiltInWebSource.values) preset.id: preset.title,
    for (final row in widget.store.sources)
      row['id'] as String: row['name'] as String,
    for (final site in OfficialComicSite.values) site.sourceKey: site.title,
  };

  Future<void> _openWork(
    BuildContext from,
    String source, {
    WebFavorite? favorite,
    WebHistoryEntry? resume,
  }) {
    final site = OfficialComicSite.values
        .where((s) => s.sourceKey == source)
        .firstOrNull;
    if (site != null) {
      final comic = resume?.comic ?? favorite!.comic;
      final saved = favorite?.workUrl;
      final directory = site.workPage(saved) == site.work(comic)
          ? saved
          : site.work(comic);
      return _openSite(
        site,
        from: from,
        start:
            (resume == null
                ? null
                : site.historyChapter(
                    comic,
                    resume.episode,
                    resume.chapterUrl,
                  )) ??
            directory,
      );
    }
    final installed = widget.store.sources
        .where((r) => r['id'] == source)
        .firstOrNull;
    final preset = BuiltInWebSource.forId(source);
    if (installed == null && preset == null) {
      cnShowNotice(from, CNNotice(title: tr('该漫画源已被移除，请重新导入后再打开。')));
      return Future.value();
    }
    return _open(
      source,
      from: from,
      installed: installed != null,
      title: installed?['name'] as String? ?? preset!.title,
      resume: resume,
      favorite: favorite,
    );
  }

  Future<void> _resume(BuildContext from, WebHistoryEntry entry) =>
      _openWork(from, entry.source, resume: entry);

  Future<void> _history() async {
    await showWebReadingHistory(
      context,
      store: widget.store,
      sourceNames: _sourceNames,
      resume: _resume,
    );
    if (mounted) setState(() {});
  }

  Widget _favorites() => WebFavoritesScreen(
    offline: widget.offline,
    store: widget.store,
    sourceNames: _sourceNames,
    resume: _resume,
    open: (from, work) => _openWork(from, work.source, favorite: work),
  );

  Future<void> _remove(String id, String title, {required bool builtIn}) async {
    final confirmed = await cnConfirm(
      context,
      title: builtIn ? tr('移除本地脚本？') : tr('移除书源？'),
      message: builtIn
          ? tr('下次打开将使用漫笺提供的书源，阅读进度会保留在本机。')
          : trf('「{title}」的阅读进度会保留在本机。', {'title': title}),
      confirm: '移除',
      destructive: true,
    );
    if (confirmed && mounted) setState(() => widget.store.remove(id));
  }

  Widget _sourceTile({
    required String title,
    required String subtitle,
    required VoidCallback open,
    Widget? action,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
    leading: const SizedBox(
      width: 52,
      child: Icon(CupertinoIcons.globe, size: 22),
    ),
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    onTap: _busy ? null : open,
    trailing: action ?? const Icon(CupertinoIcons.chevron_right, size: 15),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.favoritesOnly) return _favorites();
    final installed = {
      for (final row in widget.store.sources) row['id'] as String: row,
    };
    final sources = {
      ...BuiltInWebSource.values.map((s) => s.id),
      ...installed.keys,
    }.toList();
    final compact =
        CNCompactWindowToolbar.usesCompactLayout(context) &&
        Navigator.canPop(context);
    return Scaffold(
      backgroundColor: CNPalette.of(context).canvas,
      appBar: webComicBar(context, '在线漫画', [
        IconButton(
          tooltip: tr('阅读历史'),
          onPressed: _busy ? null : _history,
          icon: const Icon(CupertinoIcons.clock),
        ),
        IconButton(
          tooltip: tr('打开作品链接'),
          onPressed: _busy ? null : _openLink,
          icon: const Icon(CupertinoIcons.link),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _import,
          style: compact
              ? TextButton.styleFrom(
                  foregroundColor: CNPalette.of(context).textPrimary,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          icon: Icon(CupertinoIcons.plus, size: compact ? 14 : 18),
          label: Text(tr('导入书源')),
        ),
      ]),
      body: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          children: [
            if (_busy)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: tr('正在加载书源'),
              ),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
            Expanded(
              child: ListView.separated(
                itemCount: 1 + OfficialComicSite.values.length + sources.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return ListTile(
                      leading: const SizedBox(
                        width: 52,
                        child: Icon(CupertinoIcons.star),
                      ),
                      title: Text(tr('在线收藏')),
                      trailing: const Icon(
                        CupertinoIcons.chevron_right,
                        size: 15,
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      onTap: _busy
                          ? null
                          : () => Navigator.push(
                              context,
                              webComicEntryRoute<void>((_) => _favorites()),
                            ),
                    );
                  }
                  final i = index - 1;
                  if (i < OfficialComicSite.values.length) {
                    final site = OfficialComicSite.values[i];
                    final last = widget.store
                        .recent(site.sourceKey)
                        .firstOrNull;
                    return _sourceTile(
                      title: site.title,
                      subtitle: last == null
                          ? tr('选章后在漫笺阅读')
                          : trf('{title} · {chapter} · 第 {page} 页', {
                              'title': last['title'],
                              'chapter': last['chapter'],
                              'page': last['page'] + 1,
                            }),
                      open: () => _openSite(site, start: site.home),
                      action: last == null
                          ? null
                          : IconButton(
                              tooltip: tr('继续阅读'),
                              icon: const Icon(CupertinoIcons.book, size: 18),
                              onPressed: _busy ? null : () => _openSite(site),
                            ),
                    );
                  }
                  final id = sources[i - OfficialComicSite.values.length];
                  final source = installed[id];
                  final preset = BuiltInWebSource.forId(id);
                  final title = source?['name'] as String? ?? preset!.title;
                  return _sourceTile(
                    title: title,
                    subtitle: source == null
                        ? preset!.description
                        : preset == null
                        ? trf('版本 {version}', {'version': source['version']})
                        : trf('已保存「{source}」的本地脚本', {'source': preset.title}),
                    open: () =>
                        _open(id, title: title, installed: source != null),
                    action: source == null
                        ? null
                        : IconButton(
                            tooltip: preset == null ? tr('移除书源') : tr('移除本地脚本'),
                            icon: const Icon(
                              CupertinoIcons.minus_circle,
                              size: 18,
                            ),
                            onPressed: _busy
                                ? null
                                : () => _remove(
                                    id,
                                    title,
                                    builtIn: preset != null,
                                  ),
                          ),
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

class _SourceImportDialog extends StatefulWidget {
  const _SourceImportDialog();
  @override
  State<_SourceImportDialog> createState() => _SourceImportDialogState();
}

class _SourceImportDialogState extends State<_SourceImportDialog> {
  final _url = TextEditingController();
  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(tr('导入 JavaScript 书源')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('书源脚本会在本机运行并访问网站。请选择信任的 .js 文件或填写 HTTPS 脚本地址。')),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('脚本地址')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'file'),
              child: Text(tr('选择本地文件…')),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(
        onPressed: parseWebSourceUri(_url.text.trim()) != null
            ? () => Navigator.pop(context, _url.text.trim())
            : null,
        child: Text(tr('导入')),
      ),
    ],
  );
}
