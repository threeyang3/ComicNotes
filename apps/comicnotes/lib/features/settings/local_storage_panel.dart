import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'local_storage_service.dart';

const _title = '本机存储';
const _limitPresetsMiB = [0, 256, 512, 1024, 2048, 5120, 10240, 20480, 51200];
const _limitHelp = '接近上限时优先清理最久未用的缓存。已导入和手动下载的漫画会保留。';

Future<void> showLocalStoragePanel(
  BuildContext context,
  LocalStorageService storage, {
  bool parentSettings = false,
}) async {
  if (parentSettings && CNNativeForms.available) {
    await _showStorageSheet(context, storage);
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => _LocalStoragePanel(storage),
  );
}

List<(String, int)> _storageRows(LocalStorageUsage usage) => [
  if (usage.installationBytes case final bytes?) ('应用程序', bytes),
  ('资料库与设置', usage.libraryBytes),
  ('导入的漫画', usage.importedBytes),
  ('应用目录内的漫画下载', usage.offlineBytes),
  ('笔记附件', usage.notesBytes),
];

List<int> _limits(int current) =>
    ({..._limitPresetsMiB, current}.toList()..sort());

Future<bool> _confirmStorageClear(
  BuildContext context,
  StorageCacheKind kind, {
  bool parentSettings = false,
}) => cnConfirm(
  context,
  title: '清理${_cacheLabel(kind)}？',
  message: '需要时会重新生成缓存。已导入或下载的漫画、笔记和阅读记录会保留。',
  confirm: '清理缓存',
  destructive: true,
  parentSettings: parentSettings,
);

Future<({LocalStorageUsage? usage, String? message})> _refreshStorage(
  LocalStorageService storage, {
  StorageCacheKind? clear,
  int? limitMiB,
}) async {
  String? message;
  if (limitMiB != null) {
    try {
      await storage.setAutomaticCacheLimitMiB(limitMiB);
    } catch (_) {
      message = '未能保存缓存上限。';
    }
  }
  if (clear != null) {
    try {
      message = switch (await storage.clearCache(clear)) {
        CacheCleanupResult.cleared => '已清理${_cacheLabel(clear)}。',
        CacheCleanupResult.busy => '缓存正在使用，请稍后重试。',
        CacheCleanupResult.incomplete => '部分缓存未能清理，请重试。',
      };
    } catch (_) {
      message = '未能完成缓存清理，请重试。';
    }
  }
  try {
    return (usage: await storage.measure(), message: message);
  } catch (_) {
    return (usage: null, message: message ?? '暂时无法统计本机存储，请重试。');
  }
}

Future<void> _showStorageSheet(
  BuildContext context,
  LocalStorageService storage,
) async {
  LocalStorageUsage? usage;
  String? message;
  var working = true;
  late final CNNativePanel panel;

  List<Map<String, Object?>> contents() => [
    if (usage case final value?) ...[
      {'type': 'heading', 'label': _formatBytes(value.totalBytes)},
      for (final (label, bytes) in _storageRows(value))
        {'label': '$label  ${_formatBytes(bytes)}'},
    ],
    if (storage.automaticCacheLimitMiB case final limit?) ...[
      {
        'type': 'choice',
        'id': 'cacheLimit',
        'label': '自动缓存上限',
        'value': '$limit',
        'enabled': !working,
        'options': [
          for (final value in _limits(limit))
            {'value': '$value', 'label': _formatLimit(value)},
        ],
      },
      {'label': _limitHelp},
    ],
    if (usage case final value?) ...[
      {
        'type': 'heading',
        'label':
            '可清理缓存  ${_formatBytes(value.cacheBytes.values.fold(0, (a, b) => a + b))}',
      },
      for (final kind in StorageCacheKind.values)
        {
          'type': 'button',
          'id': kind.name,
          'label':
              '清理${_cacheLabel(kind)}…  ${_formatBytes(value.cacheBytes[kind] ?? 0)}',
          'enabled': !working && (value.cacheBytes[kind] ?? 0) > 0,
        },
      if (value.incomplete) {'label': '部分文件未能统计，显示的是已读取的大小。'},
    ],
    if (working) {'label': '正在更新存储占用…', 'busy': true},
    if (message case final status?) {'label': status},
    {'type': 'button', 'id': 'refresh', 'label': '刷新', 'enabled': !working},
  ];

  Future<void> refresh({StorageCacheKind? clear, int? limitMiB}) async {
    final result = await _refreshStorage(
      storage,
      clear: clear,
      limitMiB: limitMiB,
    );
    usage = result.usage ?? usage;
    message = result.message;
    working = false;
    await panel.update(contents());
  }

  panel = CNNativePanel(
    title: _title,
    parentSettings: true,
    items: contents(),
    onAction: (id, value) async {
      if (working) return;
      if (id == 'cacheLimit') {
        final limit = value is String ? int.tryParse(value) : null;
        final current = storage.automaticCacheLimitMiB;
        if (current == null ||
            limit == current ||
            !_limits(current).contains(limit)) {
          return;
        }
        working = true;
        message = null;
        await panel.update(contents());
        await refresh(limitMiB: limit);
        return;
      }
      if (id == 'refresh') {
        working = true;
        message = null;
        await panel.update(contents());
        await refresh();
        return;
      }
      final kind = StorageCacheKind.values
          .where((kind) => kind.name == id)
          .firstOrNull;
      if (kind == null ||
          (usage?.cacheBytes[kind] ?? 0) == 0 ||
          !await _confirmStorageClear(context, kind, parentSettings: true) ||
          !context.mounted) {
        return;
      }
      working = true;
      message = null;
      await panel.update(contents());
      await refresh(clear: kind);
    },
  );
  await Future.wait([panel.show(), refresh()]);
}

