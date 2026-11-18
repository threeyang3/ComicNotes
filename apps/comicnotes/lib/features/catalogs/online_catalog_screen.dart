import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../sources/source_errors.dart';
import 'online_catalog_controller.dart';
import 'online_catalog_dialogs.dart';
import 'online_catalog_service.dart';
import 'online_catalog_versions_dialog.dart';

class CatalogReadRequest {
  const CatalogReadRequest(this.documentId, {this.pageIndex});
  final DocumentId documentId;
  final int? pageIndex;
}

sealed class _CatalogEntryResult {
  const _CatalogEntryResult();
}

final class _CatalogReadResult extends _CatalogEntryResult {
  const _CatalogReadResult(this.request);
  final CatalogReadRequest request;
}

final class _CatalogCollectionResult extends _CatalogEntryResult {
  const _CatalogCollectionResult(this.documentId);
  final DocumentId documentId;
}

/// A secondary source screen. No new top-level library or reader layout.
class OnlineCatalogScreen extends StatefulWidget {
  const OnlineCatalogScreen({
    super.key,
    required this.service,
    required this.onRead,
    this.onDownloads,
    this.onOpenCollection,
  });
  final OnlineCatalogService service;
  final Future<void> Function(CatalogReadRequest) onRead;
  final VoidCallback? onDownloads;

  /// Opens the selected reading version's confirmed collection destination.
  /// This local management action remains available when its source is offline.
  final Future<void> Function(DocumentId)? onOpenCollection;
  @override
  State<OnlineCatalogScreen> createState() => _OnlineCatalogScreenState();
}

class _OnlineCatalogScreenState extends State<OnlineCatalogScreen> {
  late final _model = OnlineCatalogController(widget.service);
  final _search = TextEditingController();
  @override
  void initState() {
    super.initState();
    final first = _model.connections
        .where((c) => widget.service.store.isConnected(c.id))
        .firstOrNull;
    if (first != null) unawaited(_model.select(first));
  }

