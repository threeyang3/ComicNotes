import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../../platform/local_file_access.dart';
import '../../platform/mobile_file_transfer.dart';
import '../editorial/editorial_session.dart';
import 'companion_cloud_picker.dart';
import 'companion_model.dart';
import 'companion_review_dialog.dart';
import 'companion_service.dart';
import 'companion_storage.dart';
import 'companion_ui.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
            title: Text(tr('外挂资料与文件位置')),
            content: Text(tr('此测试宿主没有装配文件来源服务。请从正常书库打开此功能。')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('关闭')),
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
  bool get _supported => const {
    DocumentFormat.cbz,
    DocumentFormat.epub,
  }.contains(session.initialEntry.document.format);

  @override
  void dispose() {
    _operation?.cancel();
    final selections = [..._leases];
    unawaited(
      _running.whenComplete(() async {
        for (final selection in selections) {
          try {
            await _access.release(selection);
          } catch (_) {
            /* Scope cleanup. */
          }
        }
      }),
    );
    // This picker does not own the application's Finder inbox/channel handler.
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
        if (mounted) setState(() => _message = companionUserError(error));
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
    if (mounted && value != _progress) setState(() => _progress = value);
  }

  Future<LocalFileSelection?> _pick({bool folder = false}) async {
    if (busy) return null;
    setState(() => _picking = true);
    try {
      return await _access.pick(folder: folder);
    } catch (error) {
      if (mounted) setState(() => _message = companionUserError(error));
      return null;
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<bool> _retain(LocalFileSelection? selection) async {
    if (selection == null) return false;
    if (!mounted) {
      await _access.release(selection);
      return false;
    }
    _leases.add(selection);
    return true;
  }

  Future<void> _authorizeFolder() async {
    if (!await _retain(await _pick(folder: true))) return;
    setState(() => _message = tr('已在本窗口内授权所选目录。只会写入勾选的漫画旁，不扫描或改动漫画。'));
  }

  Future<void> _linkLocal() async {
    final selection = await _pick();
    if (!await _retain(selection)) return;
    if (selection!.paths.length != 1 ||
        !selection.paths.single.toLowerCase().endsWith(
          '.${session.initialEntry.document.format.name}',
        ) ||
        !env.registry.contains(const SourceId('local'))) {
      setState(() => _message = tr('请选择一份与当前卷册同格式的漫画文件。'));
      return;
    }
    await _link(
      CompanionTarget(
        source: env.registry.require(const SourceId('local')),
        locator: SourceLocator(selection.paths.single),
        label: tr('本地外部副本'),
      ),
    );
  }

  Future<void> _linkCloud() async {
    final target = await showDialog<CompanionTarget>(
      context: context,
      builder: (_) => CompanionCloudPicker(
        registry: env.registry,
        extension: session.initialEntry.document.format.name,
      ),
    );
    if (target != null && mounted) await _link(target);
  }

  Future<void> _link(CompanionTarget target) async {
    CompanionLinkReview? review;
    await _run((token) async {
      review = await env.previewLink(
        session,
        target,
        token,
        progress: _onProgress,
      );
    });
    final checked = review;
    if (!mounted || checked == null) return;
    final file = checked.file;
    final yes = await _confirm(
      tr('抽样相符，关联为同一漫画？'),
      trf(
        '{path}\n\n大小：{fileSize}\n修改时间：{toLocal}\n候选读取预算：{sampledBytes} · {sampleRequests} 次读取\n\n文件大小、页面索引和前 {firstPageDigestsLength} 页内容相符。这不是整文件一致证明，后续未抽样页面仍可能不同。确认后沿用原文档及阅读记录，不合并另一条已有书目。',
        {
          'path': file.location.path,
          'fileSize': companionBytes(file.identity.fileSize!),
          'toLocal': file.location.bookStat.modifiedAt?.toLocal() ?? '来源未提供',
          'sampledBytes': companionBytes(file.sampledBytes),
          'sampleRequests': file.sampleRequests,
          'firstPageDigestsLength': file.identity.firstPageDigests.length,
        },
      ),
    );
    if (!yes || !mounted) return;
    await _run((token) async {
      await env.confirmLink(session, checked, token);
      if (mounted) {
        setState(() => _message = tr('已按确认的抽样结果关联。原文档、进度、笔记和目录保持不变。'));
      }
    });
  }

  Future<void> _review(
    VerifiedCompanionRead result,
    CancellationToken token,
  ) async {
    if (!mounted) return;
    if (result.bundle.heads.isEmpty) {
      setState(() => _message = tr('该漫画旁没有漫笺外挂资料。MangaTag 兼容资料仍沿用原读取路径。'));
      return;
    }
    final choice = await showDialog<CompanionImportChoice>(
      context: context,
      builder: (_) => CompanionReviewDialog(session: session, read: result),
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
    if (mounted) setState(() => _message = tr('已载入可撤销草稿，请返回编辑器核对并保存到书库。'));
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
    await _review(result, token);
  });

  Future<void> _importFile() async {
    final selection = await _pick();
    if (!await _retain(selection)) return;
    if (selection!.paths.length != 1) {
      setState(() => _message = tr('请选择一份漫笺外挂 JSON。'));
      return;
    }
    await _run((token) async {
      final path = selection.paths.single;
      if (!path.toLowerCase().endsWith('.json')) {
        throw FormatException(tr('请选择漫笺外挂 JSON。'));
      }
      final bytes = await _access.readSmallFile(path, companionMaxBytes);
      if (bytes == null) throw StateError(tr('外挂 JSON 超过 8 MiB。'));
      final result = await env.readDetached(
        session,
        utf8.decode(bytes),
        token,
        progress: _onProgress,
      );
      await _review(result, token);
    });
  }

  Future<void> _publish() async {
    if (session.dirty) {
      setState(() => _message = tr('请先返回编辑器保存到书库，再写入外挂资料。'));
      return;
    }
    final targets = env
        .targets(session)
        .where((target) => _selected.contains(target.key))
        .toList();
    if (targets.isEmpty) return;
    var previewed = false;
    await _run((token) async {
      for (final target in targets) {
        _paths[target.key] = (await env.previewLocation(
          session,
          target,
          token,
        )).path;
      }
      previewed = true;
    });
    if (!mounted || !previewed) return;
    var resolve = false;
    final reviewed = targets.any(
      (target) => _reviewedHeads[target.key]?.isNotEmpty == true,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => CNDialog(
          title: Text(tr('写入外挂资料，不改动漫画')),
          content: SizedBox(
            width: 560,
            height: math.min(420.0, MediaQuery.sizeOf(context).height * .55),
            child: ListView(
              children: [
                const CompanionPolicyNotice(),
                const SizedBox(height: 12),
                Text(
                  trf(
                    '写出已保存元数据与 {chaptersLength} 项目录。不包含私人笔记、评分、进度或账号；公开文字和链接请自行核对。',
                    {'chaptersLength': session.history.current.chapters.length},
                  ),
                ),
                for (final target in targets)
                  ListTile(
                    dense: true,
                    title: Text(target.label),
                    subtitle: Text(_paths[target.key]!),
                  ),
                Text(tr('首次建立 .manjian.json；更新写入同目录的新修订文件，不覆盖旧文件。')),
                if (reviewed)
                  CheckboxListTile(
                    value: resolve,
                    onChanged: (value) => change(() => resolve = value == true),
                    title: Text(tr('使用已保存书库内容更新已查看修订／解决分叉')),
                    subtitle: Text(tr('只确认本窗口已经查看的修订；新到达的修改会再次阻止发布。')),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('抽样核验并写入')),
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
            setState(() => _messages[target.key] = companionUserError(error));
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
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('确认关联')),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final current = session.documentIsCurrent;
    final disabled = busy || !current || !_supported;
    final targets = env.targets(session);
    final fileActionsMenu = CNTheme.usesDesktopControls(context)
        ? CNPopupMenuButton<String>.new
        : PopupMenuButton<String>.new;
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _operation?.cancel();
      },
      child: CNDialog(
        title: Text(tr('外挂资料与文件位置')),
        maxWidth: 900,
        content: SizedBox(
          width: 800,
          height: math.min(620.0, MediaQuery.sizeOf(context).height * .7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                session.dirty
                    ? tr('有未保存草稿 · 写出前先保存到书库')
                    : tr('书库已保存 · 各文件位置独立发布'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: disabled ? null : _linkCloud,
                    icon: const CNSystemSymbol(
                      'cloud',
                      fallback: CupertinoIcons.cloud,
                      size: 16,
                    ),
                    label: Text(tr('关联百度网盘副本')),
                  ),
                  if (!usesAndroidDocuments)
                    TextButton.icon(
                      onPressed: disabled ? null : _linkLocal,
                      icon: const CNSystemSymbol(
                        'link',
                        fallback: CupertinoIcons.link,
                        size: 16,
                      ),
                      label: Text(tr('关联本地副本')),
                    ),
                  fileActionsMenu(
                    tooltip: tr('更多文件操作'),
                    enabled: !disabled,
                    onSelected: (value) => value == 'authorize'
                        ? _authorizeFolder()
                        : _importFile(),
                    itemBuilder: (_) => [
                      if (!usesAndroidDocuments)
                        PopupMenuItem(
                          value: 'authorize',
                          child: Text(tr('授权本地文件夹…')),
                        ),
                      PopupMenuItem(
                        value: 'import',
                        child: Text(tr('导入外挂文件…')),
                      ),
                    ],
                    icon: const CNSystemSymbol(
                      'ellipsis',
                      fallback: CupertinoIcons.ellipsis,
                      size: 18,
                    ),
                  ),
                ],
              ),
              if (busy) const LinearProgressIndicator(),
              if (_progress != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    _progress!,
                    maxLines: 2,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const Divider(),
              Expanded(
                child: ListView(
                  children: [
                    const CompanionPolicyNotice(),
                    const SizedBox(height: 12),
                    if (!current) Text(tr('书库记录已移除或版本变化，请重新打开。')),
                    if (!_supported) Text(tr('此格式暂无有界前两页核验，相关操作已停用，不会下载整本。')),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SelectableText(_message!),
                      ),
                    if (targets.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(tr('没有已连接的位置。可先关联本地或百度网盘副本。')),
                      ),
                    for (final target in targets) _targetCard(target, disabled),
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
              child: Text(tr('取消当前任务')),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(tr('返回编辑器')),
          ),
          FilledButton.icon(
            onPressed: disabled || session.dirty || _selected.isEmpty
                ? null
                : _publish,
            icon: const CNSystemSymbol(
              'square.and.arrow.down',
              fallback: CupertinoIcons.square_arrow_down,
              size: 16,
            ),
            label: Text(
              trf('写入 {_selectedLength} 个位置', {
                '_selectedLength': _selected.length,
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _targetCard(CompanionTarget target, bool disabled) {
    final latest = env.journal.latest(session.id, target);
    final pending =
        latest != null && latest.libraryRevision != session.state.revision;
    final state = !target.writable
        ? tr('只读')
        : latest == null
        ? tr('未发布')
        : latest.state == 'conflict'
        ? tr('待解决冲突')
        : latest.state != 'verified'
        ? tr('待核对结果')
        : pending
        ? tr('待更新')
        : tr('外挂已回读');
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CNSurfaceCard(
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
                        : trf('文件 ID：{locatorValue}', {
                            'locatorValue': target.locator.value,
                          })),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              secondary: CNSystemSymbol(
                target.local ? 'folder' : 'cloud',
                fallback: target.local
                    ? CupertinoIcons.folder
                    : CupertinoIcons.cloud,
                size: 18,
              ),
              value: _selected.contains(target.key),
              onChanged: disabled || !target.writable
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selected.add(target.key);
                      } else {
                        _selected.remove(target.key);
                      }
                    }),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CNBadge(
                  label: state,
                  color: latest?.state == 'conflict'
                      ? colors.error
                      : CNPalette.of(context).textSecondary,
                ),
                if (latest != null)
                  Text(
                    trf('最近记录：{toLocal}', {
                      'toLocal': latest.updatedAt.toLocal(),
                    }),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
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
                  onPressed: disabled ? null : () => _read(target),
                  child: Text(tr('抽样、读取与比较')),
                ),
                if (latest != null &&
                    latest.state != 'verified' &&
                    target.writable)
                  TextButton(
                    onPressed: disabled || session.dirty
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
                    child: Text(tr('核对／重试')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
