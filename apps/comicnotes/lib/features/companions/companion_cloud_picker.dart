import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import 'companion_storage.dart';
import 'companion_ui.dart';

/// Browsing knows only about sources and file locations, never a database,
/// editorial drafts or publication policy.
class CompanionCloudPicker extends StatefulWidget {
  const CompanionCloudPicker({
    super.key,
    required this.registry,
    required this.extension,
  });
  final SourceRegistry registry;
  final String extension;

  @override
  State<CompanionCloudPicker> createState() => _CompanionCloudPickerState();
}

class _CompanionCloudPickerState extends State<CompanionCloudPicker> {
  StorageSource? _source;
  String _directory = '/';
  final _stack = <String>[];
  List<SourceEntry> _files = const [];
  CancellationController? _request;
  String? _message;

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<void> _load(StorageSource source, String directory) async {
    _request?.cancel();
    final request = CancellationController();
    final binding = SourceBinding(widget.registry, source);
    setState(() {
      _request = request;
      _source = source;
      _directory = directory;
      _files = const [];
      _message = null;
    });
    try {
      binding.check(request.token);
      final files = await source.list(
        BaiduLocator.directory(directory),
        cancellation: request.token,
      );
      binding.check(request.token);
      if (!mounted || !identical(_request, request)) return;
      setState(() {
        _files =
            files
                .where(
                  (file) =>
                      file.kind == SourceEntryKind.directory ||
                      file.name.toLowerCase().endsWith('.${widget.extension}'),
                )
                .toList()
              ..sort((a, b) {
                final folderOrder =
                    (a.kind == SourceEntryKind.directory ? 0 : 1).compareTo(
                      b.kind == SourceEntryKind.directory ? 0 : 1,
                    );
                return folderOrder != 0
                    ? folderOrder
                    : a.name.compareTo(b.name);
              });
      });
    } catch (error) {
      if (mounted && identical(_request, request)) {
        setState(() => _message = companionUserError(error));
      }
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.registry.sources
        .where(
          (source) =>
              CompanionTarget(
                source: source,
                locator: SourceLocator('/'),
                label: '',
              ).baidu !=
              null,
        )
        .toList();
    return CNDialog(
      title: Text(tr('选择同一漫画的百度网盘文件')),
      maxWidth: 720,
      scrollable: false,
      content: SizedBox(
        width: 620,
        height: math.min(500.0, MediaQuery.sizeOf(context).height * .62),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sources.isEmpty) Text(tr('请先连接百度网盘账号。只读账号也可以关联和阅读。')),
            Wrap(
              spacing: 8,
              children: [
                for (final source in sources)
                  ChoiceChip(
                    label: Text(source.displayName),
                    selected: identical(_source, source),
                    onSelected: (_) {
                      _stack.clear();
                      unawaited(_load(source, '/'));
                    },
                  ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  tooltip: tr('上一级'),
                  icon: const Icon(CupertinoIcons.chevron_left, size: 18),
                  onPressed: _stack.isEmpty || _request != null
                      ? null
                      : () => _load(_source!, _stack.removeLast()),
                ),
                Expanded(
                  child: Text(
                    _directory,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (_request != null) const LinearProgressIndicator(),
            if (_message != null) Text(_message!),
            Expanded(
              child: _files.isEmpty && _request == null
                  ? Center(child: Text(tr('此目录没有匹配格式的漫画')))
                  : ListView.builder(
                      itemCount: _files.length,
                      itemBuilder: (context, index) {
                        final file = _files[index];
                        final folder = file.kind == SourceEntryKind.directory;
                        return ListTile(
                          leading: Icon(
                            folder
                                ? CupertinoIcons.folder
                                : CupertinoIcons.book,
                          ),
                          title: Text(
                            file.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: !folder && file.size != null
                              ? Text(companionBytes(file.size!))
                              : null,
                          onTap: _request != null
                              ? null
                              : () {
                                  if (folder) {
                                    final path = file.path;
                                    if (path == null) {
                                      setState(
                                        () => _message = tr('来源没有返回目录路径。'),
                                      );
                                      return;
                                    }
                                    _stack.add(_directory);
                                    unawaited(_load(_source!, path));
                                  } else {
                                    Navigator.pop(
                                      context,
                                      CompanionTarget(
                                        source: _source!,
                                        locator: file.locator,
                                        label: _source!.displayName,
                                      ),
                                    );
                                  }
                                },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
      ],
    );
  }
}
