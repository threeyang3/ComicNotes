import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../features/accounts/account_sheet.dart';
import '../features/documents/document_capabilities.dart';
import '../features/notes/note_attachments.dart';
import '../features/offline/download_queue_panel.dart';
import '../features/offline/offline_actions.dart';
import '../features/reader/reader_launcher.dart';
import '../features/reader/reader_preferences_store.dart';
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
      attachments: NoteAttachments(
        p.join(p.dirname(deps.documentsDirectory), 'note-attachments'),
      ),
      openDocument: deps.preparations.open,
      openVolumeDocument: (id, token) =>
          deps.preparations.open(id, cancellation: token),
    ).open(
      context,
      entry.document.id,
      onLoading: (loading) {
        if (mounted) setState(() => _opening = loading);
      },
    );
    if (mounted) setState(() {});
  }

  bool _canUse(LibraryEntry entry) {
    final reason = _capabilities.unavailableReason(entry.document.format);
    if (reason == null) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(reason)),
    );
    return false;
  }

  Future<void> _downloads(LibraryEntry entry) async {
    if (!_canUse(entry)) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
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
    final entries = deps.catalog.browseEntries;
    if (entries.isEmpty) {
      return CNEmptyState(
        title: '书库还没有漫画',
        description: '连接网盘后，可以浏览目录并把漫画加入书库。',
        primaryAction: FilledButton(
          onPressed: () => setState(() => _tab = 1),
          child: const Text('浏览网盘'),
        ),
      );
    }
    return ListView.builder(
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
          subtitle: Text(
            unavailable ??
                (progress == null
                    ? entry.series.title
                    : '${entry.series.title} · 上次读到第 ${progress.pageIndex + 1} 页'),
          ),
          onTap: _opening || unavailable != null ? null : () => _read(entry),
          trailing: IconButton(
            tooltip: unavailable ?? '管理本机下载',
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: unavailable == null ? () => _downloads(entry) : null,
          ),
        );
      },
    );
  }
}