  @override
  void dispose() {
    _model.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _connect({CatalogConnection? existing}) async {
    final result = await showCatalogConnectionDialog(
      context,
      widget.service,
      existing: existing,
    );
    if (!mounted || result == null) return;
    _search.clear();
    await _model.select(result);
  }

  Future<void> _connectionAction(String action) async {
    final connection = _model.connection;
    if (connection == null) return;
    if (action == 'reconnect') {
      await _connect(existing: connection);
      return;
    }
    if (action == 'rename') {
      final name = TextEditingController(text: connection.name);
      try {
        final result = await showDialog<bool>(
          context: context,
          builder: (context) => CNDialog(
            title: const Text('修改连接名称'),
            content: TextField(
              controller: name,
              autofocus: true,
              maxLength: 120,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('保存'),
              ),
            ],
          ),
        );
        if (result == true && mounted) {
          widget.service.renameConnection(connection, name.text);
          setState(() {});
        }
      } catch (problem) {
        _notice(sourceMessage(problem));
      } finally {
        name.dispose();
      }
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('断开在线书库？'),
        content: const Text('清除此连接的登录和在线会话。收藏、进度、笔记及已完成的离线文件会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('断开连接'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await widget.service.disconnect(connection);
    } catch (problem) {
      _notice(sourceMessage(problem));
    }
    if (mounted) _model.showSaved(OnlineCatalogView.favorites);
  }

  void _notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _showEntry(
    CatalogConnection connection,
    CatalogEntry entry, {
    bool saved = false,
  }) async {
    if (!saved &&
        entry.navigationUri != null &&
        entry.pse == null &&
        entry.acquisitions.isEmpty) {
      _search.clear();
      await _model.navigate(entry.navigationUri!);
      return;
    }
    final result = await showDialog<_CatalogEntryResult>(
      context: context,
      builder: (_) => _CatalogEntryDialog(
        service: widget.service,
        connection: connection,
        initial: entry,
        canOpenCollection: widget.onOpenCollection != null,
        loadDetails: saved
            ? null
            : (entry, token) => _model.details(entry, cancellation: token),
      ),
    );
    if (!mounted) return;
    if (result != null) {
      _model.setReading(true);
      try {
        switch (result) {
          case _CatalogReadResult(:final request):
            await widget.onRead(request);
          case _CatalogCollectionResult(:final documentId):
            final open = widget.onOpenCollection;
            if (open != null &&
                widget.service.store.isInCollection(documentId)) {
              await open(documentId);
            } else {
              _notice('当前阅读版本已不在馆藏中。');
            }
        }
      } finally {
        if (mounted) _model.setReading(false);
      }
    }
    if (mounted) {
      if (_model.view != OnlineCatalogView.browse) {
        _model.showSaved(_model.view);
      } else {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('在线书库'),
      actions: [
        if (widget.onDownloads != null)
          IconButton(
            tooltip: '下载队列',
            onPressed: widget.onDownloads,
            icon: const Icon(Icons.downloading_outlined),
          ),
        TextButton.icon(
          onPressed: () => _connect(),
          icon: const Icon(Icons.add),
          label: const Text('添加连接'),
        ),
      ],
    ),
    body: AnimatedBuilder(
      animation: _model,
      builder: (context, _) {
        final connections = _model.connections;
        final selected = connections
            .where((c) => c.id == _model.connection?.id)
            .firstOrNull;
        final browsing = _model.view == OnlineCatalogView.browse;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<OnlineCatalogView>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: OnlineCatalogView.browse,
                        label: Text('目录'),
                      ),
                      ButtonSegment(
                        value: OnlineCatalogView.favorites,
                        label: Text('外部收藏'),
                      ),
                      ButtonSegment(
                        value: OnlineCatalogView.recent,
                        label: Text('最近阅读'),
                      ),
                    ],
                    selected: {_model.view},
                    onSelectionChanged: (value) {
                      _search.clear();
                      if (value.single != OnlineCatalogView.browse) {
                        _model.showSaved(value.single);
                      } else if (selected != null) {
                        unawaited(_model.select(selected));
                      } else {
                        setState(() => _model.view = OnlineCatalogView.browse);
                      }
                    },
                  ),
                  if (connections.isNotEmpty)
                    SizedBox(
                      width: 240,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('catalog-connection-${selected?.id}'),
                        initialValue: selected?.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '连接',
                          isDense: true,
                        ),
                        items: [
                          for (final connection in connections)
                            DropdownMenuItem(
                              value: connection.id,
                              child: Text(
                                '${connection.name}${widget.service.store.isConnected(connection.id) ? '' : ' · 已断开'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) {
                          if (id != null) {
                            unawaited(
                              _model.select(
                                connections.firstWhere((c) => c.id == id),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  if (selected != null)
                    CNPopupMenuButton<String>(
                      tooltip: '连接设置',
                      icon: const Icon(Icons.more_horiz),
                      onSelected: _connectionAction,
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('修改名称')),
                        PopupMenuItem(
                          value: 'reconnect',
                          child: Text('重新连接原账号'),
                        ),
                        PopupMenuItem(value: 'disconnect', child: Text('断开连接')),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (browsing && selected != null)
                Row(
                  children: [
                    IconButton(
                      tooltip: '返回上一级目录',
                      onPressed: _model.canGoBack && !_model.loading
                          ? _model.back
                          : null,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        onSubmitted: _model.search,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: _model.serverSearchAvailable
                              ? '搜索服务器'
                              : '筛选当前目录',
                          suffixIcon: IconButton(
                            tooltip: _model.serverSearchAvailable
                                ? '搜索服务器'
                                : '筛选当前目录',
                            onPressed: () => _model.search(_search.text),
                            icon: const Icon(Icons.search),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新当前目录',
                      onPressed: _model.loading ? null : _model.refresh,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              if (!browsing)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('仅保留你收藏或读过的条目。下载与收藏都不会自动加入馆藏。'),
                ),
              if (browsing && _model.feed != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    _model.feed!.title,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (_model.loading) const LinearProgressIndicator(minHeight: 2),
              if (_model.error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _model.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: connections.isEmpty && browsing
                    ? _CatalogEmpty(
                        icon: Icons.public,
                        title: '从在线书库开始',
                        message: '添加 OPDS 1.2 连接后，可以浏览目录、按页阅读或按需下载。',
                        action: TextButton(
                          onPressed: () => _connect(),
                          child: const Text('添加第一个连接'),
                        ),
                      )
                    : browsing
                    ? _catalogList()
                    : _savedList(),
              ),
              if ((browsing ? _model.nextUri != null : _model.moreSaved))
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed: _model.loading ? null : _model.loadMore,
                    child: const Text('加载下一页'),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget _catalogList() {
    final entries = _model.entries;
    if (entries.isEmpty && !_model.loading) {
      return const _CatalogEmpty(
        icon: Icons.menu_book,
        title: '暂无条目',
        message: '可切换连接、返回目录或调整筛选。',
      );
    }
    return ListView.separated(
      key: ValueKey(_model.feed?.uri),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final navigation =
            entry.navigationUri != null &&
            entry.pse == null &&
            entry.acquisitions.isEmpty;
        final choices = widget.service.choices(entry);
        return ListTile(
          key: ValueKey('catalog-entry-${entry.id}'),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: 4,
          ),
          leading: navigation
              ? const SizedBox(width: 52, child: Icon(Icons.folder_outlined))
              : CatalogEntryCover(
                  key: ValueKey('${_model.coverGeneration}:${entry.id}'),
                  model: _model,
                  entry: entry,
                ),
          title: Text(
            entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              if (entry.authors.isNotEmpty) entry.authors.join('、'),
              if (!navigation)
                choices.any(
                      (choice) => choice.format == DocumentFormat.remotePages,
                    )
                    ? '按页在线阅读'
                    : choices.isNotEmpty
                    ? '可尝试在线读取 · 支持完整下载'
                    : '查看获取方式',
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showEntry(_model.connection!, entry),
        );
      },
    );
  }

  Widget _savedList() {
    final saved = _model.saved;
    if (saved.isEmpty) {
      return _CatalogEmpty(
        icon: Icons.bookmark_border,
        title: _model.view == OnlineCatalogView.favorites
            ? '还没有外部收藏'
            : '还没有在线阅读记录',
        message: '浏览目录后再按需保留，不需要先补齐元数据。',
      );
    }
    final connections = {
      for (final connection in _model.connections) connection.id: connection,
    };
    return ListView.separated(
      itemCount: saved.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final item = saved[index];
        final connection = connections[item.connectionId];
        return ListTile(
          key: ValueKey('saved-${item.connectionId}-${item.entryId}'),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: 4,
          ),
          leading: _TextCover(title: item.title),
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${connection?.name ?? '原在线书库'} · ${widget.service.store.isConnected(item.connectionId) ? '外部记录' : '连接已断开 · 记录保留'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: connection == null
              ? null
              : () => _showEntry(connection, item.entry, saved: true),
        );
      },
    );
  }
}

class _CatalogEntryDialog extends StatefulWidget {
  const _CatalogEntryDialog({
    required this.service,
    required this.connection,
    required this.initial,
    this.loadDetails,
    this.canOpenCollection = false,
  });
  final OnlineCatalogService service;
  final CatalogConnection connection;
  final CatalogEntry initial;
  final bool canOpenCollection;
  final Future<CatalogEntry> Function(CatalogEntry, CancellationToken)?
  loadDetails;
  @override
  State<_CatalogEntryDialog> createState() => _CatalogEntryDialogState();
}

class _CatalogEntryDialogState extends State<_CatalogEntryDialog> {
  late CatalogEntry _entry = widget.initial;
  final _cancel = CancellationController();
  bool _loading = true, _busy = false, _queued = false;
  bool _contentChanged = false;
  String? _error, _choiceKey;
  DocumentId? _selectedDocumentId;
  OnlineCatalogService get service => widget.service;
  CatalogConnection get connection => widget.connection;
  CatalogSavedEntry? get _saved =>
      service.store.savedEntry(connection.id, _entry.id);
  List<CatalogResource> get _resources =>
      service.store.resourcesForEntry(connection.id, _entry.id);

  CatalogResource? get _selectedResource {
    final id = _selectedDocumentId;
    if (id != null) {
      final resource = service.store.resourceForDocument(id);
      if (resource?.connectionId == connection.id &&
          resource?.entryId == _entry.id) {
        return resource;
      }
    }
    final key = _choiceKey;
    return key == null
        ? _resources.firstOrNull
        : service.store.resourceFor(connection.id, _entry.id, key);
  }

  bool _isCurrentResource(CatalogResource resource) =>
      service.store
          .resourceFor(connection.id, _entry.id, resource.resourceKey)
          ?.documentId ==
      resource.documentId;

  @override
  void initState() {
    super.initState();
    _selectedDocumentId =
        _saved?.lastReadDocumentId ?? _resources.firstOrNull?.documentId;
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final load = widget.loadDetails;
      final retained = _selectedResource;
      CatalogEntry loaded;
      if (load != null) {
        loaded = await load(_entry, _cancel.token);
      } else if (retained != null &&
          (service.hasOfflineCopy(retained.documentId) ||
              !_isCurrentResource(retained))) {
        // The verified local copy must remain immediately usable when the
        // server or network is unavailable. Refreshing metadata is optional.
        loaded = _entry;
      } else if (service.store.isConnected(connection.id)) {
        loaded = await service.refreshAccessEntry(
          connection,
          _entry.id,
          cancellation: _cancel.token,
        );
      } else {
        loaded = _entry;
      }
      if (mounted) setState(() => _entry = loaded);
    } catch (problem) {
      if (mounted) setState(() => _error = sourceMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  CatalogReadChoice? get _choice {
    final choices = service.choices(_entry);
    final fixedKey = _choiceKey ?? _selectedResource?.resourceKey;
    if (fixedKey != null) {
      return choices
          .where((choice) => choice.resourceKey == fixedKey)
          .firstOrNull;
    }
    return choices.firstOrNull;
  }

  Future<void> _refreshDetails() => _action(() async {
    final load = widget.loadDetails;
    final entry = load == null
        ? await service.refreshAccessEntry(
            connection,
            _entry.id,
            cancellation: _cancel.token,
          )
        : await load(_entry, _cancel.token);
    if (mounted) setState(() => _entry = entry);
  });

  Future<CatalogResource> _prepare({bool newVersion = false}) async {
    final choice = _choice;
    final existing = _selectedResource;
    if (!newVersion &&
        existing != null &&
        (choice == null ||
            service.hasOfflineCopy(existing.documentId) ||
            !_isCurrentResource(existing))) {
      return existing;
    }
    if (choice == null) {
      throw const CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: '没有可用的按页或完整漫画文件入口。购买、借阅、样章与文字 EPUB 不会自动转换为完整漫画。',
      );
    }
    return service.prepare(connection, _entry, choice, newVersion: newVersion);
  }

  Future<void> _action(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _contentChanged = false;
    });
    try {
      await work();
    } catch (problem) {
      if (mounted) {
        setState(() {
          _error = sourceMessage(problem);
          _contentChanged = isCatalogContentChanged(problem);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read({bool serverPosition = false, bool newVersion = false}) =>
      _action(() async {
        final resource = await _prepare(newVersion: newVersion);
        if (!mounted) return;
        final position = service.store.progressForDocument(resource.documentId);
        Navigator.pop(
          context,
          _CatalogReadResult(
            CatalogReadRequest(
              resource.documentId,
              pageIndex: serverPosition && position == null
                  ? _entry.pse?.lastReadIndex
                  : null,
            ),
          ),
        );
      });

  Future<void> _favorite() => _action(() async {
    final saved = _saved;
    if (saved != null) {
      service.store.setFavorite(connection.id, _entry.id, !saved.favorite);
    } else {
      await service.remember(connection, _entry, favorite: true);
    }
  });

  Future<void> _promote() => _action(() async {
    final resource = _selectedResource ?? await _prepare();
    if (!mounted) return;
    await showCatalogPromotionDialog(context, service, resource);
  });

  void _openCollection() {
    if (!mounted || _busy || _loading || !widget.canOpenCollection) return;
    final resource = _selectedResource;
    if (resource == null ||
        !service.store.isInCollection(resource.documentId)) {
      setState(() => _error = '当前阅读版本已不在馆藏中。');
      return;
    }
    Navigator.pop(context, _CatalogCollectionResult(resource.documentId));
  }

  Future<void> _download() => _action(() async {
    final resource = await _prepare();
    if (!mounted) return;
    if (await confirmCatalogDownload(context, service, resource) && mounted) {
      setState(() => _queued = true);
    }
  });

  Future<void> _newVersion() async {
    final confirmed = await confirmCatalogNewVersion(context);
    if (confirmed && mounted) await _read(newVersion: true);
  }

  Future<void> _chooseVersion() async {
    final resource = await showCatalogVersionsDialog(
      context,
      service,
      connectionId: connection.id,
      entryId: _entry.id,
      selected: _selectedResource?.documentId,
    );
    if (!mounted || resource == null) return;
    setState(() {
      _selectedDocumentId = resource.documentId;
      _choiceKey = resource.resourceKey;
      _error = null;
      _contentChanged = false;
    });
    if (!service.hasOfflineCopy(resource.documentId) &&
        _isCurrentResource(resource) &&
        service.store.isConnected(connection.id) &&
        _choice == null) {
      setState(() => _loading = true);
      await _load();
    }
  }

  Future<void> _edit() => _action(() async {
    final saved = _saved ?? await service.remember(connection, _entry);
    if (!mounted) return;
    final title = TextEditingController(text: saved.title);
    final summary = TextEditingController(text: saved.summary ?? '');
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: const Text('本机显示资料'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                maxLength: 300,
                decoration: const InputDecoration(labelText: '本地名称'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: summary,
                minLines: 3,
                maxLines: 8,
                maxLength: 8000,
                decoration: const InputDecoration(
                  labelText: '本地简介',
                  helperText: '刷新来源不会覆盖这些修改。',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (save == true) {
        service.store.saveLocalMetadata(
          connection.id,
          _entry.id,
          title: title.text,
          summary: summary.text,
          expectedRevision: saved.snapshotRevision,
        );
      }
    } finally {
      title.dispose();
      summary.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final choices = service.choices(_entry);
    final selected = _choice;
    final resources = _resources;
    final selectedResource = _selectedResource;
    final currentVersion =
        selectedResource == null || _isCurrentResource(selectedResource);
    final inCollection =
        selectedResource != null &&
        service.store.isInCollection(selectedResource.documentId);
    final offline =
        selectedResource != null &&
        service.hasOfflineCopy(selectedResource.documentId);
    final connected = service.store.isConnected(connection.id);
    final canRead =
        !_busy &&
        !_loading &&
        (selected != null || selectedResource != null) &&
        (offline || connected && currentVersion);
    final saved = _saved;
    final title = saved?.title ?? _entry.title;
    final summary = saved?.summary ?? _entry.summary;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 640,
        title: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${connection.name} · ${inCollection ? '已加入馆藏' : '外部条目'}'),
            if (_entry.authors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_entry.authors.join('、')),
              ),
            if (summary?.trim().isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: SelectableText(summary!),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (choices.length > 1 || (choices.isNotEmpty && selected == null))
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: DropdownButtonFormField<String>(
                  initialValue: selected?.resourceKey,
                  isExpanded: true,
                  key: ValueKey('catalog-format-${selected?.resourceKey}'),
                  decoration: const InputDecoration(labelText: '阅读格式'),
                  items: [
                    for (final choice in choices)
                      DropdownMenuItem(
                        value: choice.resourceKey,
                        child: Text(choice.label),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _choiceKey = value;
                          _selectedDocumentId = null;
                        }),
                ),
              ),
            const SizedBox(height: 12),
            if (selectedResource != null && resources.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('已保留版本：${catalogVersionLabel(selectedResource)}'),
              ),
            Text(
              offline
                  ? '已有经过校验的完整离线副本。'
                  : !currentVersion
                  ? '旧版本的笔记和进度仍保留。没有原版本的离线副本时，不能用新内容替代阅读。'
                  : selected?.format == DocumentFormat.remotePages
                  ? '按需获取当前页面。整册离线下载需要服务器另外提供完整文件入口。'
                  : selected != null
                  ? '先尝试有校验的分段读取。需要完整下载时会另行确认；文字 EPUB 不在本轮支持范围。'
                  : '此条目没有可直接读取的漫画入口。购买、借阅、样章或无法区分的同格式多版本会保留为书目。',
            ),
            if (_entry.pse?.lastReadIndex case final int page
                when page > 0 && selected?.format == DocumentFormat.remotePages)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed:
                      canRead &&
                          (selectedResource == null ||
                              service.store.progressForDocument(
                                    selectedResource.documentId,
                                  ) ==
                                  null)
                      ? () => _read(serverPosition: true)
                      : null,
                  child: Text('从服务器记录的第 ${page + 1} 页开始'),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_contentChanged && connected && selected != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : _newVersion,
                  child: const Text('保留旧记录并打开新版本'),
                ),
              ),
            if (_queued)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    const Text('已加入现有下载队列。'),
                    TextButton(
                      onPressed: () {
                        service.downloadQueue.start();
                        setState(() => _queued = false);
                      },
                      child: const Text('启动下载队列'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _busy || _loading || (!connected && saved == null)
                      ? null
                      : _favorite,
                  icon: Icon(
                    saved?.favorite == true
                        ? Icons.bookmark
                        : Icons.bookmark_border,
                    size: 18,
                  ),
                  label: Text(saved?.favorite == true ? '取消收藏' : '收藏'),
                ),
                TextButton(
                  onPressed:
                      (inCollection && !canRead) ||
                          _busy ||
                          _loading ||
                          (selected == null && selectedResource == null)
                      ? null
                      : inCollection
                      ? () => _read()
                      : _promote,
                  child: Text(inCollection ? '打开已有馆藏' : '加入馆藏'),
                ),
                if (selected?.format != DocumentFormat.remotePages &&
                    selected != null)
                  TextButton(
                    onPressed:
                        _busy ||
                            _loading ||
                            !connected ||
                            offline ||
                            !currentVersion
                        ? null
                        : _download,
                    child: const Text('下载完整文件'),
                  ),
                CNPopupMenuButton<String>(
                  tooltip: '更多条目操作',
                  icon: const Icon(Icons.more_horiz, size: 18),
                  enabled: !_busy && !_loading,
                  itemBuilder: (_) => [
                    if (inCollection && widget.canOpenCollection)
                      const PopupMenuItem(
                        value: 'collection',
                        child: Text('查看所属作品'),
                      ),
                    if (resources.isNotEmpty)
                      const PopupMenuItem(
                        value: 'versions',
                        child: Text('选择已保留的阅读版本'),
                      ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('修改本机名称与简介'),
                    ),
                    if (connected)
                      const PopupMenuItem(
                        value: 'refresh',
                        child: Text('刷新来源资料'),
                      ),
                    if (resources.isNotEmpty && selected != null && connected)
                      const PopupMenuItem(
                        value: 'version',
                        child: Text('建立新的阅读版本'),
                      ),
                  ],
                  onSelected: (value) {
                    if (value == 'collection') {
                      _openCollection();
                    } else if (value == 'versions') {
                      unawaited(_chooseVersion());
                    } else if (value == 'edit') {
                      unawaited(_edit());
                    } else if (value == 'refresh') {
                      unawaited(_refreshDetails());
                    } else {
                      unawaited(_newVersion());
                    }
                  },
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: canRead ? () => _read() : null,
            child: Text(
              _busy
                  ? '正在保存…'
                  : offline
                  ? '离线阅读'
                  : '阅读',
            ),
          ),
        ],
      ),
    );
  }
}

class CatalogEntryCover extends StatefulWidget {
  const CatalogEntryCover({
    super.key,
    required this.model,
    required this.entry,
  });
  final OnlineCatalogController model;
  final CatalogEntry entry;
  @override
  State<CatalogEntryCover> createState() => _CatalogEntryCoverState();
}

class _CatalogEntryCoverState extends State<CatalogEntryCover> {
  late final _request = widget.model.requestCover(widget.entry);
  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 52,
    height: 76,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: FutureBuilder<Uint8List?>(
        future: _request.future,
        builder: (context, snapshot) => snapshot.data == null
            ? _TextCover(title: widget.entry.title)
            : Image.memory(
                snapshot.data!,
                fit: BoxFit.cover,
                cacheWidth: 160,
                cacheHeight: 240,
                errorBuilder: (_, _, _) =>
                    _TextCover(title: widget.entry.title),
              ),
      ),
    ),
  );
}

class _TextCover extends StatelessWidget {
  const _TextCover({required this.title});
  final String title;
  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Container(
      width: 52,
      height: 76,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        title,
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 10, color: palette.textSecondary),
      ),
    );
  }
}

class _CatalogEmpty extends StatelessWidget {
  const _CatalogEmpty({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title, message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: CNPalette.of(context).textSecondary),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    ),
  );
}
