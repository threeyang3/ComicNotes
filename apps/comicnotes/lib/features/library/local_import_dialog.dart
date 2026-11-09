import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoActivityIndicator,
        CupertinoSearchTextField,
        CupertinoSwitch,
        CupertinoCheckbox,
        CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'import_title.dart';
import 'local_comic_import.dart';

Future<void> showLocalImportDialog(
  BuildContext context, {
  required LocalComicImporter importer,
  String? folder,
  List<String> files = const [],
  VoidCallback? onChanged,
  Future<void> Function(String)? onFolderSettings,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _LocalImportDialog(
    importer: importer,
    folder: folder,
    files: files,
    onChanged: onChanged,
    onFolderSettings: onFolderSettings,
  ),
);

class _LocalImportDialog extends StatefulWidget {
  const _LocalImportDialog({
    required this.importer,
    this.folder,
    required this.files,
    this.onChanged,
    this.onFolderSettings,
  });
  final LocalComicImporter importer;
  final String? folder;
  final List<String> files;
  final VoidCallback? onChanged;
  final Future<void> Function(String)? onFolderSettings;
  @override
  State<_LocalImportDialog> createState() => _LocalImportDialogState();
}

class _LocalImportDialogState extends State<_LocalImportDialog> {
  List<LocalImportCandidate> _items = [];
  final _results = <String, String>{};
  final _completed = <String>{};
  CancellationController? _scan;
  bool _recursive = true, _running = false, _stop = false;
  int _imported = 0, _skipped = 0, _failed = 0;
  String _query = '', _status = '';
  List<String> _issues = [];

  @override
  void initState() {
    super.initState();
    if (widget.folder != null) {
      _scanFolder();
    } else {
      _loadFiles();
    }
  }

  Future<void> _loadFiles() async {
    _scan = CancellationController();
    final items = <LocalImportCandidate>[];
    try {
      for (final path in widget.files.toSet()) {
        if (!mounted || _scan!.token.isCancelled) break;
        final known =
            widget.importer.knownPaths[normalizedLocalComicPath(path)];
        final exists = known != null && await widget.importer.isReadable(known);
        items.add(
          LocalImportCandidate(
            path: path,
            title: widget.importer.titleForPath(path),
            existing: exists ? known : null,
          ),
        );
      }
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) {
        setState(() {
          _items = items;
          _status = '部分文件未能检查，请确认访问权限后重新选择。';
        });
      }
    } finally {
      if (mounted) setState(() => _scan = null);
    }
  }

  @override
  void dispose() {
    _scan?.cancel();
    _stop = true;
    super.dispose();
  }

  Future<void> _scanFolder() async {
    final scan = _scan = CancellationController();
    setState(() {
      _status = '正在扫描目录…';
      _items = [];
      _issues = [];
    });
    try {
      final result = await scanLocalComicFolder(
        widget.folder!,
        knownPaths: widget.importer.knownPaths,
        isKnownSeries: widget.importer.isKnownSeries,
        recursive: _recursive,
        isReadable: widget.importer.isReadable,
        listDirectory: widget.importer.listDirectory,
        cancellation: scan.token,
        onProgress: (value) {
          if (mounted) {
            setState(
              () => _status =
                  '已扫描 ${value.directories} 个目录 · 找到 ${value.files.length} 本漫画',
            );
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _items = result.files;
        _issues = result.issues;
        _status =
            '${result.cancelled ? '扫描已停止' : '扫描完成'} · ${_items.length} 本漫画';
      });
    } catch (_) {
      if (mounted) setState(() => _status = '扫描未完成，请检查文件夹权限后重试。');
    } finally {
      if (mounted) setState(() => _scan = null);
    }
  }

  List<LocalImportCandidate> get _pending => _items
      .where(
        (item) =>
            item.selected &&
            item.existing == null &&
            !_completed.contains(item.path),
      )
      .toList();

  Future<void> _run() async {
    final selected = _pending;
    setState(() {
      _running = true;
      _stop = false;
    });
    for (final item in selected) {
      if (_stop || !mounted) break;
      setState(() => _status = '正在导入 ${item.name}');
      try {
        final result = await widget.importer.importFile(
          item.path,
          hint: item.title,
          overrideTitles: item.manuallyEdited,
        );
        _completed.add(item.path);
        if (result.existing) {
          _skipped++;
        } else {
          _imported++;
        }
        _results[item.path] = result.existing ? '已在书库中' : '已导入';
        widget.onChanged?.call();
      } catch (error) {
        _failed++;
        _results[item.path] = switch (error) {
          ComicDocumentException() => error.message,
          FileSystemException() => '无法读取或复制文件，请检查权限和剩余空间',
          _ => '导入失败，可重试此文件',
        };
      }
      if (mounted) setState(() {});
      await Future<void>.delayed(Duration.zero);
    }
    if (mounted) {
      setState(() {
        _running = false;
        _status =
            '${_stop ? '已停止' : '本轮完成'} · 已导入 $_imported 本 · 失败 $_failed 次';
      });
    }
  }

  Future<void> _edit(LocalImportCandidate item) async {
    final values = !CNNativeForms.available
        ? null
        : await CNNativeForms.show(
            title: '调整导入名称',
            fields: [
              {
                'id': 'series',
                'label': '系列名称',
                'value': item.title.series,
                'required': true,
              },
              {
                'id': 'title',
                'label': '卷册名称',
                'value': item.title.publication,
                'required': true,
              },
              {
                'id': 'number',
                'label': '卷号（可留空）',
                'value': item.title.number?.toString() ?? '',
              },
            ],
          ).catchError((Object _) => null);
    if (!mounted) return;
    if (values != null) {
      final raw = (values['number'] as String? ?? '').trim();
      final number = int.tryParse(raw);
      if (raw.isNotEmpty && (number == null || number < 0)) {
        setState(() => _status = '卷号应为非负整数，也可以留空');
        return;
      }
      setState(() {
        item.title = ImportTitle(
          values['series'] as String,
          values['title'] as String,
          number,
          item.title.edition,
        );
        item.manuallyEdited = true;
      });
      return;
    }
    // AppKit cancels return null; only unsupported platforms need the Flutter form.
    if (CNNativeForms.available) return;
    final edited = await showDialog<ImportTitle>(
      context: context,
      builder: (_) => _ImportTitleDialog(item.title),
    );
    if (edited != null && mounted) {
      setState(() {
        item.title = edited;
        item.manuallyEdited = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _running || _scan != null;
    final visible = _items
        .where(
          (item) =>
              _query.isEmpty ||
              '${item.name} ${item.title.series} ${item.title.publication}'
                  .toLowerCase()
                  .contains(_query.toLowerCase()),
        )
        .toList();
    final existing = _items.where((item) => item.existing != null).length;
    return PopScope(
      canPop: !busy,
      child: CNDialog(
        title: Text(widget.folder == null ? '导入本地漫画' : '导入本地文件夹'),
        maxWidth: 760,
        scrollable: false,
        content: SizedBox(
          width: 700,
          height: (MediaQuery.sizeOf(context).height * .64).clamp(230.0, 560.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.folder != null) ...[
                Text(
                  widget.folder!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Row(
                  children: [
                    CupertinoSwitch(
                      value: _recursive,
                      onChanged: busy || _completed.isNotEmpty
                          ? null
                          : (value) {
                              _recursive = value;
                              _scanFolder();
                            },
                    ),
                    const SizedBox(width: 8),
                    const Text('包含子文件夹'),
                    const Spacer(),
                    if (widget.onFolderSettings != null)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => widget.onFolderSettings!(widget.folder!),
                        child: const Text('文件夹设置…'),
                      ),
                  ],
                ),
              ],
              const Text(
                '根据文件名、父目录和内嵌资料识别卷册；导入时读取 ComicInfo／MangaTag 资料，并为新系列匹配在线资料。',
              ),
              const SizedBox(height: 8),
              CupertinoSearchTextField(
                placeholder: '筛选文件、系列或卷名',
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (busy) ...[
                    const CupertinoActivityIndicator(),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      _status.isEmpty ? '找到 ${_items.length} 本漫画' : _status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!busy && _items.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        final select = visible.any(
                          (item) => !item.selected && item.existing == null,
                        );
                        for (final item in visible) {
                          if (item.existing == null) item.selected = select;
                        }
                      }),
                      child: const Text('全选／取消'),
                    ),
                ],
              ),
              if (existing + _skipped > 0)
                Text('${existing + _skipped} 本已在书库中，将自动跳过'),
              if (_issues.isNotEmpty)
                Text(
                  '${_issues.length} 个目录无法读取：${_issues.first}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final item = visible[index];
                    final done =
                        _completed.contains(item.path) || item.existing != null;
                    return ListTile(
                      dense: true,
                      leading: CupertinoCheckbox(
                        value: item.selected && !done,
                        onChanged: busy || done
                            ? null
                            : (value) => setState(
                                () => item.selected = value ?? false,
                              ),
                      ),
                      title: Text(
                        '${item.title.series} · ${item.title.publication}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${item.name}\n${_results[item.path] ?? (item.existing != null ? '已在书库中' : p.dirname(item.path))}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        tooltip: '调整导入名称',
                        icon: const Icon(CupertinoIcons.pencil),
                        onPressed: busy || done ? null : () => _edit(item),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (busy)
            TextButton(
              onPressed: _stop
                  ? null
                  : () => setState(() {
                      _stop = true;
                      _scan?.cancel();
                      _status = _running ? '完成当前文件后停止…' : '正在停止扫描…';
                    }),
              child: const Text('停止'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
            FilledButton(
              onPressed: _pending.isEmpty ? null : _run,
              child: Text('导入所选 ${_pending.length} 本'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ImportTitleDialog extends StatefulWidget {
  const _ImportTitleDialog(this.value);
  final ImportTitle value;
  @override
  State<_ImportTitleDialog> createState() => _ImportTitleDialogState();
}

class _ImportTitleDialogState extends State<_ImportTitleDialog> {
  final _form = GlobalKey<FormState>();
  late String _series = widget.value.series, _title = widget.value.publication;
  late String _number = widget.value.number?.toString() ?? '';
  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('调整导入名称'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: _series,
            decoration: const InputDecoration(labelText: '系列名称'),
            validator: (value) =>
                value?.trim().isEmpty != false ? '请输入系列名称' : null,
            onChanged: (value) => _series = value.trim(),
          ),
          TextFormField(
            initialValue: _title,
            decoration: const InputDecoration(labelText: '卷册名称'),
            validator: (value) =>
                value?.trim().isEmpty != false ? '请输入卷册名称' : null,
            onChanged: (value) => _title = value.trim(),
          ),
          TextFormField(
            initialValue: _number,
            decoration: const InputDecoration(labelText: '卷号（可留空）'),
            keyboardType: TextInputType.number,
            validator: (value) =>
                value?.trim().isNotEmpty == true &&
                    (int.tryParse(value!) ?? -1) < 0
                ? '请输入非负整数'
                : null,
            onChanged: (value) => _number = value.trim(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(
              context,
              ImportTitle(
                _series,
                _title,
                int.tryParse(_number),
                widget.value.edition,
              ),
            );
          }
        },
        child: const Text('确定'),
      ),
    ],
  );
}
