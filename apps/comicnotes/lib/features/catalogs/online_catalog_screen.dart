import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart';
import '../library/shelf_grid.dart';
import '../sources/source_errors.dart';
import 'online_catalog_controller.dart';
import 'online_catalog_dialogs.dart';
import 'online_catalog_service.dart';
import 'online_catalog_versions_dialog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'online_catalog_shelf.dart';
part 'cloud_series_shelf.dart';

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

/// Shared reader and saved-entry actions for the official series shelf and
/// user-supplied OPDS feeds. Only the official connection uses series routing.
class OnlineCatalogScreen extends StatefulWidget {
  const OnlineCatalogScreen({
    super.key,
    required this.service,
    required this.onRead,
    this.onDownloads,
    this.onOpenCollection,
    this.isSeriesVisible,
    this.visibilityChanges,
    this.initialConnectionId,
    this.builtinCloudOnly = false,
  });
  final OnlineCatalogService service;
  final Future<void> Function(CatalogReadRequest) onRead;
  final VoidCallback? onDownloads;
  final bool Function(SeriesId)? isSeriesVisible;
  final Listenable? visibilityChanges;
  final String? initialConnectionId;
  final bool builtinCloudOnly;

  /// Opens the selected reading version's confirmed collection destination.
  /// This local management action remains available when its source is offline.
  final Future<void> Function(DocumentId)? onOpenCollection;
  @override
  State<OnlineCatalogScreen> createState() => _OnlineCatalogScreenState();
}

class _OnlineCatalogScreenState extends State<OnlineCatalogScreen> {
  late final _model = OnlineCatalogController(
    widget.service,
    connectionScope: widget.builtinCloudOnly
        ? OnlineCatalogService.builtinCloudConnectionId
        : null,
    isSeriesVisible: (id) => widget.isSeriesVisible?.call(id) ?? true,
  );
  final _search = TextEditingController();
  bool _gallery = false;
  bool _opening = false;
  DialogRoute<_CatalogEntryResult>? _detailRoute;
  @override
  void initState() {
    super.initState();
    widget.visibilityChanges?.addListener(_visibilityChanged);
    final preferredId = widget.initialConnectionId;
    final connections = _model.connections;
    final first =
        connections.where((c) => c.id == preferredId).firstOrNull ??
        connections
            .where((c) => widget.service.store.isConnected(c.id))
            .firstOrNull ??
        connections.firstOrNull;
    if (first != null) unawaited(_model.select(first));
  }

