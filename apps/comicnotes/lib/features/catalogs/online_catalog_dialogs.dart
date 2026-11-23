import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../sources/source_errors.dart';
import 'online_catalog_service.dart';

Future<CatalogConnection?> showCatalogConnectionDialog(
  BuildContext context,
  OnlineCatalogService service, {
  CatalogConnection? existing,
  bool browseOnSave = true,
}) => showDialog<CatalogConnection>(
  context: context,
  builder: (_) => _ConnectionDialog(
    service: service,
    existing: existing,
    browseOnSave: browseOnSave,
  ),
);

Future<bool?> showRenameCatalogConnectionDialog(
  BuildContext context,
  OnlineCatalogService service,
  CatalogConnection connection,
) {
  var name = connection.name;
  String? error;
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => CNDialog(
        title: const Text('修改连接名称'),
        content: TextFormField(
          initialValue: connection.name,
          autofocus: true,
          maxLength: 120,
          decoration: InputDecoration(labelText: '名称', errorText: error),
          onChanged: (value) => name = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              try {
                service.renameConnection(connection, name);
                Navigator.pop(context, true);
              } catch (problem) {
                setState(() => error = sourceMessage(problem));
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

Future<bool> confirmCatalogDisconnect(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('断开在线书库？'),
        content: const Text('清除此连接的登录和在线会话。收藏、进度、笔记及已完成的离线文件会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('断开连接'),
          ),
        ],
      ),
    ) ??
    false;

class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog({
    required this.service,
    required this.browseOnSave,
    this.existing,
  });
  final OnlineCatalogService service;
  final CatalogConnection? existing;
  final bool browseOnSave;
  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _url = TextEditingController(
    text: widget.existing?.uri.toString() ?? '',
  );
  final _username = TextEditingController();
  final _password = TextEditingController();
  late bool _basic =
      widget.existing?.accountScope != null &&
      widget.existing!.accountScope != 'anonymous';
  late bool _http = widget.existing?.allowInsecureHttp ?? false;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    for (final field in [_name, _url, _username, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final username = _basic ? _username.text.trim() : '';
      if (_basic && username.isEmpty) throw const FormatException('请填写用户名。');
      final uri = Uri.tryParse(_url.text.trim());
      if (uri == null) throw const FormatException('请填写完整的 OPDS 地址。');
      final connection = CatalogConnection(
        id: widget.existing?.id ?? generateUuidV4(),
        name: _name.text.trim(),
        uri: uri,
        accountScope: OnlineCatalogService.accountScope(username),
        allowInsecureHttp: _http,
      );
      await widget.service.saveConnection(
        connection,
        username: username,
        password: _basic ? _password.text : '',
      );
      if (mounted) Navigator.pop(context, connection);
    } catch (problem) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = problem is FormatException
              ? problem.message
              : sourceMessage(problem);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: CNDialog(
      title: Text(switch (widget.existing) {
        null => '添加在线书库',
        final existing
            when !widget.browseOnSave &&
                widget.service.store.isConnected(existing.id) =>
          '更新登录凭据',
        _ => '重新连接原账号',
      }),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            enabled: !_saving,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: '名称',
              hintText: '例如：家里的漫画书库',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            enabled: !_saving && widget.existing == null,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'OPDS 1.2 地址',
              hintText: 'https://example.com/opds',
              helperText: '使用服务器提供的 v1 地址，不在地址中填写账号或密钥。',
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _basic,
            onChanged: _saving || widget.existing != null
                ? null
                : (value) => setState(() => _basic = value),
            title: const Text('使用用户名和密码'),
          ),
          if (_basic) ...[
            TextField(
              controller: _username,
              enabled: !_saving,
              autocorrect: false,
              decoration: const InputDecoration(labelText: '用户名'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              enabled: !_saving,
              obscureText: true,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: '密码',
                helperText: '只保存在此设备的系统安全存储中。',
              ),
            ),
          ],
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _http,
            onChanged: _saving
                ? null
                : (value) => setState(() => _http = value ?? false),
            title: const Text('允许此连接使用 HTTP'),
            subtitle: const Text('仅在信任的局域网中使用。HTTP 会明文传输账号及阅读内容。'),
          ),
          if (widget.existing != null)
            const Text('地址和账号范围保持不变。换服务器或账号时，请添加新的连接。'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(
            _saving ? '正在保存…' : (widget.browseOnSave ? '保存并浏览' : '保存'),
          ),
        ),
      ],
    ),
  );
}

