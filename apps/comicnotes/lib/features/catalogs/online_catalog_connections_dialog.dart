import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../sources/source_errors.dart';
import 'online_catalog_dialogs.dart';
import 'online_catalog_service.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<void> showOnlineCatalogConnections(
  BuildContext context,
  OnlineCatalogService service,
) => showDialog<void>(
  context: context,
  builder: (_) => _OnlineCatalogConnectionsDialog(service: service),
);

enum _ConnectionAction { rename, reconnect, disconnect }

class _OnlineCatalogConnectionsDialog extends StatefulWidget {
  const _OnlineCatalogConnectionsDialog({required this.service});

  final OnlineCatalogService service;

  @override
  State<_OnlineCatalogConnectionsDialog> createState() =>
      _OnlineCatalogConnectionsDialogState();
}

class _OnlineCatalogConnectionsDialogState
    extends State<_OnlineCatalogConnectionsDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await action();
    } catch (problem) {
      error = sourceMessage(problem);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _connect({CatalogConnection? existing}) async {
    await showCatalogConnectionDialog(
      context,
      widget.service,
      existing: existing,
      browseOnSave: false,
    );
  }

  Future<void> _manage(
    CatalogConnection connection,
    _ConnectionAction action,
  ) => _run(() async {
    switch (action) {
      case _ConnectionAction.rename:
        await showRenameCatalogConnectionDialog(
          context,
          widget.service,
          connection,
        );
      case _ConnectionAction.reconnect:
        await _connect(existing: connection);
      case _ConnectionAction.disconnect:
        if (await confirmCatalogDisconnect(context) && mounted) {
          await widget.service.disconnect(connection);
        }
    }
  });

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: widget.service.catalog.organizationChanges,
    builder: (context, _) => _dialog(context),
  );

  Widget _dialog(BuildContext context) {
    final store = widget.service.store;
    // The built-in endpoint and its bearer session are controlled only by
    // the Manjian account panel. A synced copy must not offer Basic login.
    final connections = store.connections
        .where((c) => !OnlineCatalogService.isBuiltinCloudConnection(c.id))
        .toList();
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        title: Text(tr('OPDS 连接')),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (connections.isEmpty) Text(tr('暂无连接。添加书库的 OPDS 1.2 地址即可开始。')),
              for (final connection in connections) ...[
                if (connection != connections.first) const Divider(height: 1),
                _connectionRow(connection, store.isConnected(connection.id)),
              ],
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('完成')),
          ),
          FilledButton(
            onPressed: _busy ? null : () => _run(() => _connect()),
            child: Text(tr('添加连接')),
          ),
        ],
      ),
    );
  }

  Widget _connectionRow(CatalogConnection connection, bool connected) {
    final address = connection.uri.replace(userInfo: '').authority;
    final status = connected ? tr('已连接') : tr('已断开');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(CupertinoIcons.globe, size: 19),
      title: Text(
        connection.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '$address · $status',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: CNPopupMenuButton<_ConnectionAction>(
        tooltip: trf('管理 {connectionName}', {
          'connectionName': connection.name,
        }),
        enabled: !_busy,
        icon: const Icon(CupertinoIcons.ellipsis, size: 18),
        onSelected: (action) => _manage(connection, action),
        itemBuilder: (_) => [
          if (!connection.needsHttpConsent)
            PopupMenuItem(
              value: _ConnectionAction.rename,
              child: Text(tr('修改名称')),
            ),
          PopupMenuItem(
            value: _ConnectionAction.reconnect,
            child: Text(
              connection.accountScope == 'anonymous'
                  ? tr('重新连接')
                  : connected
                  ? tr('更新登录凭据')
                  : tr('重新连接原账号'),
            ),
          ),
          if (connected)
            PopupMenuItem(
              value: _ConnectionAction.disconnect,
              child: Text(tr('断开连接')),
            ),
        ],
      ),
    );
  }
}
