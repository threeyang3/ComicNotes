import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import 'official_comic_reader.dart';
import 'official_comic_site.dart';
import 'venera_session.dart';
import 'web_comic_http.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'web_source_browser.dart';
import 'web_source_catalog.dart';

export 'official_comic_reader.dart'
    show OfficialComicReader, OfficialWebViewPolicy;
export 'official_comic_site.dart' show OfficialComicSite;
export 'web_source_catalog.dart'
    show comicEssayAsset, mangaDexSourceUrl, twi4Asset;

class WebComicScreen extends StatefulWidget {
  const WebComicScreen({
    super.key,
    required this.store,
    required this.preferences,
    required this.appPreferences,
  });
  final WebComicStore store;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  @override
  State<WebComicScreen> createState() => _WebComicScreenState();
}

class _WebComicScreenState extends State<WebComicScreen> {
  bool _busy = false;
  String? _error;
  final _downloads = WebComicHttp();
  VeneraSession? _active;
  @override
  void dispose() {
    _active?.close();
    _downloads.close();
    super.dispose();
  }

  Future<void> _openLink() async {
    Uri? address;
    final selected = await showDialog<Uri>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => CNDialog(
          title: const Text('打开作品链接'),
          content: TextField(
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '拷贝漫画或包子漫画的网址'),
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
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: address == null
                  ? null
                  : () => Navigator.pop(context, address),
              child: const Text('打开'),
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

  Future<void> _openSite(OfficialComicSite site, {Uri? start}) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OfficialComicReader(
          site: site,
          store: widget.store,
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          start: start,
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
    VeneraSession? session;
    try {
      late String script;
      if (choice == 'file') {
        final file = await openFile(
          acceptedTypeGroups: [
            const XTypeGroup(
              label: 'Venera 书源',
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
          throw const FormatException('书源脚本超过 1 MiB。');
        }
        script = await file.readAsString();
      } else {
        script = await downloadSourceScript(_downloads, choice);
      }
      if (!mounted) return;
      session = await VeneraSession.open(script);
      final meta = session.metadata;
      if (!mounted) return;
      if (widget.store.sources.any((r) => r['id'] == meta['key'])) {
        final replace = await cnConfirm(
          context,
          title: '更新同名书源？',
          message: '将替换「${meta['name']}」的脚本并保留阅读记录。',
          confirm: '替换',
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

  Future<void> _open(String id, {required bool installed}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    VeneraSession? session;
    try {
      final preset = BuiltInWebSource.forId(id);
      final script = installed
          ? widget.store.script(id)
          : await preset!.loadScript(_downloads);
      if (!mounted) return;
      session = await VeneraSession.open(script);
      if (!mounted) return;
      _active = session;
      await session.call('settings', [widget.store.settings(id)]);
      await session.call('init');
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (!installed && preset!.needsDownload) {
        widget.store.save(session.metadata, script);
      }
      final active = session;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => WebSourceBrowser(
            session: active,
            browseCatalog: preset?.browseCatalog ?? false,
            store: widget.store,
            preferences: widget.preferences,
            appPreferences: widget.appPreferences,
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    } finally {
      if (identical(_active, session)) _active = null;
      session?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(String id, String title, {required bool builtIn}) async {
    final confirmed = await cnConfirm(
      context,
      title: builtIn ? '移除本地脚本？' : '移除书源？',
      message: builtIn ? '下次打开将使用漫笺提供的书源，阅读进度会保留在本机。' : '「$title」的阅读进度会保留在本机。',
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
      appBar: webComicBar(context, '在线漫画', [
        IconButton(
          tooltip: '打开作品链接',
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
          label: const Text('导入书源'),
        ),
      ]),
      body: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          children: [
            if (_busy)
              const LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: '正在加载书源',
              ),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
            Expanded(
              child: ListView.separated(
                itemCount: OfficialComicSite.values.length + sources.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  if (i < OfficialComicSite.values.length) {
                    final site = OfficialComicSite.values[i];
                    final last = widget.store
                        .recent(site.sourceKey)
                        .firstOrNull;
                    return _sourceTile(
                      title: site.title,
                      subtitle: last == null
                          ? '选章后在漫笺阅读'
                          : '${last['title']} · ${last['chapter']} · 第 ${last['page'] + 1} 页',
                      open: () => _openSite(site, start: site.home),
                      action: last == null
                          ? null
                          : IconButton(
                              tooltip: '继续阅读',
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
                    subtitle: preset?.description ?? '版本 ${source!['version']}',
                    open: () => _open(id, installed: source != null),
                    action: source == null
                        ? null
                        : IconButton(
                            tooltip: preset == null ? '移除书源' : '移除本地脚本',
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
    title: const Text('导入 Venera 书源'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('书源脚本会在本机运行并访问网站。请选择信任的 .js 文件或填写 HTTPS 脚本地址。'),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '脚本地址'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'file'),
              child: const Text('选择本地文件…'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: Uri.tryParse(_url.text.trim())?.scheme == 'https'
            ? () => Navigator.pop(context, _url.text.trim())
            : null,
        child: const Text('导入'),
      ),
    ],
  );
}
