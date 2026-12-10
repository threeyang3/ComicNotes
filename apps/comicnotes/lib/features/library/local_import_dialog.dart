import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoActivityIndicator,
        CupertinoSearchTextField,
        CupertinoSwitch,
        CupertinoCheckbox,
        CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../sources/source_errors.dart';
import 'import_title.dart';
import '../../platform/local_file_access.dart';
import 'local_comic_import.dart';
import 'publication_section.dart';
import 'volume_display_name.dart';

enum LocalOpenMode { readOnly, importAndRead }

Future<LocalOpenMode?> chooseLocalOpenMode(
  BuildContext context, {
  required String path,
}) => showDialog<LocalOpenMode>(
  context: context,
  builder: (context) => CNDialog(
    key: const ValueKey('local-open-mode'),
    title: Text(tr('打开本地漫画')),
    maxWidth: 460,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(p.basename(path), maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 10),
        Text(
          tr('仅打开阅读会开启临时会话，不加入书库或记录阅读历史。加入书库后可保留进度和笔记。'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, LocalOpenMode.readOnly),
        child: Text(tr('仅打开阅读')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, LocalOpenMode.importAndRead),
        child: Text(tr('加入书库并阅读')),
      ),
    ],
  ),
);

Future<LocalDuplicateDecision?> reviewLocalDuplicate(
  BuildContext context,
  LocalDuplicateReview review, {
  required bool readAfterImport,
}) {
  final exact = review.matches
      .where((match) => match.kind == LocalDuplicateKind.identical)
      .toList();
  final matches = exact.isEmpty ? review.matches : exact;
  var selected = matches.first;
  return showDialog<LocalDuplicateDecision>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, update) {
        final entry = selected.entry;
        final reuse =
            selected.canOpenExisting &&
            selected.kind != LocalDuplicateKind.sameSeries &&
            selected.kind != LocalDuplicateKind.samePublication;
        final importInto =
            selected.kind != LocalDuplicateKind.identical ||
            !selected.canOpenExisting;
        return CNDialog(
          title: Text(exact.isEmpty ? tr('可能重复或属于已有系列') : tr('书库中已有相同文件')),
          maxWidth: 600,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                p.basename(review.path),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Text(
                trf('识别为 {name}', {
                  'name': ImportTitle.displayName(
                    review.title.series,
                    review.title.publication,
                    review.title.number,
                  ),
                }),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              for (final match in matches)
                ListTile(
                  dense: true,
                  selected: identical(match, selected),
                  leading: Icon(
                    identical(match, selected)
                        ? CupertinoIcons.check_mark_circled_solid
                        : CupertinoIcons.circle,
                  ),
                  title: Text(
                    volumeDisplayName(
                      match.entry,
                      includeSeries: true,
                      includeVolumeTitle: true,
                    ),
                  ),
                  subtitle: Text(
                    [
                      _duplicateReason(match.kind),
                      ?match.entry.edition,
                      ?match.entry.document.originalFilename,
                    ].join(' · '),
                  ),
                  onTap: () => update(() => selected = match),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            if (exact.isEmpty)
              TextButton(
                onPressed: () => Navigator.pop(
                  context,
                  const LocalDuplicateDecision.importAsNew(),
                ),
                child: Text(tr('按识别结果导入')),
              ),
            if (reuse)
              (importInto ? TextButton.new : FilledButton.new)(
                onPressed: () => Navigator.pop(
                  context,
                  LocalDuplicateDecision.openExisting(entry.document.id),
                ),
                child: Text(readAfterImport ? tr('阅读书库文件') : tr('使用书库文件')),
              ),
            if (importInto)
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  LocalDuplicateDecision.importInto(entry.series.id),
                ),
                child: Text(tr('加入此系列')),
              ),
          ],
        );
      },
    ),
  );
}

