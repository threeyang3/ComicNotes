import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../../platform/local_file_access.dart';
import '../editorial/editorial_session.dart';
import 'companion_model.dart';
import 'companion_service.dart';
import 'companion_storage.dart';

Future<void> showCompanionDialog(
  BuildContext context,
  EditorialSession session,
) async {
  final environment = CompanionEnvironment.forCatalog(session.catalog);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => environment == null
        ? CNDialog(
            title: const Text('外挂资料与文件位置'),
            content: const Text('此测试宿主没有装配文件来源服务。请从正常书库打开此功能。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭'),
              ),
            ],
          )
        : CompanionDialog(session: session, environment: environment),
  );
}

class CompanionDialog extends StatefulWidget {
  const CompanionDialog({
    super.key,
    required this.session,
    required this.environment,
  });
  final EditorialSession session;
  final CompanionEnvironment environment;
  @override
  State<CompanionDialog> createState() => _CompanionDialogState();
}

class _CompanionDialogState extends State<CompanionDialog> {
  EditorialSession get session => widget.session;
  CompanionEnvironment get env => widget.environment;
  final _selected = <String>{};
  final _reviewedHeads = <String, Set<String>>{};
  final _paths = <String, String>{};
  final _messages = <String, String>{};
  final _access = LocalFileAccess();
  final _leases = <LocalFileSelection>[];
  CancellationController? _operation;
  Future<void> _running = Future<void>.value();
  String? _message, _progress;
  bool _picking = false;
  bool get busy => _operation != null || _picking;

  @override
  void dispose() {
    _operation?.cancel();
    final selections = [..._leases];
    // Keep a selected folder's security scope until in-flight IO has unwound.
    unawaited(
      _running.whenComplete(() async {
        for (final selection in selections) {
          try {
            await _access.release(selection);
          } catch (_) {}
        }
      }),
    );
    // This picker did not register a Finder inbox. Do not pause the app inbox.
    super.dispose();
  }

  Future<void> _run(Future<void> Function(CancellationToken) body) {
    if (busy) return Future<void>.value();
    final cancellation = CancellationController();
    setState(() {
      _operation = cancellation;
      _message = null;
    });
    final task = () async {
      try {
        await body(cancellation.token);
      } catch (error) {
        if (mounted) setState(() => _message = _safeError(error));
      } finally {
        if (mounted) {
          setState(() {
            _operation = null;
            _progress = null;
          });
        }
      }
    }();
    _running = task;
    return task;
  }

  void _onProgress(String value) {
    if (mounted) setState(() => _progress = value);
  }