  void _visibilityChanged() {
    if (!mounted) return;
    // An open details dialog (including a nested editor / version picker)
    // holds personal data from the previous scope. Don't reuse that snapshot.
    final detail = _detailRoute;
    if (detail != null && detail.isActive) {
      final navigator = detail.navigator!;
      navigator.popUntil((route) => identical(route, detail) || route.isFirst);
      if (detail.isActive) navigator.removeRoute(detail);
    }
    if (_model.view != OnlineCatalogView.browse) {
      _model.showSaved(_model.view);
    } else if (_model.cloud) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(OnlineCatalogScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibilityChanges != widget.visibilityChanges) {
      oldWidget.visibilityChanges?.removeListener(_visibilityChanged);
      widget.visibilityChanges?.addListener(_visibilityChanged);
    }
    if (oldWidget.isSeriesVisible != widget.isSeriesVisible ||
        oldWidget.visibilityChanges != widget.visibilityChanges) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _visibilityChanged());
    }
  }

  @override
  void dispose() {
    widget.visibilityChanges?.removeListener(_visibilityChanged);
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

  Future<void> _connectionAction(
    CatalogConnection connection,
    String action,
  ) async {
    if (action == 'reconnect') {
      await _connect(existing: connection);
      return;
    }
    if (action == 'rename') {
      final renamed = await showRenameCatalogConnectionDialog(
        context,
        widget.service,
        connection,
      );
      if (renamed == true && mounted) setState(() {});
      return;
    }
    if (!await confirmCatalogDisconnect(context) || !mounted) return;
    try {
      await widget.service.disconnect(connection);
    } catch (problem) {
      _notice(sourceMessage(problem));
    }
    if (mounted) _model.showSaved(OnlineCatalogView.favorites);
  }

  void _notice(String text) {
    if (mounted) {
      cnShowNotice(context, CNNotice(title: text), replaceCurrent: true);
    }
  }

  Future<void> _showEntry(
    CatalogConnection connection,
    CatalogEntry entry, {
    bool saved = false,
  }) async {
    if (_opening) return;
    if (!saved &&
        entry.navigationUri != null &&
        entry.pse == null &&
        entry.acquisitions.isEmpty) {
      await _model.navigate(
        entry.navigationUri!,
        intoSeries: _model.cloud ? entry : null,
      );
      if (mounted) _search.text = _model.filter;
      return;
    }
    final visibility = _model.visibility;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<_CatalogEntryResult>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (_) => _CatalogEntryDialog(
        service: widget.service,
        connection: connection,
        initial: entry,
        coverModel: saved ? null : _model,
        canOpenCollection: widget.onOpenCollection != null,
        isSeriesVisible: widget.isSeriesVisible,
        visibility: visibility,
        loadDetails: saved
            ? null
            : (entry, token) => _model.details(entry, cancellation: token),
      ),
    );
    _detailRoute = route;
    final result = await navigator.push(route);
    if (_detailRoute == route) _detailRoute = null;
    if (!mounted) return;
    switch (result) {
      case _CatalogReadResult(:final request):
        await _openReading(() => Future.value(request));
        return;
      case _CatalogCollectionResult(:final documentId):
        await _openCollection(documentId);
      case null:
        break;
    }
    if (mounted) {
      if (_model.view != OnlineCatalogView.browse) {
        _model.showSaved(_model.view);
      } else {
        setState(() {});
      }
    }
  }

  Future<void> _openCollection(DocumentId documentId) async {
    final open = widget.onOpenCollection;
    if (open != null &&
        _model.visibility.isVisible(documentId) &&
        widget.service.store.isInCollection(documentId)) {
      _model.setReading(true);
      try {
        await open(documentId);
      } finally {
        if (mounted) _model.setReading(false);
      }
    } else {
      _notice(tr('当前阅读版本已不在馆藏中。'));
    }
  }

  Future<void> _collectSeries(
    CatalogConnection connection,
    CatalogEntry series,
  ) async {
    if (_opening || _model.loading) return;
    setState(() => _opening = true);
    bool active() =>
        mounted &&
        (ModalRoute.of(context)?.isActive ?? true) &&
        _model.connection?.id == connection.id &&
        _model.view == OnlineCatalogView.browse &&
        identical(_model.series, series);
    try {
      // Import the series, regardless of the current volume filter. Do not
      // publish a partial import when loading a later index page fails.
      while (_model.nextUri != null) {
        final next = _model.nextUri;
        await _model.loadMore();
        if (!active() || _model.error != null || _model.nextUri == next) return;
      }
      final added = widget.service.collectCloudSeries(
        connection,
        series,
        _model.allEntries.where((entry) => !_isFolder(entry)).toList(),
        isSeriesVisible: widget.isSeriesVisible,
      );
      _notice(
        added == 0
            ? tr('已加入书库')
            : trf('已加入书库 {count} 册，阅读时按需加载。', {'count': added}),
      );
    } catch (error) {
      if (active()) {
        _notice(
          error is CatalogException
              ? sourceMessage(error)
              : tr('暂时无法加入该系列，请检查当前书库和卷册信息。'),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openReading(
    Future<CatalogReadRequest> Function() prepare, {
    Future<void> Function()? reviewChanged,
  }) async {
    if (_opening) return;
    setState(() => _opening = true);
    _model.setReading(true);
    bool isActive() => mounted && (ModalRoute.of(context)?.isActive ?? true);
    var changed = false;
    try {
      final request = await prepare();
      if (isActive() && _model.visibility.isVisible(request.documentId)) {
        await widget.onRead(request);
      }
    } catch (error) {
      changed = isCatalogContentChanged(error) && reviewChanged != null;
      if (!changed && isActive()) _notice(sourceMessage(error));
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _model.setReading(false);
      }
    }
    if (!isActive()) return;
    if (changed) {
      await reviewChanged!();
    } else if (_model.view != OnlineCatalogView.browse) {
      _model.showSaved(_model.view);
    }
  }

  Future<void> _readFromFeed(
    CatalogConnection connection,
    CatalogEntry entry,
    CatalogReadChoice choice,
  ) {
    if (_model.visibility.sharesPrivateData(connection.id, entry.id)) {
      return _showEntry(connection, entry);
    }
    return _openReading(
      () async {
        final resource = await widget.service.prepare(
          connection,
          entry,
          choice,
        );
        return CatalogReadRequest(resource.documentId);
      },
      reviewChanged: () async {
        _notice(tr('在线文件版本已变化，请在详情中确认阅读版本。'));
        await _showEntry(connection, entry);
      },
    );
  }

  bool get _insideSeries =>
      _model.cloud &&
      _model.series != null &&
      _model.view == OnlineCatalogView.browse;

  void _leaveSeries() {
    if (_opening) return;
    _model.back();
    _search.text = _model.filter;
  }

  PreferredSizeWidget _toolbar(BuildContext context) {
    final compact =
        CNCompactWindowToolbar.usesCompactLayout(context) &&
        Navigator.canPop(context);
    final actions = [
      if (widget.onDownloads != null)
        IconButton(
          tooltip: tr('下载队列'),
          onPressed: _opening ? null : widget.onDownloads,
          style: compact ? CNCompactWindowToolbar.buttonStyle(context) : null,
          icon: const Icon(CupertinoIcons.tray_arrow_down, size: 18),
        ),
      if (!widget.builtinCloudOnly)
        TextButton.icon(
          onPressed: _opening ? null : () => _connect(),
          style: compact
              ? TextButton.styleFrom(
                  foregroundColor: CNPalette.of(context).textPrimary,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          icon: Icon(CupertinoIcons.plus, size: compact ? 14 : 18),
          label: Text(tr('添加连接')),
        ),
    ];
    final title = Text(
      _insideSeries
          ? _model.series!.title
          : widget.builtinCloudOnly
          ? tr('漫笺云端漫画库')
          : tr('在线书库'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return compact
        ? LibraryCompactWindowToolbar(
            onBack: _insideSeries
                ? _leaveSeries
                : () => Navigator.maybePop(context),
            title: title,
            actions: actions,
          )
        : AppBar(
            title: title,
            actions: actions,
            leading: _insideSeries ? BackButton(onPressed: _leaveSeries) : null,
          );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _model,
    builder: (context, _) => PopScope(
      canPop: !_insideSeries,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _insideSeries) _leaveSeries();
      },
      child: Scaffold(appBar: _toolbar(context), body: _body(context)),
    ),
  );

  Widget _body(BuildContext context) {
    final connections = _model.connections;
    final selected = connections
        .where((c) => c.id == _model.connection?.id)
        .firstOrNull;
    final pending =
        selected == null || widget.service.store.isConnected(selected.id)
        ? null
        : selected;
    final browsing = _model.view == OnlineCatalogView.browse;
    final touch = CNTheme.usesTouchLayout(context);
    final showcase =
        browsing && _model.cloud && selected != null && pending == null;
    if (_insideSeries && showcase) return _officialShelf(selected);
    return Padding(
      padding: showcase
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: showcase
                ? EdgeInsets.fromLTRB(
                    MediaQuery.sizeOf(context).width < 480 ? 16 : 32,
                    10,
                    16,
                    0,
                  )
                : EdgeInsets.zero,
            child: Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CNSegmentedButton<OnlineCatalogView>(
                  showSelectedIcon: false,
                  segments: [
                    for (final (view, label) in [
                      (
                        OnlineCatalogView.browse,
                        widget.builtinCloudOnly ? tr('全部系列') : tr('目录'),
                      ),
                      (OnlineCatalogView.favorites, tr('外部收藏')),
                      (OnlineCatalogView.recent, tr('最近阅读')),
                    ])
                      ButtonSegment(
                        value: view,
                        label: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: touch ? 34 : 0,
                          ),
                          child: Align(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Text(label, maxLines: 1),
                          ),
                        ),
                      ),
                  ],
                  selected: {_model.view},
                  onSelectionChanged: _opening
                      ? null
                      : (value) {
                          _search.clear();
                          if (value.single != OnlineCatalogView.browse) {
                            _model.showSaved(value.single);
                          } else if (selected != null) {
                            unawaited(_model.select(selected));
                          } else {
                            setState(
                              () => _model.view = OnlineCatalogView.browse,
                            );
                          }
                        },
                ),
                if (!widget.builtinCloudOnly && connections.isNotEmpty)
                  SizedBox(
                    width: 240,
                    child: CNDropdownButtonFormField<String>(
                      key: ValueKey('catalog-connection-${selected?.id}'),
                      initialValue: selected?.id,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('连接'),
                        isDense: true,
                      ),
                      items: [
                        for (final connection in connections)
                          DropdownMenuItem(
                            value: connection.id,
                            child: Text(
                              trf('{connectionName}{id}', {
                                'connectionName': connection.name,
                                'id':
                                    widget.service.store.isConnected(
                                      connection.id,
                                    )
                                    ? ''
                                    : tr(' · 已断开'),
                              }),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _opening
                          ? null
                          : (id) {
                              if (id != null) {
                                _search.clear();
                                unawaited(
                                  _model.select(
                                    connections.firstWhere((c) => c.id == id),
                                  ),
                                );
                              }
                            },
                    ),
                  ),
                if (selected != null &&
                    !OnlineCatalogService.isBuiltinCloudConnection(selected.id))
                  CNPopupMenuButton<String>(
                    tooltip: tr('连接设置'),
                    enabled: !_opening,
                    icon: const Icon(CupertinoIcons.ellipsis, size: 18),
                    onSelected: (action) => _connectionAction(selected, action),
                    itemBuilder: (_) => [
                      if (!selected.needsHttpConsent)
                        PopupMenuItem(value: 'rename', child: Text(tr('修改名称'))),
                      PopupMenuItem(
                        value: 'reconnect',
                        child: Text(
                          selected.accountScope == 'anonymous'
                              ? tr('重新连接')
                              : tr('重新连接原账号'),
                        ),
                      ),
                      if (pending == null)
                        PopupMenuItem(
                          value: 'disconnect',
                          child: Text(tr('断开连接')),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (showcase)
            Expanded(child: _officialShelf(selected))
          else ...[
            const SizedBox(height: 14),
            if (browsing && selected != null && pending == null)
              Row(
                children: [
                  IconButton(
                    tooltip: tr('返回上一级目录'),
                    onPressed: !_opening && _model.canGoBack && !_model.loading
                        ? () {
                            _search.clear();
                            _model.back();
                          }
                        : null,
                    icon: const Icon(CupertinoIcons.chevron_left, size: 18),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _search,
                      enabled: !_opening,
                      textInputAction: TextInputAction.search,
                      onChanged: _model.serverSearchAvailable
                          ? null
                          : _model.search,
                      onSubmitted: _model.search,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: _model.serverSearchAvailable
                            ? tr('搜索服务器')
                            : tr('筛选当前目录'),
                        prefixIcon: const Icon(CupertinoIcons.search, size: 17),
                        suffixIcon: _model.filter.isNotEmpty
                            ? IconButton(
                                tooltip: tr('清除筛选'),
                                icon: const Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 17,
                                ),
                                onPressed: _opening
                                    ? null
                                    : () {
                                        _search.clear();
                                        _model.search('');
                                      },
                              )
                            : _model.serverSearchAvailable
                            ? IconButton(
                                tooltip: tr('搜索服务器'),
                                onPressed: _opening
                                    ? null
                                    : () => _model.search(_search.text),
                                icon: const Icon(
                                  CupertinoIcons.arrow_right_circle,
                                  size: 19,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('刷新当前目录'),
                    onPressed: _opening || _model.loading
                        ? null
                        : () {
                            _search.clear();
                            _model.refresh();
                          },
                    icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18),
                  ),
                ],
              ),
            if (!browsing)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('仅保留你收藏或读过的条目。下载与收藏都不会自动加入馆藏。')),
              ),
            if (browsing && _model.feed != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _model.feed!.title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    trf('{count} 项', {'count': _model.entries.length}),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  IconButton(
                    tooltip: _gallery ? tr('切换到列表视图') : tr('切换到画廊视图'),
                    onPressed: _opening
                        ? null
                        : () => setState(() => _gallery = !_gallery),
                    icon: Icon(
                      _gallery
                          ? CupertinoIcons.list_bullet
                          : CupertinoIcons.square_grid_2x2,
                      size: 18,
                    ),
                  ),
                ],
              ),
            if (_model.loading || _opening)
              LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: _opening ? tr('正在打开漫画') : tr('正在加载目录'),
              ),
            // With no results the catalog body already provides the error
            // and retry action. Preserve the banner above stale results.
            if (_model.error != null &&
                (!browsing ||
                    selected == null ||
                    pending != null ||
                    _model.entries.isNotEmpty))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _model.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child:
                  browsing &&
                      ((widget.builtinCloudOnly && selected == null) ||
                          (pending != null &&
                              OnlineCatalogService.isBuiltinCloudConnection(
                                pending.id,
                              )))
                  ? _CatalogEmpty(
                      icon: CupertinoIcons.cloud,
                      title: tr('漫笺云端漫画库'),
                      message: tr('请先登录漫笺账号以访问云端漫画库。'),
                    )
                  : browsing && pending != null
                  ? _CatalogEmpty(
                      icon: CupertinoIcons.globe,
                      title: pending.name,
                      message: pending.uri.authority,
                      action: TextButton(
                        onPressed: _opening
                            ? null
                            : () => _connect(existing: pending),
                        child: Text(tr('重新连接')),
                      ),
                    )
                  : connections.isEmpty && browsing
                  ? _CatalogEmpty(
                      icon: CupertinoIcons.globe,
                      title: tr('从在线书库开始'),
                      message: tr('添加 OPDS 1.2 连接后，可以浏览目录、按页阅读或按需下载。'),
                      action: TextButton(
                        onPressed: () => _connect(),
                        child: Text(tr('添加第一个连接')),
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
                  onPressed: _opening || _model.loading
                      ? null
                      : _model.loadMore,
                  child: Text(tr('加载下一页')),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _catalogList() {
    final entries = _model.entries;
    if (entries.isEmpty && _model.error != null) {
      return _CatalogEmpty(
        icon: CupertinoIcons.exclamationmark_circle,
        title: tr('暂时无法加载目录'),
        message: _model.error!,
        action: TextButton(
          onPressed: _model.loading ? null : _model.refresh,
          child: Text(tr('重试')),
        ),
      );
    }
    if (entries.isEmpty && !_model.loading) {
      return _CatalogEmpty(
        icon: CupertinoIcons.book,
        title: tr('暂无条目'),
        message: widget.builtinCloudOnly
            ? tr('返回上级目录或清除筛选。')
            : tr('可切换连接、返回目录或调整筛选。'),
      );
    }
    if (_gallery) return _shelf(entries);
    return ListView.separated(
      key: ValueKey(_model.feed?.uri),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final navigation = _isFolder(entry);
        final choices = widget.service.choices(entry);
        final quickRead = entry.identityIsStable && entry.detailUri == null
            ? choices.singleOrNull
            : null;
        final connection = _model.connection;
        return ListTile(
          key: ValueKey('catalog-entry-${entry.id}'),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: 4,
          ),
          leading: navigation
              ? const SizedBox(
                  width: 52,
                  child: Icon(CupertinoIcons.folder_fill, size: 32),
                )
              : CatalogEntryCover(
                  key: ValueKey('${_model.coverGeneration}:${entry.id}'),
                  model: _model,
                  entry: entry,
                  placeholder: _BookJacket(entry.title, compact: true),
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
                    ? tr('按页在线阅读')
                    : choices.isNotEmpty
                    ? tr('可尝试在线读取 · 支持完整下载')
                    : tr('查看获取方式'),
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: quickRead == null || connection == null
              ? const Icon(CupertinoIcons.chevron_right, size: 16)
              : TextButton(
                  key: ValueKey('catalog-read-${entry.id}'),
                  onPressed: _opening
                      ? null
                      : () => _readFromFeed(connection, entry, quickRead),
                  child: Text(tr('阅读')),
                ),
          onTap: _opening || connection == null
              ? null
              : () => _showEntry(connection, entry),
        );
      },
    );
  }

  Widget _savedList() {
    final saved = _model.saved;
    if (saved.isEmpty) {
      return _CatalogEmpty(
        icon: CupertinoIcons.bookmark,
        title: _model.view == OnlineCatalogView.favorites
            ? tr('还没有外部收藏')
            : tr('还没有在线阅读记录'),
        message: tr('浏览目录后再按需保留，不需要先补齐元数据。'),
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
        final lastRead = item.lastReadDocumentId;
        final canResume =
            _model.view == OnlineCatalogView.recent &&
            lastRead != null &&
            (widget.service.store.isConnected(item.connectionId) ||
                widget.service.hasOfflineCopy(lastRead));
        return ListTile(
          key: ValueKey('saved-${item.connectionId}-${item.entryId}'),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 8,
            horizontal: 4,
          ),
          leading: SizedBox(
            width: 52,
            height: 72,
            child: _BookJacket(item.title, compact: true),
          ),
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            trf('{connectionName} · {connectionId}', {
              'connectionName': connection?.name ?? tr('原在线书库'),
              'connectionId':
                  widget.service.store.isConnected(item.connectionId)
                  ? tr('外部记录')
                  : tr('连接已断开 · 记录保留'),
            }),
          ),
          trailing: canResume
              ? TextButton(
                  onPressed: _opening
                      ? null
                      : () => _openReading(
                          () async => CatalogReadRequest(lastRead),
                        ),
                  child: Text(tr('继续阅读')),
                )
              : const Icon(CupertinoIcons.chevron_right, size: 16),
          onTap: _opening || connection == null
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
    required this.visibility,
    this.coverModel,
    this.loadDetails,
    this.canOpenCollection = false,
    this.isSeriesVisible,
  });
  final OnlineCatalogService service;
  final CatalogConnection connection;
  final CatalogEntry initial;
  final CatalogVisibility visibility;
  final OnlineCatalogController? coverModel;
  final bool canOpenCollection;
  final bool Function(SeriesId)? isSeriesVisible;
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
  CatalogConnection? _reconnected;
  CatalogConnection get connection => _reconnected ?? widget.connection;
  bool get _shared =>
      widget.visibility.sharesPrivateData(connection.id, _entry.id);
  CatalogSavedEntry? get _saved => service.store.savedEntry(
    connection.id,
    _entry.id,
    visibility: widget.visibility,
  );
  List<CatalogResource> get _resources => service.store.resourcesForEntry(
    connection.id,
    _entry.id,
    visibility: widget.visibility,
  );

  CatalogResource? get _selectedResource {
    final id = _selectedDocumentId;
    if (id != null && widget.visibility.isVisible(id)) {
      final resource = service.store.resourceForDocument(id);
      if (resource?.connectionId == connection.id &&
          resource?.entryId == _entry.id) {
        return resource;
      }
    }
    final key = _choiceKey;
    final resource = key == null
        ? _resources.firstOrNull
        : service.store.resourceFor(connection.id, _entry.id, key);
    return resource != null && widget.visibility.isVisible(resource.documentId)
        ? resource
        : null;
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

  Future<void> _reconnect() => _action(() async {
    final result = await showCatalogConnectionDialog(
      context,
      service,
      existing: connection,
      browseOnSave: false,
    );
    if (!mounted || result == null) return;
    _reconnected = result;
    setState(() => _loading = true);
    await _load();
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
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('没有可用的按页或完整漫画文件入口。购买、借阅、样章与文字 EPUB 不会自动转换为完整漫画。'),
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
    await showCatalogPromotionDialog(
      context,
      service,
      resource,
      isSeriesVisible: widget.isSeriesVisible,
    );
  });

  void _openCollection() {
    if (!mounted || _busy || _loading || !widget.canOpenCollection) return;
    final resource = _selectedResource;
    if (resource == null ||
        !service.store.isInCollection(resource.documentId)) {
      setState(() => _error = tr('当前阅读版本已不在馆藏中。'));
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
      visibility: widget.visibility,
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
    if (OnlineCatalogService.isBuiltinCloudConnection(connection.id)) return;
    final saved = _saved ?? await service.remember(connection, _entry);
    if (!mounted) return;
    final title = TextEditingController(text: saved.title);
    final summary = TextEditingController(text: saved.summary ?? '');
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(tr('编辑资料')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                maxLength: 300,
                decoration: InputDecoration(labelText: tr('名称')),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: summary,
                minLines: 3,
                maxLines: 8,
                maxLength: 8000,
                decoration: InputDecoration(
                  labelText: tr('简介'),
                  helperText: tr('刷新来源不会覆盖这些修改。'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('保存')),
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

  Widget _header(String title, {required bool inCollection}) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final coverSize = touch ? const Size(66, 96) : const Size(76, 110);
    final coverUri = _entry.thumbnailUri ?? _entry.imageUri;
    final coverModel = widget.coverModel;
    final placeholder = ColoredBox(
      color: palette.hover,
      child: Center(
        child: Icon(CupertinoIcons.book, color: palette.textTertiary, size: 22),
      ),
    );
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CNDetailArtwork(
          child: coverUri != null && coverModel != null
              ? CatalogEntryCover(
                  key: ValueKey((coverUri, coverModel.coverGeneration)),
                  model: coverModel,
                  entry: _entry,
                  size: coverSize,
                  placeholder: placeholder,
                )
              : SizedBox.fromSize(size: coverSize, child: placeholder),
        ),
        const SizedBox(width: CNSpace.md),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: CNTypography.titleLarge.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: CNSpace.xs),
              Text(
                trf('{connectionName} · {inCollection}', {
                  'connectionName': connection.name,
                  'inCollection': inCollection ? tr('已加入馆藏') : tr('外部条目'),
                }),
                style: secondary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (_entry.authors.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: CNSpace.xxs),
                  child: Text(
                    _entry.authors.join('、'),
                    style: secondary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    final quietAction = TextButton.styleFrom(
      foregroundColor: palette.textSecondary,
    );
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
        (!_shared || selectedResource != null) &&
        (offline || connected && currentVersion && selected != null);
    final saved = _saved;
    final title = saved?.title ?? _entry.title;
    final summary = saved?.summary ?? _entry.summary;
    final progress = selectedResource == null
        ? null
        : service.store.progressForDocument(selectedResource.documentId);
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        maxWidth: 640,
        title: _header(title, inCollection: inCollection),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (choices.length > 1 || (choices.isNotEmpty && selected == null))
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: CNDropdownButtonFormField<String>(
                  initialValue: selected?.resourceKey,
                  isExpanded: true,
                  key: ValueKey('catalog-format-${selected?.resourceKey}'),
                  decoration: InputDecoration(labelText: tr('阅读格式')),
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
                padding: const EdgeInsets.only(bottom: CNSpace.xs),
                child: Text(
                  trf('已保留版本：{selectedResource}', {
                    'selectedResource': catalogVersionLabel(selectedResource),
                  }),
                  style: secondary,
                ),
              ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.only(bottom: CNSpace.xs),
                child: Text(
                  trf('读到第 {pageIndex} 页', {
                    'pageIndex': progress.pageIndex + 1,
                  }),
                  style: secondary,
                ),
              ),
            if (!connected && !offline)
              if (OnlineCatalogService.isBuiltinCloudConnection(connection.id))
                Text(tr('请先登录漫笺账号以访问云端漫画库。'), style: secondary)
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy || _loading ? null : _reconnect,
                    child: Text(tr('重新连接')),
                  ),
                )
            else
              Text(
                offline
                    ? tr('已有经过校验的完整离线副本。')
                    : !currentVersion
                    ? tr('旧版本的笔记和进度仍保留。没有原版本的离线副本时，不能用新内容替代阅读。')
                    : selected?.format == DocumentFormat.remotePages
                    ? tr('按需获取当前页面。整册离线下载需要服务器另外提供完整文件入口。')
                    : selected != null
                    ? tr('先尝试有校验的分段读取。需要完整下载时会另行确认；文字 EPUB 不在本轮支持范围。')
                    : tr('此条目没有可直接读取的漫画入口。购买、借阅、样章或无法区分的同格式多版本会保留为书目。'),
                style: secondary,
              ),
            if (_entry.pse?.lastReadIndex case final int page
                when page > 0 && selected?.format == DocumentFormat.remotePages)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: canRead && progress == null
                      ? () => _read(serverPosition: true)
                      : null,
                  child: Text(trf('从服务器记录的第 {page} 页开始', {'page': page + 1})),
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
            if (!_shared && _contentChanged && connected && selected != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : _newVersion,
                  child: Text(tr('保留旧记录并打开新版本')),
                ),
              ),
            if (_queued)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(tr('已加入现有下载队列。')),
                    TextButton(
                      onPressed: () {
                        service.downloadQueue.start();
                        setState(() => _queued = false);
                      },
                      child: Text(tr('启动下载队列')),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (!_shared)
                  TextButton.icon(
                    onPressed:
                        _busy || _loading || (!connected && saved == null)
                        ? null
                        : _favorite,
                    style: saved?.favorite == true
                        ? TextButton.styleFrom(foregroundColor: palette.accent)
                        : quietAction,
                    icon: Icon(
                      saved?.favorite == true
                          ? CupertinoIcons.bookmark_solid
                          : CupertinoIcons.bookmark,
                      size: 18,
                    ),
                    label: Text(
                      saved?.favorite == true ? tr('取消收藏') : tr('收藏'),
                    ),
                  ),
                if (!_shared || inCollection)
                  TextButton(
                    style: quietAction,
                    onPressed:
                        (inCollection && !canRead) ||
                            _busy ||
                            _loading ||
                            (selected == null && selectedResource == null)
                        ? null
                        : inCollection
                        ? () => _read()
                        : _promote,
                    child: Text(inCollection ? tr('打开已有馆藏') : tr('加入馆藏')),
                  ),
                if (!_shared &&
                    selected?.format != DocumentFormat.remotePages &&
                    selected != null)
                  TextButton(
                    style: quietAction,
                    onPressed:
                        _busy ||
                            _loading ||
                            !connected ||
                            offline ||
                            !currentVersion
                        ? null
                        : _download,
                    child: Text(tr('下载完整文件')),
                  ),
                CNPopupMenuButton<String>(
                  tooltip: tr('更多条目操作'),
                  icon: const Icon(CupertinoIcons.ellipsis, size: 18),
                  style: IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                  ),
                  enabled: !_busy && !_loading,
                  itemBuilder: (_) => [
                    if (inCollection && widget.canOpenCollection)
                      PopupMenuItem(
                        value: 'collection',
                        child: Text(tr('查看所属作品')),
                      ),
                    if (resources.isNotEmpty)
                      PopupMenuItem(
                        value: 'versions',
                        child: Text(tr('选择已保留的阅读版本')),
                      ),
                    if (!_shared &&
                        !OnlineCatalogService.isBuiltinCloudConnection(
                          connection.id,
                        ))
                      PopupMenuItem(value: 'edit', child: Text(tr('修改名称与简介'))),
                    if (connected)
                      PopupMenuItem(
                        value: 'refresh',
                        child: Text(tr('刷新来源资料')),
                      ),
                    if (!_shared &&
                        resources.isNotEmpty &&
                        selected != null &&
                        connected)
                      PopupMenuItem(
                        value: 'version',
                        child: Text(tr('建立新的阅读版本')),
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
            if (summary?.trim().isNotEmpty == true) ...[
              const SizedBox(height: CNSpace.xs),
              Divider(height: 1, thickness: .5, color: palette.separator),
              const SizedBox(height: CNSpace.md),
              SelectableText(
                summary!,
                style: CNTypography.body.copyWith(color: palette.textPrimary),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
          FilledButton(
            onPressed: canRead ? () => _read() : null,
            child: Text(
              _busy
                  ? tr('正在打开…')
                  : offline
                  ? tr('离线阅读')
                  : tr('阅读'),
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
    this.size = const Size(52, 76),
    this.placeholder,
    this.cacheWidth = 160,
    this.fit = BoxFit.cover,
  });
  final OnlineCatalogController model;
  final CatalogEntry entry;
  final Size size;
  final Widget? placeholder;
  final int cacheWidth;
  final BoxFit fit;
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
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: widget.size,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: FutureBuilder<Uint8List?>(
        future: _request.future,
        builder: (context, snapshot) => snapshot.data == null
            ? widget.placeholder ?? _TextCover(title: widget.entry.title)
            : Image.memory(
                snapshot.data!,
                fit: widget.fit,
                cacheWidth: widget.cacheWidth,
                excludeFromSemantics: widget.placeholder != null,
                errorBuilder: (_, _, _) =>
                    widget.placeholder ?? _TextCover(title: widget.entry.title),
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
      padding: const EdgeInsets.all(24),
      child: CNEmptyState(
        title: title,
        description: message,
        icon: Icon(icon, size: 32, color: CNPalette.of(context).textTertiary),
        primaryAction: action,
      ),
    ),
  );
}