String _duplicateReason(LocalDuplicateKind kind) => switch (kind) {
  LocalDuplicateKind.identical => tr('文件相同'),
  LocalDuplicateKind.samePages => tr('页面内容相同'),
  LocalDuplicateKind.sameVolume => tr('同系列、同卷号'),
  LocalDuplicateKind.samePublication => tr('同一册，可加入另一格式或版别'),
  LocalDuplicateKind.sameFilename => tr('文件名相同'),
  LocalDuplicateKind.sameSeries => tr('系列名称匹配'),
};

Future<LocalImportMode?> chooseLocalImportMode(
  BuildContext context, {
  required String filename,
  LocalImportMode initial = LocalImportMode.copy,
}) {
  var mode = initial;
  return showDialog<LocalImportMode>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, update) => CNDialog(
        title: Text(tr('导入方式')),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(filename, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              _ImportModePicker(
                mode: mode,
                onChanged: (next) => update(() => mode = next),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, mode),
            child: Text(tr('导入')),
          ),
        ],
      ),
    ),
  );
}

class _ImportModePicker extends StatelessWidget {
  const _ImportModePicker({required this.mode, this.onChanged});

  final LocalImportMode mode;
  final ValueChanged<LocalImportMode>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CNSegmentedButton<LocalImportMode>(
        segments: [
          ButtonSegment(value: LocalImportMode.copy, label: Text(tr('复制到漫笺'))),
          ButtonSegment(
            value: LocalImportMode.reference,
            label: Text(tr('直接读取原文件')),
          ),
        ],
        selected: {mode},
        onSelectionChanged: onChanged == null
            ? null
            : (values) => onChanged!(values.single),
      ),
      const SizedBox(height: 6),
      Text(
        mode == LocalImportMode.copy
            ? tr('保存一份本机副本，可离线阅读。')
            : Theme.of(context).platform == TargetPlatform.iOS
            ? tr('使用原位置。离线阅读取决于原文件是否已下载。')
            : tr('引用原文件，无需复制。若移动、改名或失去访问权限，可重新关联同一版本。'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

Future<void> showLocalImportDialog(
  BuildContext context, {
  required LocalComicImporter importer,
  String? folder,
  List<String> files = const [],
  String? referenceLease,
  LocalImportMode initialMode = LocalImportMode.copy,
  bool initialRecursive = true,
  bool rescan = false,
  void Function(LocalImportMode mode, bool recursive)? onFolderImported,
  VoidCallback? onChanged,
  ValueChanged<LocalComicImportResult>? onImported,
  bool includeExisting = false,
  PublicationType? initialPublicationType,
  Future<void> Function(String)? onFolderSettings,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _LocalImportDialog(
    importer: importer,
    folder: folder,
    files: files,
    referenceLease: referenceLease,
    initialMode: initialMode,
    initialRecursive: initialRecursive,
    rescan: rescan,
    onFolderImported: onFolderImported,
    onChanged: onChanged,
    onImported: onImported,
    includeExisting: includeExisting,
    initialPublicationType: initialPublicationType,
    onFolderSettings: onFolderSettings,
  ),
);

class _LocalImportDialog extends StatefulWidget {
  const _LocalImportDialog({
    required this.importer,
    this.folder,
    required this.files,
    this.referenceLease,
    required this.initialMode,
    required this.initialRecursive,
    required this.rescan,
    this.onFolderImported,
    this.onChanged,
    this.onImported,
    this.includeExisting = false,
    this.initialPublicationType,
    this.onFolderSettings,
  });
  final LocalComicImporter importer;
  final String? folder;
  final List<String> files;
  final String? referenceLease;
  final LocalImportMode initialMode;
  final bool initialRecursive, rescan;
  final void Function(LocalImportMode, bool)? onFolderImported;
  final VoidCallback? onChanged;
  final ValueChanged<LocalComicImportResult>? onImported;
  final bool includeExisting;
  final PublicationType? initialPublicationType;
  final Future<void> Function(String)? onFolderSettings;
  bool get canReference =>
      referenceLease != null || importer.allowPathReference;
  @override
  State<_LocalImportDialog> createState() => _LocalImportDialogState();
}

class _LocalImportDialogState extends State<_LocalImportDialog> {
  List<LocalImportCandidate> _items = [];
  final _results = <String, String>{};
  final _completed = <String>{};
  CancellationController? _scan;
  late bool _recursive = widget.initialRecursive;
  bool _running = false, _stop = false;
  int _imported = 0, _skipped = 0, _failed = 0;
  String _query = '', _status = '';
  List<String> _issues = [];
  late LocalImportMode _mode = widget.canReference
      ? widget.initialMode
      : LocalImportMode.copy;

  Future<bool> _isReadable(DocumentId id, {LocalImportMode? mode}) =>
      widget.importer.isReadable(
        id,
        mode: widget.canReference && !widget.rescan ? mode ?? _mode : null,
        verifyOriginal: false,
        keepRegisteredBookmarks: widget.rescan,
      );

  Future<LocalImportCandidate> _prepareItem(
    String path, {
    LocalImportCandidate? previous,
    LocalImportMode? mode,
  }) async {
    final known = await widget.importer.findKnownDocument(path);
    final exists = known != null && await _isReadable(known, mode: mode);
    final type = previous == null
        ? widget.initialPublicationType
        : previous.publicationType;
    return LocalImportCandidate(
        path: path,
        title:
            previous?.title ??
            widget.importer.titleForPath(path, publicationType: type),
        existing: exists ? known : null,
      )
      ..publicationType = type
      ..selected = previous?.selected ?? true
      ..manuallyEdited = previous?.manuallyEdited ?? false
      ..seriesManuallyEdited = previous?.seriesManuallyEdited ?? false;
  }

  Future<void> _selectMode(LocalImportMode mode) async {
    if (mode == _mode || _running || _scan != null) return;
    // Recheck the already listed books without walking the provider again.
    final check = CancellationController();
    setState(() {
      _stop = false;
      _scan = check;
    });
    try {
      final items = <LocalImportCandidate>[];
      for (final item in _items) {
        if (check.token.isCancelled || !mounted) return;
        items.add(await _prepareItem(item.path, previous: item, mode: mode));
      }
      if (mounted && !check.token.isCancelled) {
        setState(() {
          _items = items;
          _mode = mode;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _status = tr('无法检查导入方式，请重试。'));
    } finally {
      if (mounted) setState(() => _scan = null);
    }
  }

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
        items.add(await _prepareItem(path));
      }
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) {
        setState(() {
          _items = items;
          _status = tr('部分文件未能检查，请确认访问权限后重新选择。');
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
      _status = tr('正在扫描目录…');
      _items = [];
      _issues = [];
    });
    try {
      final result = await scanLocalComicFolder(
        widget.folder!,
        knownPaths: widget.importer.knownPaths,
        findKnownDocument: widget.importer.findKnownDocument,
        isKnownSeries: widget.importer.isKnownSeries,
        recursive: _recursive,
        isReadable: _isReadable,
        listDirectory: widget.importer.listDirectory,
        cancellation: scan.token,
        onProgress: (value) {
          if (mounted) {
            setState(
              () => _status = trf('已扫描 {dirs} 个目录 · 找到 {files} 本漫画', {
                'dirs': value.directories,
                'files': value.files.length,
              }),
            );
          }
        },
      );
      if (!mounted) return;
      setState(() {
        if (widget.initialPublicationType case final type?) {
          for (final item in result.files) {
            _setPublicationType(item, type);
          }
        }
        _items = result.files;
        _issues = result.issues;
        _status = trf('{state} · {count} 本漫画', {
          'state': result.cancelled ? tr('扫描已停止') : tr('扫描完成'),
          'count': _items.length,
        });
      });
    } catch (_) {
      if (mounted) setState(() => _status = tr('扫描未完成，请检查文件夹权限后重试。'));
    } finally {
      if (mounted) setState(() => _scan = null);
    }
  }

  List<LocalImportCandidate> get _pending => _items
      .where(
        (item) =>
            item.selected &&
            (item.existing == null || widget.includeExisting) &&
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
      setState(() => _status = trf('正在导入 {name}', {'name': item.name}));
      try {
        final result = await widget.importer.importFile(
          item.path,
          hint: item.title,
          overrideTitles: item.manuallyEdited,
          overrideSeries: item.seriesManuallyEdited,
          publicationType: item.publicationType,
          mode: _mode,
          selectionLease: widget.referenceLease,
        );
        _completed.add(item.path);
        if (result.existing) {
          _skipped++;
        } else {
          _imported++;
          if (_imported == 1 && widget.folder != null) {
            widget.onFolderImported?.call(_mode, _recursive);
          }
        }
        _results[item.path] = result.existing ? tr('已在书库中') : tr('已导入');
        widget.onImported?.call(result);
        widget.onChanged?.call();
      } catch (error) {
        _failed++;
        _results[item.path] = switch (error) {
          ComicDocumentException() => error.message,
          SourceException() when _mode == LocalImportMode.reference =>
            sourceMessage(error),
          FileSystemException() when _mode == LocalImportMode.reference => tr(
            '无法读取原文件，请检查文件位置和访问权限',
          ),
          FileSystemException() => tr('无法读取或复制文件，请检查权限和剩余空间'),
          _ => tr('导入失败，可重试此文件'),
        };
      }
      if (mounted) setState(() {});
      await Future<void>.delayed(Duration.zero);
    }
    if (mounted) {
      setState(() {
        _running = false;
        _status = trf('{state} · 已导入 {imported} 本 · 失败 {failed} 次', {
          'state': _stop ? tr('已停止') : tr('本轮完成'),
          'imported': _imported,
          'failed': _failed,
        });
      });
    }
  }

  Future<void> _edit(LocalImportCandidate item) async {
    final values = !CNNativeForms.available
        ? null
        : await CNNativeForms.show(
            title: tr('调整导入名称'),
            fields: [
              {
                'id': 'series',
                'label': tr('系列名称'),
                'value': item.title.series,
                'required': true,
              },
              {
                'id': 'title',
                'label': tr('卷册名称'),
                'value': item.title.publication,
                'required': true,
              },
              {
                'id': 'number',
                'label': tr('卷号（可留空）'),
                'value': item.title.number?.toString() ?? '',
              },
            ],
          ).catchError((Object _) => null);
    if (!mounted) return;
    if (values != null) {
      final raw = (values['number'] as String? ?? '').trim();
      final number = int.tryParse(raw);
      if (raw.isNotEmpty && (number == null || number < 0)) {
        setState(() => _status = tr('卷号应为非负整数，也可以留空'));
        return;
      }
      setState(() {
        item.applyTitleEdit(
          ImportTitle(
            values['series'] as String,
            values['title'] as String,
            number,
            item.title.edition,
          ),
        );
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
      setState(() => item.applyTitleEdit(edited));
    }
  }

  void _setPublicationType(LocalImportCandidate item, PublicationType? type) {
    item.publicationType = type;
    if (!item.manuallyEdited) {
      item.title = widget.importer.titleForPath(
        item.path,
        publicationType: type,
      );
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
        title: Text(
          widget.rescan
              ? tr('重新扫描导入文件夹')
              : widget.folder == null
              ? tr('导入本地漫画')
              : tr('导入本地文件夹'),
        ),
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
                  LocalFileAccess.displayLocation(widget.folder!),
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
                    Text(tr('包含子文件夹')),
                    const Spacer(),
                    if (widget.onFolderSettings != null)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => widget.onFolderSettings!(widget.folder!),
                        child: Text(tr('文件夹设置…')),
                      ),
                  ],
                ),
              ],
              if (widget.canReference)
                _ImportModePicker(
                  mode: _mode,
                  onChanged: busy || _completed.isNotEmpty ? null : _selectMode,
                )
              else
                Text(
                  tr(
                    '根据文件名、父目录和内嵌资料识别卷册；导入时读取 ComicInfo／MangaTag 资料，并为新系列匹配在线资料。',
                  ),
                ),
              const SizedBox(height: 8),
              CupertinoSearchTextField(
                placeholder: tr('筛选文件、系列或卷名'),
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
                      _status.isEmpty
                          ? trf('找到 {count} 本漫画', {'count': _items.length})
                          : _status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!busy && _items.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        final select = visible.any(
                          (item) =>
                              !item.selected &&
                              (item.existing == null || widget.includeExisting),
                        );
                        for (final item in visible) {
                          if (item.existing == null || widget.includeExisting) {
                            item.selected = select;
                          }
                        }
                      }),
                      child: Text(tr('全选／取消')),
                    ),
                ],
              ),
              if (existing + _skipped > 0)
                Text(
                  widget.includeExisting
                      ? trf('{count} 本已在书库中，可复用现有文件', {'count': existing})
                      : trf('{count} 本已在书库中，将自动跳过', {
                          'count': existing + _skipped,
                        }),
                ),
              if (_issues.isNotEmpty)
                Text(
                  trf('{count} 个目录无法读取：{first}', {
                    'count': _issues.length,
                    'first': _issues.first,
                  }),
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
                        _completed.contains(item.path) ||
                        (item.existing != null && !widget.includeExisting);
                    final detail =
                        _results[item.path] ??
                        (item.existing != null
                            ? tr('已在书库中')
                            : LocalFileAccess.displayLocation(
                                p.dirname(item.path),
                              ));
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
                        '${item.name}\n$detail',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (item.existing == null && !done)
                            CNPopupMenuButton<String>(
                              tooltip: tr('内容类型'),
                              enabled: !busy,
                              initialValue:
                                  item.publicationType?.name ?? 'auto',
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'auto',
                                  child: Text(tr('自动识别')),
                                ),
                                for (final section in PublicationSection.values)
                                  PopupMenuItem(
                                    value: section.publicationType.name,
                                    child: Text(section.label),
                                  ),
                              ],
                              onSelected: (value) => setState(
                                () => _setPublicationType(
                                  item,
                                  value == 'auto'
                                      ? null
                                      : PublicationType.values.byName(value),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                child: Text(
                                  PublicationSection.forType(
                                    item.publicationType ??
                                        item.inferredPublicationType,
                                  ).label,
                                ),
                              ),
                            ),
                          IconButton(
                            tooltip: tr('调整导入名称'),
                            icon: const Icon(CupertinoIcons.pencil),
                            onPressed: busy || done || item.existing != null
                                ? null
                                : () => _edit(item),
                          ),
                        ],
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
                      _status = _running ? tr('完成当前文件后停止…') : tr('正在停止扫描…');
                    }),
              child: Text(tr('停止')),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('完成')),
            ),
            FilledButton(
              onPressed: _pending.isEmpty ? null : _run,
              child: Text(trf('导入所选 {count} 本', {'count': _pending.length})),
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
    title: Text(tr('调整导入名称')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: _series,
            decoration: InputDecoration(labelText: tr('系列名称')),
            validator: (value) =>
                value?.trim().isEmpty != false ? tr('请输入系列名称') : null,
            onChanged: (value) => _series = value.trim(),
          ),
          TextFormField(
            initialValue: _title,
            decoration: InputDecoration(labelText: tr('卷册名称')),
            validator: (value) =>
                value?.trim().isEmpty != false ? tr('请输入卷册名称') : null,
            onChanged: (value) => _title = value.trim(),
          ),
          TextFormField(
            initialValue: _number,
            decoration: InputDecoration(labelText: tr('卷号（可留空）')),
            keyboardType: TextInputType.number,
            validator: (value) =>
                value?.trim().isNotEmpty == true &&
                    (int.tryParse(value!) ?? -1) < 0
                ? tr('请输入非负整数')
                : null,
            onChanged: (value) => _number = value.trim(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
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
        child: Text(tr('确定')),
      ),
    ],
  );
}