class _LocalStoragePanel extends StatefulWidget {
  const _LocalStoragePanel(this.storage);

  final LocalStorageService storage;

  @override
  State<_LocalStoragePanel> createState() => _LocalStoragePanelState();
}

class _LocalStoragePanelState extends State<_LocalStoragePanel> {
  LocalStorageUsage? _usage;
  String? _message;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({StorageCacheKind? clear, int? limitMiB}) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    final result = await _refreshStorage(
      widget.storage,
      clear: clear,
      limitMiB: limitMiB,
    );
    if (!mounted) return;
    setState(() {
      _usage = result.usage ?? _usage;
      _working = false;
      _message = result.message;
    });
  }

  Future<void> _confirmClear(StorageCacheKind kind) async {
    final confirmed = await _confirmStorageClear(context, kind);
    if (mounted && confirmed) await _refresh(clear: kind);
  }

  @override
  Widget build(BuildContext context) {
    final usage = _usage;
    final textTheme = Theme.of(context).textTheme;
    final secondary = CNPalette.of(context).textSecondary;
    return CNDialog(
      title: const Text(_title),
      content: SizedBox(
        width: 450,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (usage != null) ...[
              Text(
                _formatBytes(usage.totalBytes),
                style: textTheme.headlineSmall,
              ),
              Text(
                usage.installationBytes == null
                    ? '本机资料的文件大小'
                    : '应用程序与本机资料的文件大小',
                style: TextStyle(color: secondary),
              ),
              const SizedBox(height: 12),
              for (final (label, bytes) in _storageRows(usage))
                _sizeRow(label, bytes),
              const Divider(height: 24),
            ],
            if (widget.storage.automaticCacheLimitMiB case final limit?) ...[
              _cacheLimit(limit),
              const SizedBox(height: 12),
            ],
            if (usage != null) ...[
              _sizeRow(
                '可清理缓存',
                usage.cacheBytes.values.fold(
                  0,
                  (total, bytes) => total + bytes,
                ),
                labelStyle: textTheme.titleSmall,
              ),
              for (final kind in StorageCacheKind.values)
                _sizeRow(
                  _cacheLabel(kind),
                  usage.cacheBytes[kind] ?? 0,
                  action: TextButton(
                    onPressed: _working || (usage.cacheBytes[kind] ?? 0) == 0
                        ? null
                        : () => _confirmClear(kind),
                    child: const Text('清理…'),
                  ),
                ),
              if (usage.incomplete) const Text('部分文件未能统计，显示的是已读取的大小。'),
            ],
            if (_working) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(semanticsLabel: '正在更新存储占用'),
            ],
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(message)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : _refresh,
          child: const Text('刷新'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    );
  }

  Widget _cacheLimit(int limit) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(child: Text('自动缓存上限')),
          CNDropdownButton<int>(
            key: const ValueKey('automatic-cache-limit'),
            isDense: true,
            value: limit,
            onChanged: _working
                ? null
                : (value) {
                    if (value != null && value != limit) {
                      unawaited(_refresh(limitMiB: value));
                    }
                  },
            items: [
              for (final value in _limits(limit))
                DropdownMenuItem(
                  value: value,
                  child: Text(_formatLimit(value)),
                ),
            ],
          ),
        ],
      ),
      Text(
        _limitHelp,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: CNPalette.of(context).textSecondary,
        ),
      ),
    ],
  );

  Widget _sizeRow(
    String label,
    int bytes, {
    Widget? action,
    TextStyle? labelStyle,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label, style: labelStyle)),
        const SizedBox(width: 12),
        Text(_formatBytes(bytes)),
        if (action != null) ...[const SizedBox(width: 8), action],
      ],
    ),
  );
}

String _cacheLabel(StorageCacheKind kind) => switch (kind) {
  StorageCacheKind.covers => '漫画封面缩略图',
  StorageCacheKind.remoteDocuments => '网盘 PDF／MOBI 缓存',
  StorageCacheKind.remoteRanges => '网盘漫画阅读缓存',
  StorageCacheKind.webPages => '在线漫画页图',
  StorageCacheKind.linkIcons => '作品链接图标',
};

String _formatLimit(int mib) => mib == 0
    ? '不限总量'
    : mib % 1024 == 0
    ? '${mib ~/ 1024} GiB'
    : '$mib MiB';

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  for (final unit in ['KiB', 'MiB', 'GiB']) {
    if (value < 1024) return '${value.toStringAsFixed(1)} $unit';
    value /= 1024;
  }
  return '${value.toStringAsFixed(1)} TiB';
}