  Future<LocalFileSelection?> _pick({bool folder = false}) async {
    if (busy) return null;
    setState(() => _picking = true);
    try {
      return await _access.pick(folder: folder);
    } catch (error) {
      if (mounted) setState(() => _message = _safeError(error));
      return null;
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _authorizeFolder() async {
    final selected = await _pick(folder: true);
    if (selected == null) return;
    if (!mounted) {
      await _access.release(selected);
      return;
    }
    _leases.add(selected);
    setState(() => _message = '已在本窗口内授权所选目录。只会写入明确勾选的漫画旁，不会扫描或改动漫画。');
  }

  Future<void> _linkLocal() async {
    final selected = await _pick();
    if (selected == null) return;
    if (!mounted) {
      await _access.release(selected);
      return;
    }
    _leases.add(selected);
    if (selected.paths.length != 1 ||
        !selected.paths.single.toLowerCase().endsWith(
          '.${session.initialEntry.document.format.name}',
        ) ||
        !env.registry.contains(const SourceId('local'))) {
      setState(() => _message = '请选择一份与当前卷册相同的漫画文件。');
      return;
    }
    final target = CompanionTarget(
      source: env.registry.require(const SourceId('local')),
      locator: SourceLocator(selected.paths.single),
      label: '本地外部副本',
    );
    await _link(target);
  }

  Future<void> _linkCloud() async {
    final target = await showDialog<CompanionTarget>(
      context: context,
      builder: (_) => _CloudFilePicker(
        environment: env,
        extension: session.initialEntry.document.format.name,
      ),
    );
    if (target != null && mounted) await _link(target);
  }

  Future<void> _link(CompanionTarget target) async {
    final yes = await _confirm(
      '核验并关联副本？',
      '会完整核验候选文件；首次还需要核验一个已有副本。可能需要传输整本漫画。'
          '验证一致后只增加文件位置，不新建文档、不迁移或覆盖笔记。',
    );
    if (!yes || !mounted) return;
    await _run((token) async {
      await env.link(session, target, token, progress: _onProgress);
      if (mounted) {
        setState(() => _message = '已关联到原有书库文档。阅读进度、页面身份、笔记与整理记录保持原样。');
      }
    });
  }

  Future<void> _read(CompanionTarget target) => _run((token) async {
    final result = await env.read(
      session,
      target,
      token,
      progress: _onProgress,
    );
    if (!mounted) return;
    _paths[target.key] = result.file.location.path;
    _reviewedHeads[target.key] = result.bundle.headIds;
    if (result.bundle.heads.isEmpty) {
      setState(() => _message = '该漫画旁没有漫笺外挂资料。MangaTag 兼容资料仍由原有读取路径处理。');
      return;
    }
    final choice = await showDialog<_ImportChoice>(
      context: context,
      builder: (_) => _CompanionReview(session: session, read: result),
    );
    if (choice == null || !mounted) return;
    await env.adopt(
      session,
      result,
      choice.snapshot,
      choice.fields,
      choice.chapters,
      token,
    );
    if (mounted) {
      setState(() => _message = '已载入整理草稿，可撤销；请返回编辑器核对并保存到书库。');
    }
  });

  Future<void> _importFile() async {
    final selected = await _pick();
    if (selected == null) return;
    if (!mounted) {
      await _access.release(selected);
      return;
    }
    _leases.add(selected);
    if (selected.paths.length != 1) {
      setState(() => _message = '请选择一份漫笺外挂 JSON。');
      return;
    }
    await _run((token) async {
      final path = selected.paths.single;
      if (!path.toLowerCase().endsWith('.json') ||
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw StateError('请选择普通 JSON 文件，不会跟随符号链接。');
      }
      final input = await File(path).open();
      late String text;
      try {
        if (await input.length() > companionMaxBytes) {
          throw StateError('外挂 JSON 超过 8 MiB。');
        }
        final bytes = await input.read(companionMaxBytes + 1);
        if (bytes.length > companionMaxBytes) {
          throw StateError('外挂 JSON 超过 8 MiB。');
        }
        text = utf8.decode(bytes);
      } finally {
        await input.close();
      }
      final result = await env.readDetached(
        session,
        text,
        token,
        progress: _onProgress,
      );
      if (!mounted) return;
      final choice = await showDialog<_ImportChoice>(
        context: context,
        builder: (_) => _CompanionReview(session: session, read: result),
      );
      if (choice == null || !mounted) return;
      await env.adopt(
        session,
        result,
        choice.snapshot,
        choice.fields,
        choice.chapters,
        token,
      );
      if (mounted) setState(() => _message = '外挂文件已核验并载入草稿；请返回编辑器保存。');
    });
  }

  Future<void> _publish() async {
    if (session.dirty) {
      setState(() => _message = '请先返回编辑器保存到书库，再写入外挂资料。');
      return;
    }
    final targets = env
        .targets(session)
        .where((t) => _selected.contains(t.key))
        .toList();
    if (targets.isEmpty) return;
    var previewed = false;
    await _run((token) async {
      for (final target in targets) {
        final location = await env.previewLocation(session, target, token);
        _paths[target.key] = location.path;
      }
      previewed = true;
    });
    if (!mounted || !previewed) return;
    var resolve = false;
    final reviewed = targets.any(
      (t) => _reviewedHeads[t.key]?.isNotEmpty == true,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => CNDialog(
          title: const Text('写入外挂资料，不改动漫画'),
          content: SizedBox(
            width: 560,
            height: math.min(420.0, MediaQuery.sizeOf(context).height * .55),
            child: ListView(
              children: [
                Text(
                  '将写出已保存的公开元数据与 ${session.history.current.chapters.length} 项目录。'
                  '不包含笔记、评分、阅读进度或账号。公开字段中的文字与链接仍请自行核对。',
                ),
                const SizedBox(height: 12),
                for (final target in targets)
                  ListTile(
                    dense: true,
                    title: Text(target.label),
                    subtitle: Text(
                      _paths[target.key] ??
                          (target.local
                              ? target.locator.value
                              : '将用文件 ID 查询实际同目录位置'),
                    ),
                  ),
                const Text(
                  '首次建立「漫画完整文件名.manjian.json」，更新采用同目录的摘要命名修订。'
                  '已有侧车不会被覆盖。每个修订是完整快照；恢复时读取整个修订集合。',
                ),
                if (reviewed)
                  CheckboxListTile(
                    value: resolve,
                    onChanged: (value) => change(() => resolve = value == true),
                    title: const Text('用已保存的书库内容更新已查看的外挂修订／解决分叉'),
                    subtitle: const Text(
                      '会以当前书库选择为准，仅确认本窗口已查看的那些修订；新到达的修改会再次阻止发布。',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('核验并写入所选位置'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run((token) async {
      for (final target in targets) {
        token.throwIfCancelled();
        try {
          final message = await env.publish(
            session,
            target,
            token,
            resolutionHeads: resolve ? _reviewedHeads[target.key] : null,
            expectedPath: _paths[target.key],
            progress: _onProgress,
          );
          if (mounted) setState(() => _messages[target.key] = message);
        } catch (error) {
          token.throwIfCancelled();
          if (mounted) {
            setState(() => _messages[target.key] = _safeError(error));
          }
        }
      }
    });
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final current = session.documentIsCurrent;
    final disabled = busy || !current;
    final targets = env.targets(session);
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _operation?.cancel();
      },
      child: CNDialog(
        title: const Text('外挂资料与文件位置'),
        maxWidth: 900,
        content: SizedBox(
          width: 800,
          height: math.min(620.0, MediaQuery.sizeOf(context).height * .7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!current) const Text('书库记录已移除或文件版本变化，请返回编辑器重新打开。'),
              Text(
                session.dirty
                    ? '有未保存草稿：可读取比较，写出前请先保存到书库。'
                    : '书库内容已保存；外挂资料按文件位置单独发布。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  TextButton.icon(
                    onPressed: disabled ? null : _linkCloud,
                    icon: const Icon(Icons.cloud_outlined),
                    label: const Text('关联百度网盘副本'),
                  ),
                  TextButton.icon(
                    onPressed: disabled ? null : _linkLocal,
                    icon: const Icon(Icons.link),
                    label: const Text('关联本地副本'),
                  ),
                  TextButton(
                    onPressed: disabled ? null : _authorizeFolder,
                    child: const Text('授权本地文件夹…'),
                  ),
                  TextButton(
                    onPressed: disabled ? null : _importFile,
                    child: const Text('导入外挂文件…'),
                  ),
                ],
              ),
              if (busy) const LinearProgressIndicator(),
              if (_progress != null)
                Text(_progress!, style: Theme.of(context).textTheme.bodySmall),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_message!),
                ),
              const Divider(),
              Expanded(
                child: ListView(
                  children: [
                    if (targets.isEmpty) const Text('没有已连接的本地或百度网盘位置。请先恢复来源。'),
                    for (final target in targets) _targetCard(target),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (busy)
            TextButton(
              onPressed: () => _operation?.cancel(),
              child: const Text('取消当前任务'),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('返回编辑器'),
          ),
          FilledButton.icon(
            onPressed: disabled || session.dirty || _selected.isEmpty
                ? null
                : _publish,
            icon: const Icon(Icons.save_outlined),
            label: const Text('写入所选位置'),
          ),
        ],
      ),
    );
  }

  Widget _targetCard(CompanionTarget target) {
    final latest = env.journal.latest(session.id, target);
    final lastState = latest == null
        ? '未发布外挂资料'
        : latest.state == 'verified'
        ? latest.libraryRevision == session.state.revision
              ? '上次已发布并回读验证'
              : '书库已更新，外挂待更新'
        : latest.state == 'conflict'
        ? '修订冲突，待比较'
        : '上次结果待核对／可重试';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(target.label),
              subtitle: Text(
                _paths[target.key] ??
                    (target.local
                        ? target.locator.value
                        : '文件 ID：${target.locator.value}'),
              ),
              value: _selected.contains(target.key),
              onChanged: busy || !target.writable
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selected.add(target.key);
                      } else {
                        _selected.remove(target.key);
                      }
                    }),
            ),
            Text(
              target.writable ? lastState : '$lastState · 当前连接只读',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (latest != null)
              Text(
                '最近记录：${latest.updatedAt.toLocal()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (_messages[target.key] case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(message),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: busy ? null : () => _read(target),
                  child: const Text('核验、读取与比较'),
                ),
                if (latest != null &&
                    latest.state != 'verified' &&
                    target.writable)
                  TextButton(
                    onPressed: busy || session.dirty
                        ? null
                        : () => _run((token) async {
                            final message = await env.retry(
                              session,
                              target,
                              latest,
                              token,
                              progress: _onProgress,
                            );
                            if (mounted) {
                              setState(() => _messages[target.key] = message);
                            }
                          }),
                    child: const Text('核对／重试上次发布'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportChoice {
  const _ImportChoice(this.snapshot, this.fields, this.chapters);
  final ManjianCompanion snapshot;
  final Set<EditorialField> fields;
  final bool chapters;
}

class _CompanionReview extends StatefulWidget {
  const _CompanionReview({required this.session, required this.read});
  final EditorialSession session;
  final VerifiedCompanionRead read;
  @override
  State<_CompanionReview> createState() => _CompanionReviewState();
}

class _CompanionReviewState extends State<_CompanionReview> {
  ManjianCompanion? _head;
  final _fields = <EditorialField>{};
  bool _chapters = false;
  @override
  void initState() {
    super.initState();
    if (widget.read.bundle.heads.length == 1) {
      _choose(widget.read.bundle.heads.single);
    }
  }

  void _choose(ManjianCompanion head) {
    _head = head;
    _fields.clear();
    _chapters = false;
    // Nothing is selected implicitly: a shared field may have been explicitly
    // cleared outside this editor, where its protection is not in this draft.
  }

  @override
  Widget build(BuildContext context) {
    final head = _head;
    return CNDialog(
      title: const Text('比较外挂资料与书库'),
      maxWidth: 800,
      content: SizedBox(
        width: 680,
        height: math.min(540.0, MediaQuery.sizeOf(context).height * .62),
        child: ListView(
          children: [
            Text(
              widget.read.bundle.hasConflicts
                  ? '存在多个并发修订。逐个查看，不会按时间挑选胜者。'
                  : '内容身份已校验。选择字段仅载入草稿，不立即覆盖书库。',
            ),
            const SizedBox(height: 12),
            for (final candidate in widget.read.bundle.heads)
              ListTile(
                selected: head?.revision == candidate.revision,
                leading: Icon(
                  head?.revision == candidate.revision
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text('修订 ${candidate.revision.substring(0, 12)}'),
                subtitle: Text(
                  '${candidate.content.metadata.length} 个字段 · '
                  '${candidate.content.chapters.length} 项目录',
                ),
                onTap: () => setState(() => _choose(candidate)),
              ),
            if (head != null) ...[
              const Divider(),
              for (final entry in head.content.metadata.entries)
                CheckboxListTile(
                  value: _fields.contains(entry.key),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _fields.add(entry.key);
                    } else {
                      _fields.remove(entry.key);
                    }
                  }),
                  title: Text(entry.key.label),
                  subtitle: Text(
                    '书库：${widget.session.displayedFields[entry.key] ?? '空'}\n'
                    '外挂：${entry.value ?? '（明确清空）'}',
                    maxLines: 8,
                  ),
                ),
              const Divider(),
              CheckboxListTile(
                value: _chapters,
                onChanged: (value) => setState(() => _chapters = value == true),
                title: const Text('采用这份目录设置（替换当前目录设置）'),
                subtitle: Text(
                  head.content.overridesChapters
                      ? '${head.content.chapters.length} 项人工目录；空目录表示明确清空。'
                      : '该快照选择跟随文件原生目录，不是清空原文件目录。',
                ),
              ),
              for (final chapter in head.content.chapters.take(80))
                Text('第 ${chapter.pageIndex + 1} 页 · ${chapter.displayTitle}'),
              if (head.content.chapters.length > 80) const Text('此处仅预览前 80 项。'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('仅查看／返回'),
        ),
        FilledButton(
          onPressed: head == null || (_fields.isEmpty && !_chapters)
              ? null
              : () => Navigator.pop(
                  context,
                  _ImportChoice(head, {..._fields}, _chapters),
                ),
          child: const Text('采用所选到草稿'),
        ),
      ],
    );
  }
}

class _CloudFilePicker extends StatefulWidget {
  const _CloudFilePicker({required this.environment, required this.extension});
  final CompanionEnvironment environment;
  final String extension;
  @override
  State<_CloudFilePicker> createState() => _CloudFilePickerState();
}

class _CloudFilePickerState extends State<_CloudFilePicker> {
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
    setState(() {
      _request = request;
      _source = source;
      _directory = directory;
      _files = const [];
      _message = null;
    });
    try {
      final files = await source.list(
        BaiduLocator.directory(directory),
        cancellation: request.token,
      );
      if (!mounted || !identical(_request, request)) return;
      setState(
        () => _files = files
            .where(
              (file) =>
                  file.kind == SourceEntryKind.directory ||
                  file.name.toLowerCase().endsWith('.${widget.extension}'),
            )
            .toList(),
      );
    } catch (error) {
      if (mounted && identical(_request, request)) {
        setState(() => _message = _safeError(error));
      }
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.environment.registry.sources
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
      title: const Text('选择同一漫画的百度网盘文件'),
      maxWidth: 720,
      content: SizedBox(
        width: 620,
        height: math.min(500.0, MediaQuery.sizeOf(context).height * .62),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sources.isEmpty) const Text('请先连接百度网盘账号。只读账号也可以关联和阅读。'),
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
                  tooltip: '上一级',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _stack.isEmpty || _request != null
                      ? null
                      : () => _load(_source!, _stack.removeLast()),
                ),
                Expanded(child: Text(_directory, maxLines: 2)),
              ],
            ),
            if (_request != null) const LinearProgressIndicator(),
            if (_message != null) Text(_message!),
            Expanded(
              child: ListView.builder(
                itemCount: _files.length,
                itemBuilder: (context, index) {
                  final file = _files[index];
                  final folder = file.kind == SourceEntryKind.directory;
                  return ListTile(
                    leading: Icon(
                      folder ? Icons.folder_outlined : Icons.menu_book,
                    ),
                    title: Text(file.name),
                    onTap: _request != null
                        ? null
                        : () {
                            if (folder) {
                              final path = file.path;
                              if (path == null) {
                                setState(() => _message = '来源没有返回目录路径。');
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
          child: const Text('取消'),
        ),
      ],
    );
  }
}

String _safeError(Object error) {
  if (error is SourceException) {
    return '来源操作未完成（${error.kind.name}）。请检查授权或网络；结果可重新核对。';
  }
  if (error is StateError) return error.message.toString();
  if (error is FormatException) return error.message;
  return '操作未完成。未覆盖漫画或已有外挂资料；请检查位置权限后重试。';
}