Future<bool> showCatalogPromotionDialog(
  BuildContext context,
  OnlineCatalogService service,
  CatalogResource resource, {
  bool Function(SeriesId)? isSeriesVisible,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _PromotionDialog(
        service: service,
        resource: resource,
        isSeriesVisible: isSeriesVisible,
      ),
    ) ??
    false;

class _PromotionDialog extends StatefulWidget {
  const _PromotionDialog({
    required this.service,
    required this.resource,
    this.isSeriesVisible,
  });
  final OnlineCatalogService service;
  final CatalogResource resource;
  final bool Function(SeriesId)? isSeriesVisible;
  @override
  State<_PromotionDialog> createState() => _PromotionDialogState();
}

class _PromotionDialogState extends State<_PromotionDialog> {
  late final _saved = widget.service.store.savedEntry(
    widget.resource.connectionId,
    widget.resource.entryId,
  )!;
  late final _series = widget.service.catalog.seriesSummaries
      .where(
        (summary) => widget.isSeriesVisible?.call(summary.series.id) ?? true,
      )
      .toList();
  late final _newTitle = TextEditingController(text: _saved.title);
  late final _publicationTitle = TextEditingController(text: _saved.title);
  SeriesId? _seriesId;
  PublicationId? _publicationId;
  String? _error;
  @override
  void dispose() {
    _newTitle.dispose();
    _publicationTitle.dispose();
    super.dispose();
  }

  void _commit() {
    if (_seriesId case final id?
        when widget.isSeriesVisible?.call(id) == false) {
      setState(() => _error = '请重新选择馆藏作品。');
      return;
    }
    try {
      widget.service.store.promote(
        widget.resource.documentId,
        seriesId: _seriesId,
        publicationId: _publicationId,
        newSeriesTitle: _seriesId == null ? _newTitle.text : null,
        publicationTitle: _publicationTitle.text,
        expectedSnapshotRevision: _saved.snapshotRevision,
      );
      Navigator.pop(context, true);
    } catch (problem) {
      setState(
        () => _error = problem is StateError
            ? problem.message
            : '未能加入馆藏，请检查输入并重试。',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _series
        .where((item) => item.series.id == _seriesId)
        .firstOrNull;
    return CNDialog(
      title: const Text('确认加入馆藏'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('保留当前阅读版本、进度和笔记。只确认归属，不替换已有文件或已整理的资料。'),
          const SizedBox(height: 16),
          CNDropdownButtonFormField<SeriesId?>(
            initialValue: _seriesId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '作品'),
            items: [
              const DropdownMenuItem<SeriesId?>(
                value: null,
                child: Text('新建作品'),
              ),
              for (final item in _series)
                DropdownMenuItem(
                  value: item.series.id,
                  child: Text(
                    item.series.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() {
              _seriesId = value;
              _publicationId = null;
            }),
          ),
          const SizedBox(height: 12),
          if (_seriesId == null)
            TextField(
              controller: _newTitle,
              decoration: const InputDecoration(labelText: '作品名称'),
            ),
          if (selected != null)
            CNDropdownButtonFormField<PublicationId?>(
              key: ValueKey(_seriesId),
              initialValue: _publicationId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '卷册归属'),
              items: [
                const DropdownMenuItem<PublicationId?>(
                  value: null,
                  child: Text('作为独立条目加入（卷号未知）'),
                ),
                for (final item in selected.publications)
                  DropdownMenuItem(
                    value: item.publication.id,
                    child: Text(
                      item.publication.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _publicationId = value),
            ),
          const SizedBox(height: 12),
          if (_publicationId == null)
            TextField(
              controller: _publicationTitle,
              decoration: const InputDecoration(labelText: '条目标题'),
            ),
          const SizedBox(height: 12),
          const Text('在线条目及其笔记暂仅在本机保留，完整书库备份包含这些记录。'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _commit, child: const Text('确认加入')),
      ],
    );
  }
}

Future<bool> confirmCatalogDownload(
  BuildContext context,
  OnlineCatalogService service,
  CatalogResource resource,
) async {
  final size = service.documents
      .documentById(resource.documentId)
      ?.expectedRemoteSize;
  final sizeMessage = size != null && size > 0
      ? '服务器报告的文件大小约 ${(size / (1024 * 1024)).toStringAsFixed(1)} MiB。'
      : '当前尚未确认文件大小。';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => CNDialog(
      title: const Text('准备完整文件'),
      content: Text(
        '将获取整本文件。$sizeMessage 可能需要较长时间和较多空间。\n\n下载通过现有队列进行，完成校验后才可离线阅读。下载不会自动加入馆藏。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('加入下载队列'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  service.enqueue(resource);
  return true;
}

Future<bool> confirmCatalogNewVersion(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('建立新的阅读版本？'),
        content: const Text(
          '用于服务器替换文件、插页或重排后的人工确认。旧进度、笔记和摘录保留在旧版本，不会按页码或百分比迁移。新版本从第一页开始，馆藏归属需要另行确认。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保留旧记录并打开新版本'),
          ),
        ],
      ),
    ) ==
    true;
