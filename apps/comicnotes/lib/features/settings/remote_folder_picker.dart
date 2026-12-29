import 'dart:async';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../sources/source_errors.dart';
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
  bool allowCreate = false,
  bool parentSettings = false,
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
    return await _FolderPicker(
      browser,
      title,
      provider,
      accepts,
      allowCreate,
      parentSettings,
    ).show(context);
  } finally {
    browser.dispose();
  }
}

typedef _FolderAction = ({String id, String label, VoidCallback run});

class _FolderPicker {
  _FolderPicker(
    this.browser,
    this.title,
    this.provider,
    this.accepts,
    this.allowCreate,
    this.parentSettings,
  );

  final SourcesController browser;
  final String title, provider;
  final bool Function(SourceId) accepts;
  final bool allowCreate, parentSettings;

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
      (
        id: 'accounts',
        label: tr('返回账号列表'),
        run: () => browser.leave(notify: true),
      ),
    if (browser.path.length > 1)
      (
        id: 'up',
        label: tr('上一级'),
        run: () => unawaited(browser.goTo(browser.path.length - 2)),
      ),
    if (browser.path.isNotEmpty && browser.state == DirectoryState.error)
      (id: 'retry', label: tr('重试'), run: () => unawaited(browser.refresh())),
  ];

  String get _heading => browser.path.isEmpty
      ? trf('选择{provider}账号', {'provider': provider})
      : _path;
  String? _status(bool hasItems) {
    if (browser.error case final error?) return error;
    if (browser.path.isEmpty) {
      if (hasItems) return null;
      return browser.restoring
          ? tr('正在恢复网盘账号…')
          : trf('请在「设置 → 账号」中连接{provider}账号。', {'provider': provider});
    }
    if (browser.state == DirectoryState.loading) return tr('正在读取文件夹…');
    return hasItems ? null : tr('此处没有子文件夹。');
  }

  List<_FolderAction> get _items => browser.path.isEmpty ? _accounts : _folders;

  Future<SourceEntry> _create(
    RemoteFolder current,
    WebDavStorageSource source,
    String name, [
    CancellationToken? cancellation,
  ]) async {
    current.binding.check(cancellation);
    final folder = await source.createFolder(
      current.folder.locator,
      name,
      cancellation: cancellation,
    );
    current.binding.check(cancellation);
    return folder;
  }

  Future<void> _enterCreated(RemoteFolder current, SourceEntry folder) async {
    if (identical(browser.browsingBinding, current.binding) &&
        identical(browser.path.lastOrNull, current.folder)) {
      await browser.enter(folder);
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final current = selection;
    final source = current?.binding.source;
    if (current == null || source is! WebDavStorageSource) return;
    final folder = await showDialog<SourceEntry>(
      context: context,
      builder: (_) => _NewFolderDialog(
        parentPath: current.displayPath,
        create: (name, cancellation) =>
            _create(current, source, name, cancellation),
      ),
    );
    if (folder != null && context.mounted) await _enterCreated(current, folder);
  }

  Future<RemoteFolder?> show(BuildContext context) async {
    if (CNNativeForms.available && (!allowCreate || parentSettings)) {
      RemoteFolder? result;
      String? createError;
      var creating = false;
      List<Map<String, Object?>> content() {
        final items = _items;
        return [
          {'type': 'heading', 'label': _heading},
          if (_status(items.isNotEmpty) case final status?) {'label': status},
          if (createError case final error?) {'label': error},
          if (creating) {'label': tr('正在创建文件夹…'), 'busy': true},
          for (final action in _navigation)
            {
              'type': 'button',
              'id': action.id,
              'label': action.label,
              'enabled': !creating,
            },
          if (browser.path.isNotEmpty)
            {
              'type': 'button',
              'id': 'choose',
              'label': tr('使用此文件夹'),
              'enabled': !creating && selection != null,
            },
          if (allowCreate && selection?.binding.source is WebDavStorageSource)
            {
              'type': 'button',
              'id': 'create',
              'label': tr('新建文件夹…'),
              'enabled': !creating,
            },
          for (final action in items)
            {
              'type': 'button',
              'id': action.id,
              'label': action.label,
              'enabled': !creating,
            },
        ];
      }

      late final CNNativePanel panel;
      panel = CNNativePanel(
        title: title,
        items: content(),
        parentSettings: parentSettings,
        onAction: (id, _) async {
          if (creating) return;
          if (id == 'create') {
            final current = selection;
            final source = current?.binding.source;
            if (current == null || source is! WebDavStorageSource) return;
            creating = true;
            createError = null;
            try {
              final input = await CNNativeForms.show(
                title: tr('新建文件夹'),
                message: current.displayPath,
                submit: tr('创建'),
                fields: [
                  {'id': 'name', 'label': tr('文件夹名称'), 'required': true},
                ],
                parentSettings: parentSettings,
              );
              if (input?['name'] case final String name when context.mounted) {
                await panel.update(content());
                final folder = await _create(current, source, name);
                if (context.mounted) await _enterCreated(current, folder);
              }
            } catch (error) {
              createError = _createFolderError(error);
            } finally {
              creating = false;
              await panel.update(content());
            }
            return;
          }
          if (id == 'choose') {
            if (selection case final chosen?) {
              result = chosen;
              await panel.close('chosen');
            }
            return;
          }
          for (final action in [..._navigation, ..._items]) {
            if (action.id == id) {
              createError = null;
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
          final browsing = browser.path.isNotEmpty;
          final status = _status(items.isNotEmpty);
          final chosen = selection;
          final colors = Theme.of(context).colorScheme;
          final listHeight = (MediaQuery.sizeOf(context).height * .42).clamp(
            120.0,
            256.0,
          );
          return CNDialog(
            title: Text(title),
            scrollable: false,
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (browsing) ...[
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final action in _navigation.where(
                          (action) => action.id != 'retry',
                        ))
                          TextButton.icon(
                            onPressed: action.run,
                            icon: CNSystemSymbol(
                              action.id == 'up' ? 'arrow.up' : 'chevron.left',
                              fallback: action.id == 'up'
                                  ? CupertinoIcons.arrow_up
                                  : CupertinoIcons.chevron_left,
                              size: 15,
                            ),
                            label: Text(action.label),
                          ),
                      ],
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: CNRadius.control,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            CNSystemSymbol(
                              'folder',
                              fallback: CupertinoIcons.folder_open,
                              color: colors.primary,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: _path,
                                child: Text(
                                  _path,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else
                    Text(
                      _heading,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: status != null
                        ? 112
                        : (items.length * 42.0 + 4)
                              .clamp(80, listHeight)
                              .toDouble(),
                    child: status != null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (browser.state ==
                                    DirectoryState.loading) ...[
                                  const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    status,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                                for (final action in _navigation.where(
                                  (action) => action.id == 'retry',
                                ))
                                  TextButton(
                                    onPressed: action.run,
                                    child: Text(action.label),
                                  ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            key: ValueKey(browser.path.lastOrNull?.locator),
                            primary: false,
                            itemCount: items.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              thickness: .5,
                              color: CNPalette.of(
                                context,
                              ).separator.withValues(alpha: .55),
                            ),
                            itemBuilder: (context, index) {
                              final action = items[index];
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                leading: CNSystemSymbol(
                                  browsing ? 'folder' : 'cloud',
                                  fallback: browsing
                                      ? CupertinoIcons.folder
                                      : CupertinoIcons.cloud,
                                  color: colors.primary,
                                  size: 18,
                                ),
                                title: Text(
                                  action.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: CNSystemSymbol(
                                  'chevron.right',
                                  fallback: CupertinoIcons.chevron_right,
                                  size: 13,
                                  color: CNPalette.of(context).textTertiary,
                                ),
                                onTap: action.run,
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              if (allowCreate && browsing)
                TextButton.icon(
                  onPressed: chosen?.binding.source is WebDavStorageSource
                      ? () => _createFolder(context)
                      : null,
                  icon: const CNSystemSymbol(
                    'folder.badge.plus',
                    fallback: CupertinoIcons.folder_badge_plus,
                    size: 17,
                  ),
                  label: Text(tr('新建文件夹…')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('取消')),
              ),
              if (browsing)
                FilledButton(
                  onPressed: chosen == null
                      ? null
                      : () => Navigator.pop(context, chosen),
                  child: Text(tr('使用此文件夹')),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.parentPath, required this.create});

  final String parentPath;
  final Future<SourceEntry> Function(String, CancellationToken) create;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

String _createFolderError(Object error) => switch (error) {
  _ when identical(error, WebDavStorageSource.folderAlreadyExists) => tr(
    '此处已有同名文件或文件夹。',
  ),
  SourceException(kind: SourceErrorKind.forbidden) => tr('当前目录无新建权限。'),
  ArgumentError() => tr('请输入单个文件夹名称，不含路径分隔符。'),
  _ => sourceMessage(error),
};

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _form = GlobalKey<FormState>();
  CancellationController? _request;
  String _name = '';
  String? _error;

  Future<void> _submit() async {
    if (_request != null || !_form.currentState!.validate()) return;
    final request = CancellationController();
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      final folder = await widget.create(_name, request.token);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, folder);
      }
    } catch (error) {
      if (!mounted || request.token.isCancelled) return;
      setState(() {
        _request = null;
        _error = _createFolderError(error);
      });
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(tr('新建文件夹')),
    content: SizedBox(
      width: 360,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.parentPath,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            TextFormField(
              autofocus: true,
              readOnly: _request != null,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: tr('文件夹名称'),
                errorText: _error,
              ),
              validator: (name) =>
                  (name?.trim().isEmpty ?? true) ? tr('请输入文件夹名称。') : null,
              onChanged: (name) {
                _name = name;
                if (_error != null) setState(() => _error = null);
              },
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          _request?.cancel();
          Navigator.pop(context);
        },
        child: Text(tr('取消')),
      ),
      FilledButton(
        onPressed: _request == null ? _submit : null,
        child: Text(_request == null ? tr('创建') : tr('正在创建…')),
      ),
    ],
  );
}
