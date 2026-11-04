import 'dart:async';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../sources/sources_controller.dart';

typedef RemoteFolder = ({
  SourceBinding binding,
  DirectoryCrumb folder,
  String displayPath,
});

Future<RemoteFolder?> chooseRemoteFolder(
  BuildContext context, {
  required SourcesController sources,
  required String title,
  required String provider,
  required bool Function(SourceId) accepts,
}) async {
  // This browser is local to Settings. It never changes the media browser's
  // selected account, current directory or pending imports.
  final browser = SourcesController(
    registry: sources.registry,
    catalog: sources.catalog,
    importer: sources.importer,
    describeSources: sources.describeSources,
    accountChanges: sources.accountChanges,
    isRestoring: sources.isRestoring,
  );
  try {
    return await _FolderPicker(browser, title, provider, accepts).show(context);
  } finally {
    browser.dispose();
  }
}

typedef _FolderAction = ({String id, String label, VoidCallback run});

class _FolderPicker {
  _FolderPicker(this.browser, this.title, this.provider, this.accepts);

  final SourcesController browser;
  final String title, provider;
  final bool Function(SourceId) accepts;

  RemoteFolder? get selection {
    final binding = browser.browsingBinding;
    if (binding == null ||
        !accepts(binding.source.id) ||
        (browser.state != DirectoryState.ready &&
            browser.state != DirectoryState.empty)) {
      return null;
    }
    try {
      binding.check();
    } on SourceException {
      return null;
    }
    return (binding: binding, folder: browser.path.last, displayPath: _path);
  }

  String get _path => browser.path.map((crumb) => crumb.name).join(' / ');

  List<_FolderAction> get _accounts => [
    for (final account in browser.sources.where((row) => accepts(row.id)))
      (
        id: 'account:${account.id.value}',
        label: account.name,
        run: () => unawaited(browser.select(account)),
      ),
  ];

  List<_FolderAction> get _folders => [
    for (final entry in browser.entries)
      if (entry.kind == SourceEntryKind.directory)
        (
          id: 'folder:${entry.locator.value}',
          label: entry.name,
          run: () => unawaited(browser.enter(entry)),
        ),
  ];

  List<_FolderAction> get _navigation => [
    if (browser.path.isNotEmpty)
      (id: 'accounts', label: '返回账号列表', run: () => browser.leave(notify: true)),
    if (browser.path.length > 1)
      (
        id: 'up',
        label: '上一级',
        run: () => unawaited(browser.goTo(browser.path.length - 2)),
      ),
    if (browser.path.isNotEmpty && browser.state == DirectoryState.error)
      (id: 'retry', label: '重试', run: () => unawaited(browser.refresh())),
  ];

  String get _heading => browser.path.isEmpty ? '选择$provider账号' : _path;
  String? _status(bool hasItems) {
    if (browser.error case final error?) return error;
    if (browser.path.isEmpty) {
      if (hasItems) return null;
      return browser.restoring
          ? '正在恢复网盘账号…'
          : '请在「数据与账号 → 账号连接」中连接$provider账号。';
    }
    if (browser.state == DirectoryState.loading) return '正在读取文件夹…';
    return hasItems ? null : '此处没有子文件夹。';
  }

  List<_FolderAction> get _items => browser.path.isEmpty ? _accounts : _folders;

  Future<RemoteFolder?> show(BuildContext context) async {
    if (CNNativeForms.available) {
      RemoteFolder? result;
      List<Map<String, Object?>> content() {
        final items = _items;
        return [
          {'type': 'heading', 'label': _heading},
          if (_status(items.isNotEmpty) case final status?) {'label': status},
          for (final action in _navigation)
            {'type': 'button', 'id': action.id, 'label': action.label},
          if (browser.path.isNotEmpty)
            {
              'type': 'button',
              'id': 'choose',
              'label': '使用此文件夹',
              'enabled': selection != null,
            },
          for (final action in items)
            {'type': 'button', 'id': action.id, 'label': action.label},
        ];
      }

      late final CNNativePanel panel;
      panel = CNNativePanel(
        title: title,
        items: content(),
        onAction: (id, _) async {
          if (id == 'choose') {
            if (selection case final chosen?) {
              result = chosen;
              await panel.close('chosen');
            }
            return;
          }
          for (final action in [..._navigation, ..._items]) {
            if (action.id == id) {
              action.run();
              return;
            }
          }
        },
      );
      void refresh() => unawaited(panel.update(content()));
      browser.addListener(refresh);
      try {
        await panel.show();
        return result;
      } finally {
        browser.removeListener(refresh);
      }
    }

    return showDialog<RemoteFolder>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: browser,
        builder: (context, _) {
          final items = _items;
          return CNDialog(
            title: Text(title),
            content: SizedBox(
              width: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_heading, style: Theme.of(context).textTheme.titleSmall),
                  if (_navigation.isNotEmpty)
                    Wrap(
                      children: [
                        for (final action in _navigation)
                          TextButton(
                            onPressed: action.run,
                            child: Text(action.label),
                          ),
                      ],
                    ),
                  if (_status(items.isNotEmpty) case final status?)
                    Text(status),
                  for (final action in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        browser.path.isEmpty
                            ? Icons.cloud_outlined
                            : Icons.folder_outlined,
                      ),
                      title: Text(action.label),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: action.run,
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              if (browser.path.isNotEmpty)
                FilledButton(
                  onPressed: selection == null
                      ? null
                      : () {
                          if (selection case final chosen?) {
                            Navigator.pop(context, chosen);
                          }
                        },
                  child: const Text('使用此文件夹'),
                ),
            ],
          );
        },
      ),
    );
  }
}
