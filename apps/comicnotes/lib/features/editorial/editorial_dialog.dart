import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart' show DocumentFormat;
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/mobile_file_transfer.dart';
import '../companions/companion_dialog.dart';
import '../folders/folder_settings_scope.dart';
import '../translation/translation_settings.dart';
import '../translation/translation_settings_scope.dart';
import 'chapter_candidates.dart';
import 'chapter_paste_dialog.dart';
import 'editorial_ocr_panel.dart';
import 'editorial_presentation.dart';
import 'editorial_session.dart';
import 'online_metadata_dialog.dart';

class EditorialResult {
  const EditorialResult({this.saved = false, this.pageIndex});
  final bool saved;
  final int? pageIndex;
}

Future<EditorialResult?> showEditorialDialog(
  BuildContext context,
  EditorialSession session, {
  int pageIndex = 0,
  int quarterTurns = 0,
  bool startInMetadata = false,
  TranslationSettingsStore? translationSettings,
}) => showDialog<EditorialResult>(
  context: context,
  barrierDismissible: false,
  builder: (_) => EditorialDialog(
    session: session,
    pageIndex: pageIndex,
    quarterTurns: quarterTurns,
    startInMetadata: startInMetadata,
    translationSettings:
        translationSettings ??
        TranslationSettingsScope.maybeOf(context) ??
        TranslationSettingsStore.forPreferencesFile(
          FolderSettingsScope.maybeOf(context)?.store.file,
        ),
  ),
);

class EditorialDialog extends StatefulWidget {
  const EditorialDialog({
    super.key,
    required this.session,
    this.pageIndex = 0,
    this.quarterTurns = 0,
    this.startInMetadata = false,
    this.translationSettings,
  });
  final EditorialSession session;
  final int pageIndex, quarterTurns;
  final bool startInMetadata;
  final TranslationSettingsStore? translationSettings;
  @override
  State<EditorialDialog> createState() => _EditorialDialogState();
}

class _EditorialDialogState extends State<EditorialDialog> {
  EditorialSession get session => widget.session;
  final _controllers = <EditorialField, TextEditingController>{};
  final _invalid = <EditorialField, String>{};
  final _selected = <String>{};
  final _candidateSelected = <String>{};
  final _candidates = <ChapterCandidate>[];
  NativeEditorialCapabilities? _capabilities;
  String? _message;
  bool _messageIsError = false;
  bool _busy = false,
      _saved = false,
      _allowPop = false,
      _resolveConflicts = false;
  bool _selectingChapters = false;
  late int _tab = widget.startInMetadata ? 1 : 0;
  bool _exporting = false, _exportCancelled = false;
  bool get _chapterLocked =>
      _busy || !session.canAnchorPages || !session.documentIsCurrent;

  @override
  void initState() {
    super.initState();
    _syncControllers();
    unawaited(_loadCapabilities());
  }

  Future<void> _loadCapabilities() async {
    try {
      final value = await session.native.capabilities();
      if (mounted) setState(() => _capabilities = value);
    } catch (error) {
      _error(error);
    }
  }

  void _syncControllers() {
    final fields = session.displayedFields;
    for (final field in EditorialField.values) {
      (_controllers[field] ??= TextEditingController()).text =
          fields[field] ?? '';
    }
    _invalid.clear();
    _selected.retainAll(session.history.current.chapters.map((c) => c.id));
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _error(Object error) {
    if (mounted) {
      setState(() {
        _message = '$error';
        _messageIsError = true;
      });
    }
  }

  void _info(String message) {
    _message = message;
    _messageIsError = false;
  }

  // Inputs must outlive the departing route's overlay animation.
  Future<T?> _inputDialog<T>(WidgetBuilder builder) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: builder,
    );
    final result = await navigator.push(route);
    await route.completed;
    return result;
  }

  Future<bool> _save() async {
    if (_busy) return false;
    if (_invalid.isNotEmpty) {
      _error('请先修正资料中的无效字段。');
      return false;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await session.save(resolveConflicts: _resolveConflicts);
      if (!mounted) return false;
      setState(() {
        _saved = true;
        _resolveConflicts = false;
        _info('已保存到书库，原文件保持原样。');
        _syncControllers();
      });
      return true;
    } catch (error) {
      try {
        session.saveDraft();
      } catch (_) {}
      _error(error);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close({int? pageIndex}) async {
    if (_busy) return;
    if (session.dirty || _invalid.isNotEmpty) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => CNDialog(
          title: const Text('保留这次整理？'),
          content: const Text('保存草稿仅在本机保留，正式保存后才更新阅读目录与同步内容。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: _invalid.isNotEmpty
                  ? null
                  : () => Navigator.pop(context, 'draft'),
              child: const Text('保留草稿'),
            ),
          ],
        ),
      );
      if (!mounted || action == null) return;
      if (action == 'draft') {
        try {
          session.saveDraft();
        } catch (error) {
          _error(error);
          return;
        }
      }
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    Navigator.pop(
      context,
      EditorialResult(saved: _saved, pageIndex: pageIndex),
    );
  }

  Future<void> _editChapter({
    EditorialChapter? chapter,
    String? title,
    int? page,
    ValueChanged<EditorialChapter>? onEdited,
  }) async {
    if (_chapterLocked) return;
    final name = TextEditingController(text: title ?? chapter?.title ?? '');
    final number = TextEditingController(text: chapter?.number ?? '');
    final location = TextEditingController(
      text: ((page ?? chapter?.pageIndex ?? widget.pageIndex) + 1).toString(),
    );
    final form = GlobalKey<FormState>();
    String? parent = chapter?.parentId;
    try {
      final result = await _inputDialog<bool>(
        (context) => CNDialog(
          title: Text(chapter == null ? '添加章节' : '编辑章节'),
          content: SizedBox(
            width: 460,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('输入章节标题，并指定它在漫画文件中的起始页。'),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: name,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: '章节标题',
                      hintText: '例如：第 1 话 起点',
                    ),
                    maxLength: 256,
                    validator: (value) =>
                        value?.trim().isEmpty != false ? '请输入章节标题' : null,
                  ),
                  TextFormField(
                    controller: location,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: '文件起始页（1–${session.document.pageCount}）',
                      helperText: '文件中的第几张图，不是纸面印刷页码',
                    ),
                    validator: (value) {
                      final n = int.tryParse(value ?? '');
                      return n == null ||
                              n < 1 ||
                              n > session.document.pageCount
                          ? '请输入有效文件页码'
                          : null;
                    },
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: number,
                    decoration: const InputDecoration(
                      labelText: '编号（可留空）',
                      helperText: '标题已有“第 1 话”时通常不需要另填编号',
                    ),
                    maxLength: 64,
                  ),
                  CNDropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: parent ?? '',
                    decoration: const InputDecoration(labelText: '父章节'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('无（顶层章节）')),
                      for (final item in session.history.current.chapters)
                        if (item.id != chapter?.id)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              item.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                    ],
                    onChanged: (value) => parent = value == '' ? null : value,
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      '确定后加入本次草稿；返回主窗口保存到书库才会生效。',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('确定'),
            ),
          ],
        ),
      );
      if (result != true || !mounted || _chapterLocked) return;
      final index = int.parse(location.text) - 1;
      final anchor = session.document.pageAt(index);
      final edited = chapter == null
          ? EditorialChapter.manual(
              title: name.text,
              number: number.text,
              pageIndex: index,
              pageId: anchor.id.value,
              resource: anchor.sourceName,
              parentId: parent,
            )
          : chapter.copyWith(
              title: name.text.trim(),
              number: number.text,
              pageIndex: index,
              pageId: anchor.id.value,
              resource: anchor.sourceName,
              parentId: parent,
              clearParent: parent == null,
            );
      if (onEdited != null) {
        onEdited(edited);
      } else {
        final chapters = [...session.history.current.chapters];
        final existing = chapters.indexWhere((item) => item.id == edited.id);
        if (existing < 0) {
          chapters.add(edited);
        } else {
          chapters[existing] = edited;
        }
        session.replaceChapters(chapters);
        setState(() => _info('章节已加入草稿，请核对起始页后保存到书库。'));
      }
    } catch (error) {
      _error(error);
    } finally {
      name.dispose();
      number.dispose();
      location.dispose();
    }
  }

  void _receiveCandidates(List<ChapterCandidate> candidates) {
    if (!mounted) return;
    final existing = _candidates
        .map((c) => (c.chapter.title, c.chapter.pageId))
        .toSet();
    setState(() {
      for (final candidate in candidates) {
        if (existing.add((candidate.chapter.title, candidate.chapter.pageId))) {
          _candidates.add(candidate);
          if (candidate.pageReviewed) {
            _candidateSelected.add(candidate.chapter.id);
          }
        }
      }
      _tab = 0;
      if (candidates.isEmpty) {
        _info('没有找到明确的章节标题，可用识别文字手工创建。');
      } else {
        _info('找到 ${candidates.length} 个候选，请先核对标题和文件起始页。');
      }
    });
  }

  void _acceptCandidates() {
    if (_chapterLocked) return;
    try {
      final chosen = _candidates
          .where((c) => _candidateSelected.contains(c.chapter.id))
          .toList();
      session.replaceChapters(
        mergeChapterCandidates(session.history.current.chapters, chosen),
      );
      setState(() {
        _candidates.removeWhere(
          (c) => _candidateSelected.contains(c.chapter.id),
        );
        _candidateSelected.clear();
        _info('已加入 ${chosen.length} 个审核后的章节，请保存到书库。');
      });
    } catch (error) {
      _error(error);
    }
  }

  void _moveChapter(EditorialChapter chapter, int delta) {
    if (_chapterLocked) return;
    try {
      final next = [...session.history.current.chapters];
      final index = next.indexWhere((c) => c.id == chapter.id);
      final target = index + delta;
      if (index < 0 || target < 0 || target >= next.length) return;
      next.removeAt(index);
      next.insert(target, chapter);
      setState(() => session.replaceChapters(next));
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _deleteChapters(Set<String> ids) async {
    if (_chapterLocked || ids.isEmpty) return;
    final before = session.history.current;
    final yes = await _confirm(
      '删除 ${ids.length} 个章节？',
      '只从本次目录中移除，不删除漫画页面。保留的子章节会提升为顶层；保存前可以撤销。',
    );
    if (!yes || !mounted || _chapterLocked) return;
    if (!identical(before, session.history.current)) {
      _error('目录已在确认期间改变，请重新选择要删除的章节。');
      return;
    }
    try {
      session.replaceChapters([
        for (final chapter in before.chapters)
          if (!ids.contains(chapter.id))
            ids.contains(chapter.parentId)
                ? chapter.copyWith(clearParent: true)
                : chapter,
      ]);
      setState(() {
        _selected.removeAll(ids);
        _info('章节已从草稿移除；漫画页面保持不变。');
      });
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _useFileChapters() async {
    if (_chapterLocked || !session.canReadImages) return;
    if (await _confirm('恢复文件目录？', '库内的章节修改将被替换为文件目录，保存前可以撤销。') &&
        mounted &&
        !_chapterLocked) {
      setState(() {
        session.useFileChapters();
        _selected.clear();
      });
    }
  }

  void _openChapter(EditorialChapter chapter) {
    if (_chapterLocked) return;
    final page = resolveEditorialPage(chapter, session.document.documentPages);
    if (page == null) {
      _error('页面锚点失效，请重新指定起始页。');
    } else {
      unawaited(_close(pageIndex: page));
    }
  }

  Future<void> _pasteChapters() async {
    if (_chapterLocked) return;
    final result = await showChapterPasteDialog(
      context,
      document: session.document,
      canReadImages: session.canReadImages,
      quarterTurns: widget.quarterTurns,
    );
    if (result == null || !mounted || _chapterLocked) return;
    try {
      final current = session.history.current.chapters;
      final next = mergeChapterCandidates(
        current,
        result.chapters.map((entry) {
          final index = entry.filePage - 1;
          final page = session.document.pageAt(index);
          return ChapterCandidate(
            chapter: EditorialChapter.manual(
              title: entry.title,
              pageIndex: index,
              pageId: page.id.value,
              resource: page.sourceName,
            ),
          );
        }),
      );
      if (next.length > maximumEditorialChapters) {
        throw const FormatException('本卷章节已超过上限，请减少添加数量。');
      }
      final added = next.length - current.length;
      setState(() {
        if (added > 0) session.replaceChapters(next);
        _info(added == 0 ? '目录已有这些章节。' : '已将 $added 个章节加入草稿。');
      });
      if (result.save && session.dirty) {
        if (session.state.hasConflicts && !_resolveConflicts) {
          _error('目录已加入草稿，请先核对并发修订再保存。');
        } else {
          await _save();
        }
      }
    } catch (error) {
      _error(error);
    }
  }

  Widget _chapterTab() {
    final chapters = session.history.current.chapters;
    final locked = _chapterLocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const ValueKey('editorial-add-chapter'),
                onPressed: locked ? null : () => _editChapter(),
                icon: const Icon(CupertinoIcons.plus, size: 16),
                label: const Text('当前页建章节'),
              ),
              TextButton.icon(
                key: const ValueKey('editorial-paste-chapters'),
                onPressed: locked ? null : _pasteChapters,
                icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 16),
                label: const Text('粘贴目录'),
              ),
              TextButton.icon(
                onPressed: locked
                    ? null
                    : () => _receiveCandidates(
                        filenameChapterCandidates(session.document),
                      ),
                icon: const Icon(CupertinoIcons.doc_text_search, size: 16),
                label: const Text('从文件名找候选'),
              ),
              IconButton(
                key: const ValueKey('editorial-select-chapters'),
                tooltip: _selectingChapters ? '退出章节选择' : '选择章节',
                style: CNCompactWindowToolbar.buttonStyle(context),
                isSelected: _selectingChapters,
                onPressed: locked || chapters.isEmpty
                    ? null
                    : () => setState(() {
                        _selectingChapters = !_selectingChapters;
                        _selected.clear();
                      }),
                icon: const Icon(CupertinoIcons.checkmark_circle, size: 18),
              ),
              CNPopupMenuButton<String>(
                tooltip: '更多章节工具',
                enabled: !locked,
                style: CNCompactWindowToolbar.buttonStyle(context),
                icon: const Icon(CupertinoIcons.ellipsis_circle, size: 18),
                onSelected: (value) {
                  if (value == 'file') unawaited(_useFileChapters());
                  if (value == 'ocr') setState(() => _tab = 2);
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'ocr', child: Text('从页面识别目录…')),
                  PopupMenuItem(
                    value: 'file',
                    enabled: session.canReadImages,
                    child: const Text('使用文件目录'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_selectingChapters)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '已选 ${_selected.length} 项',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                TextButton(
                  onPressed: locked
                      ? null
                      : () => setState(() {
                          _selected.clear();
                          _selected.addAll(chapters.map((c) => c.id));
                        }),
                  child: const Text('全选章节'),
                ),
                TextButton(
                  onPressed: locked || _selected.isEmpty
                      ? null
                      : () => setState(() {
                          var number = 1;
                          session.replaceChapters([
                            for (final chapter in chapters)
                              _selected.contains(chapter.id)
                                  ? chapter.copyWith(
                                      number: (number++).toString(),
                                    )
                                  : chapter,
                          ]);
                        }),
                  child: const Text('为所选编号'),
                ),
                TextButton(
                  onPressed: locked || _selected.isEmpty
                      ? null
                      : () => _deleteChapters(Set.of(_selected)),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('删除所选'),
                ),
              ],
            ),
          ),
        Expanded(
          child: CustomScrollView(
            key: const PageStorageKey('editorial-chapters'),
            slivers: [
              SliverToBoxAdapter(
                child: EditorialGuide(
                  key: const ValueKey('editorial-chapter-guide'),
                  title: session.isReflowableEpub
                      ? '文字 EPUB 使用书内目录'
                      : '设置章节起点，保存后用于阅读跳转',
                  message: session.isReflowableEpub
                      ? '请在阅读器中打开目录并跳转到正文位置。这里可以继续编辑书目资料。'
                      : '点击标题或铅笔修改；书本按钮跳转。新增默认从第 ${widget.pageIndex + 1} 页开始，'
                            '可以改成实际起始页。这里使用文件页序，不是印刷页码。',
                  icon: CupertinoIcons.book,
                ),
              ),
              if (!session.canAnchorPages && !session.isReflowableEpub)
                const SliverToBoxAdapter(
                  child: EditorialGuide(
                    title: '暂时不能修改页面位置',
                    message: '当前设备尚未验证页面映射，可继续编辑资料；请先打开或下载原文件，再修改章节与起始页。',
                  ),
                ),
              if (_candidates.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '待审核候选 · ${_candidates.length}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '核对标题与文件起始页后再加入；候选不会自动覆盖人工章节。',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: _candidates.length,
                  itemBuilder: (context, index) {
                    final candidate = _candidates[index];
                    final evidence =
                        candidate.pageReviewed &&
                            candidate.chapter.source == 'ocr-toc'
                        ? candidate.chapter.evidence
                        : null;
                    return CNCheckboxListTile(
                      key: ValueKey('candidate-${candidate.chapter.id}'),
                      dense: true,
                      value: _candidateSelected.contains(candidate.chapter.id),
                      onChanged: locked || !candidate.pageReviewed
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _candidateSelected.add(candidate.chapter.id);
                              } else {
                                _candidateSelected.remove(candidate.chapter.id);
                              }
                            }),
                      title: Text(candidate.chapter.title),
                      subtitle: Text(
                        [
                          candidate.pageReviewed
                              ? '文件第 ${candidate.chapter.pageIndex + 1} 页 · ${editorialChapterSourceLabel(candidate.chapter.source)}'
                              : '印刷页 ${candidate.printedPage} · 起始页待核对',
                          ?evidence,
                        ].join('\n'),
                      ),
                      secondary: IconButton(
                        tooltip: '核对标题与文件页',
                        style: CNCompactWindowToolbar.buttonStyle(context),
                        icon: const Icon(CupertinoIcons.pencil, size: 16),
                        onPressed: locked
                            ? null
                            : () => _editChapter(
                                chapter: candidate.chapter,
                                onEdited: (edited) {
                                  final current = _candidates.indexOf(
                                    candidate,
                                  );
                                  if (current < 0) return;
                                  setState(() {
                                    _candidates[current] = candidate.reviewed(
                                      edited,
                                    );
                                    _candidateSelected.add(edited.id);
                                  });
                                },
                              ),
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: FilledButton(
                        onPressed: locked || _candidateSelected.isEmpty
                            ? null
                            : _acceptCandidates,
                        child: const Text('加入所选候选'),
                      ),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: Divider()),
              ],
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Text(
                    '本卷目录 · ${chapters.length} 个章节',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (chapters.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      '还没有章节。先添加一个起始页，或从文件名、页面文字生成候选。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              SliverList.builder(
                itemCount: chapters.length,
                itemBuilder: (context, index) {
                  final chapter = chapters[index];
                  return EditorialChapterRow(
                    key: ValueKey(chapter.id),
                    chapter: chapter,
                    selecting: _selectingChapters,
                    selected: _selected.contains(chapter.id),
                    onSelected: locked
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _selected.add(chapter.id);
                            } else {
                              _selected.remove(chapter.id);
                            }
                          }),
                    onEdit: locked
                        ? null
                        : () => _editChapter(chapter: chapter),
                    onOpen: locked ? null : () => _openChapter(chapter),
                    onMoveUp: locked || index == 0
                        ? null
                        : () => _moveChapter(chapter, -1),
                    onMoveDown: locked || index == chapters.length - 1
                        ? null
                        : () => _moveChapter(chapter, 1),
                    onDelete: locked
                        ? null
                        : () => _deleteChapters({chapter.id}),
                  );
                },
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
          ),
        ),
      ],
    );
  }

  List<MetadataSuggestion> get _suggestions => [
    ...session.suggestions,
    for (final field in documentEditorialFields(session.document).entries)
      if (field.value?.trim().isNotEmpty == true)
        MetadataSuggestion(field.key, field.value!, '文件内嵌资料'),
  ];

  void _applySuggestion(MetadataSuggestion suggestion) {
    final value = normalizeEditorialValue(suggestion.field, suggestion.value);
    session.history.push(
      session.history.current.copyWith(
        metadata: {
          ...session.history.current.metadata,
          suggestion.field: value,
        },
        provenance: {
          ...session.history.current.provenance,
          suggestion.field:
              suggestion.source +
              (suggestion.url == null ? '' : ' · ${suggestion.url!}'),
        },
      ),
    );
    _controllers[suggestion.field]!.text = value ?? '';
    _invalid.remove(suggestion.field);
  }

  void _fillMissing() {
    if (_busy || !session.documentIsCurrent) return;
    var count = 0;
    try {
      for (final suggestion in _suggestions) {
        if (session.history.current.metadata.containsKey(suggestion.field) ||
            (session.displayedFields[suggestion.field]?.trim().isNotEmpty ??
                false)) {
          continue;
        }
        _applySuggestion(suggestion);
        count++;
      }
      setState(() => _info('已补入 $count 个空白字段，请核对后保存。'));
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _onlineMetadata() async {
    if (_busy || !session.documentIsCurrent) return;
    if (_invalid.isNotEmpty) {
      _error('请先修正资料中的无效字段。');
      return;
    }
    final accepted = await _inputDialog<OnlineMetadataReviewResult>(
      (_) => OnlineMetadataReviewDialog(session: session),
    );
    if (accepted != null && mounted) {
      setState(() {
        _syncControllers();
        if (accepted == OnlineMetadataReviewResult.saved) {
          _saved = true;
          _info('匹配资料已保存到书库。');
        } else {
          _info('已将在线候选加入整理草稿。');
        }
      });
    }
  }

  Future<void> _companions() async {
    if (_busy || _invalid.isNotEmpty || !session.documentIsCurrent) return;
    try {
      await showCompanionDialog(context, session);
      if (mounted) {
        setState(() {
          _syncControllers();
          if (session.dirty) {
            _tab = 1;
            _info('外挂资料已载入草稿，请核对后保存到书库。');
          }
        });
      }
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _sourceDifferences() async {
    final suggestions = _suggestions;
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('来源差异'),
        scrollable: false,
        content: SizedBox(
          width: 620,
          height: 440,
          child: ListView(
            children: [
              if (suggestions.isEmpty)
                const Text('当前没有已缓存的资料候选。可先在线匹配本卷，或在系列资料中关联来源。'),
              for (final suggestion in suggestions)
                ListTile(
                  title: Text(
                    '${suggestion.field.label} · ${suggestion.source}',
                  ),
                  subtitle: SelectableText(
                    [
                      '当前：${session.displayedFields[suggestion.field] ?? '空'}',
                      '候选：${suggestion.value}',
                      if (suggestion.url != null) '来源：${suggestion.url!}',
                    ].join('\n'),
                  ),
                  trailing: TextButton(
                    onPressed: _busy || !session.documentIsCurrent
                        ? null
                        : () {
                            try {
                              setState(() => _applySuggestion(suggestion));
                              Navigator.pop(context);
                            } catch (error) {
                              _error(error);
                            }
                          },
                    child: const Text('采用'),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Widget _metadataTab() {
    final locked = _busy || !session.documentIsCurrent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilledButton.icon(
                  onPressed: locked ? null : _onlineMetadata,
                  icon: const Icon(CupertinoIcons.doc_text_search, size: 17),
                  label: const Text('在线匹配单本资料'),
                ),
                const SizedBox(width: 6),
                TextButton.icon(
                  onPressed: locked ? null : _fillMissing,
                  icon: const Icon(CupertinoIcons.plus_circle, size: 16),
                  label: const Text('补全缺失资料'),
                ),
                TextButton(
                  onPressed: locked ? null : _sourceDifferences,
                  child: const Text('查看来源差异'),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            key: const PageStorageKey('editorial-fields'),
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              const EditorialGuide(
                title: '先匹配资料，再逐项核对',
                message:
                    '在线匹配会先给出候选，不会直接保存。“补全缺失资料”只用文件或缓存中的候选，'
                    '不会覆盖已有值与明确清空的字段。',
                icon: CupertinoIcons.doc_text_search,
              ),
              for (final group in editorialFieldGroups) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        group.description,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: CNPalette.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                _metadataFields(group.fields, locked: locked),
                const Divider(height: 16),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _metadataFields(List<EditorialField> fields, {required bool locked}) =>
      LayoutBuilder(
        builder: (context, constraints) {
          const multiline = {
            EditorialField.summary,
            EditorialField.seriesSummary,
            EditorialField.aliases,
            EditorialField.sourceLinks,
          };
          final paired = constraints.maxWidth >= 620;
          final columnWidth = paired
              ? (constraints.maxWidth - 12) / 2
              : constraints.maxWidth;
          return Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Wrap(
              spacing: 12,
              runSpacing: 14,
              children: [
                for (final field in fields)
                  SizedBox(
                    width: multiline.contains(field)
                        ? constraints.maxWidth
                        : columnWidth,
                    child: _metadataField(
                      field,
                      locked: locked,
                      multiline: multiline.contains(field),
                    ),
                  ),
              ],
            ),
          );
        },
      );

  Widget _metadataField(
    EditorialField field, {
    required bool locked,
    required bool multiline,
  }) {
    void change(String value) {
      try {
        session.setField(field, value);
        setState(() => _invalid.remove(field));
      } catch (error) {
        setState(() => _invalid[field] = '$error');
      }
    }

    if (field == EditorialField.readingDirection) {
      final current = _controllers[field]!.text;
      return CNDropdownButtonFormField<String>(
        key: const ValueKey('editorial-reading-direction'),
        initialValue: current,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: field.label,
          errorText: _invalid[field],
          helperText: '留空不指定新的阅读方向',
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          const DropdownMenuItem(value: '', child: Text('未指定')),
          const DropdownMenuItem(
            value: 'rightToLeft',
            child: Text('从右向左（日漫常用）'),
          ),
          const DropdownMenuItem(value: 'leftToRight', child: Text('从左向右')),
          if (!const {'', 'rightToLeft', 'leftToRight'}.contains(current))
            DropdownMenuItem(
              value: current,
              enabled: false,
              child: Text(
                '未识别的原值：$current',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: locked
            ? null
            : (value) {
                if (value == null) return;
                _controllers[field]!.text = value;
                change(value);
              },
      );
    }
    return TextField(
      key: ValueKey('editorial-field-${field.name}'),
      controller: _controllers[field],
      enabled: !locked,
      minLines: 1,
      maxLines: multiline ? 5 : 1,
      decoration: InputDecoration(
        labelText: field.label,
        errorText: _invalid[field],
        helperText:
            const {
              EditorialField.releaseDate,
              EditorialField.japaneseReleaseDate,
              EditorialField.japaneseEbookReleaseDate,
            }.contains(field)
            ? 'YYYY-MM-DD；不要填连载开始日期'
            : const {
                EditorialField.language,
                EditorialField.originalLanguage,
              }.contains(field)
            ? '例如 ja（日语）、zh-Hant（繁中）、zh-Hans（简中）'
            : null,
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: change,
    );
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(title),
          content: Text(message),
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

  String _summaryValue(String? value) {
    final text = value ?? '（明确清空）';
    return text.length > 800 ? '${text.substring(0, 800)}…' : text;
  }

  Widget _contentSummary(EditorialContent content, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      for (final field in content.metadata.entries)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(
            '${field.key.label}：${_summaryValue(field.value)}',
          ),
        ),
      const SizedBox(height: 10),
      Text('${content.chapters.length} 个章节'),
      for (final chapter in content.chapters.take(60))
        Text(
          '${chapter.pageIndex + 1} · ${chapter.displayTitle}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      if (content.chapters.length > 60)
        const Text('这里只显示前 60 项，完整修订可导出为 JSON。'),
    ],
  );

  Future<void> _restoreDraft() async {
    if (!session.documentIsCurrent) {
      _error('书库记录已移除或文件版本已变化，请关闭后重新打开。');
      return;
    }
    final draft = session.catalog.editorialDraft(session.id);
    if (draft == null) return;
    final stale = draft.baseRevision != session.state.revision;
    if (stale) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => CNDialog(
          title: const Text('比较旧草稿与当前修订'),
          scrollable: false,
          content: SizedBox(
            width: 640,
            height: 440,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('这份草稿早于当前已保存修订。确认载入后，你仍可编辑或撤销；正式保存会采用你最终确认的内容。'),
                  const SizedBox(height: 12),
                  _contentSummary(session.history.current, '当前内容'),
                  const Divider(),
                  _contentSummary(draft.content, '旧草稿'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留当前内容'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认载入旧草稿'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    try {
      final latest = session.catalog.editorialDraft(session.id);
      if (latest == null ||
          latest.baseRevision != draft.baseRevision ||
          jsonEncode(latest.content.toJson()) !=
              jsonEncode(draft.content.toJson())) {
        throw StateError('草稿在比较期间发生变化，请重新打开比较。');
      }
      session.restoreDraft(acceptStaleBase: stale);
      setState(() {
        _syncControllers();
        _info('已载入本机草稿，请核对后保存。');
      });
    } catch (error) {
      _error(error);
    }
  }

  bool get _canExportCopy =>
      session.localPath != null &&
      session.canReadImages &&
      switch (session.initialEntry.document.format) {
        DocumentFormat.cbz => _capabilities?.cbzCopy == true,
        DocumentFormat.pdf => _capabilities?.pdfCopy == true,
        DocumentFormat.epub => _capabilities?.epubCopy == true,
        _ => false,
      };

  Future<bool> _previewCopy(DocumentFormat format) async {
    final cbz = format == DocumentFormat.cbz;
    final formatLabel = format.name.toUpperCase();
    final content = session.history.current;
    final fields = cbz
        ? content.metadata.entries
              .where(
                (entry) =>
                    comicInfoWriteFields({entry.key: entry.value}).isNotEmpty,
              )
              .toList()
        : const <MapEntry<EditorialField, String?>>[];
    final omitted = cbz
        ? content.metadata.keys.where(
            (field) =>
                comicInfoWriteFields({field: content.metadata[field]}).isEmpty,
          )
        : const <EditorialField>[];
    return await showDialog<bool>(
          context: context,
          builder: (context) => CNDialog(
            title: Text('预览 $formatLabel 新副本'),
            scrollable: false,
            content: SizedBox(
              width: 640,
              height: 440,
              child: ListView(
                children: [
                  Text(
                    cbz
                        ? '原件和书库关联保持原样。新副本保留原图字节、阅读顺序及未修改的资料。'
                        : '原件和书库关联保持原样。新副本保留阅读顺序并写入文件目录，卷册资料将写入兼容侧车。',
                  ),
                  const SizedBox(height: 12),
                  if (cbz && fields.isEmpty) const Text('没有待写入的资料字段。'),
                  for (final field in fields)
                    ListTile(
                      title: Text(field.key.label),
                      subtitle: Text(
                        '文件原值：${documentEditorialFields(session.document)[field.key] ?? '空'}\n新副本：${field.value ?? '（清空）'}',
                      ),
                    ),
                  const Divider(),
                  Text(
                    content.overridesChapters
                        ? '将替换为下列已审核章节：'
                        : cbz
                        ? '保留文件原有目录。'
                        : '请先核对并添加章节，再生成带目录的新副本。',
                  ),
                  if (content.overridesChapters)
                    for (final chapter in content.chapters.take(100))
                      Text(
                        '${_chapterPageLabel(chapter)} · ${chapter.displayTitle}',
                      ),
                  if (content.chapters.length > 100)
                    const Text('这里只列出前 100 项，全部章节可在编辑器中检查。'),
                  if (omitted.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        '这些扩展字段保留在书库及完整 JSON：${omitted.map((field) => field.label).join('、')}',
                      ),
                    ),
                  const SizedBox(height: 12),
                  const Text('如目录包含层级或文件结构不能安全保留，将停止写入并提示导出 JSON。'),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: cbz || content.overridesChapters
                    ? () => Navigator.pop(context, true)
                    : null,
                child: const Text('生成并校验新副本'),
              ),
            ],
          ),
        ) ==
        true;
  }

  String _chapterPageLabel(EditorialChapter chapter) {
    final page = resolveEditorialPage(chapter, session.document.documentPages);
    return page == null ? '锚点待修复' : '第 ${page + 1} 页';
  }

  Future<void> _reviewConflicts() async {
    final head = await showDialog<EditorialRevision>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('比较并发修订'),
        scrollable: false,
        content: SizedBox(
          width: 620,
          height: 440,
          child: ListView(
            children: [
              const Text('先选择一个版本作为编辑起点。正式保存时才将本次结果设为确认版本。可先导出 JSON 保留全部冲突内容。'),
              for (final head in session.state.heads)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: CNSurfaceCard(
                    padding: EdgeInsets.zero,
                    child: ExpansionTile(
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: Text(head.updatedAt.toLocal().toString()),
                      subtitle: Text(
                        '${head.content.chapters.length} 个章节 · ${head.content.metadata.length} 个资料字段',
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: _contentSummary(head.content, '修订内容'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context, head),
                          child: const Text('以此版本继续编辑'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('暂不处理'),
          ),
        ],
      ),
    );
    if (head == null || !mounted) return;
    if (!await _confirm('确认修订起点', '保存时将把当前全部并发修订合并为你接下来确认的内容，是否继续？') ||
        !mounted) {
      return;
    }
    setState(() {
      session.history.push(head.content);
      _resolveConflicts = true;
      _syncControllers();
    });
  }

  Future<void> _export(String format) async {
    if (_busy || _invalid.isNotEmpty) return;
    final documentFormat = session.initialEntry.document.format;
    final formatLabel = documentFormat.name.toUpperCase();
    if (format == 'copy' && !await _previewCopy(documentFormat)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _exporting = true;
      _exportCancelled = false;
      _message = null;
    });
    try {
      String? output;
      if (format == 'copy') {
        final directory = await getDirectoryPath(
          confirmButtonText: '导出 $formatLabel 与侧车',
        );
        if (!mounted || _exportCancelled) return;
        if (directory != null) {
          output = await session.publishCopyPair(
            directory,
            isCurrent: () => mounted && !_exportCancelled,
          );
        }
      } else if (format == 'original-mangatag') {
        output = await session.writeMangaTagBesideOriginal(
          isCurrent: () => mounted && !_exportCancelled,
        );
      } else {
        final text = format == 'mangatag'
            ? await session.mangaTagJSON(
                isCurrent: () => mounted && !_exportCancelled,
              )
            : session.exportJSON();
        if (!mounted || _exportCancelled) return;
        final name = format == 'mangatag'
            ? 'comic.mangatag.json'
            : 'comic-editorial.json';
        if (usesAndroidDocuments) {
          if (utf8.encode(text).length > 4 * 1024 * 1024) {
            throw const FormatException('JSON 超过 4 MiB，请减少单次导出范围。');
          }
          output = await const MethodChannel(
            'comicnotes/android-files',
          ).invokeMethod<String>('exportText', {'name': name, 'text': text});
        } else if (Platform.isWindows) {
          final bytes = utf8.encode(text);
          if (bytes.length > 4 * 1024 * 1024) {
            throw const FormatException('JSON 超过 4 MiB，请减少单次导出范围。');
          }
          final destination = await getSaveLocation(
            suggestedName: name,
            acceptedTypeGroups: const [
              XTypeGroup(label: 'JSON', extensions: ['json']),
            ],
          );
          if (!mounted || _exportCancelled) return;
          if (destination != null) {
            await File(destination.path).writeAsBytes(bytes, flush: true);
            output = destination.path;
          }
        } else {
          output = await session.native.exportJSON(text, name: name);
        }
      }
      if (mounted) {
        setState(
          () => _info(
            output == null
                ? '已取消导出。'
                : format == 'copy'
                ? '已导出 $formatLabel 和侧车：$output'
                : '已导出：$output',
          ),
        );
      }
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _exporting = false;
        });
      }
    }
  }

  Future<void> _importProposal() async {
    final controller = TextEditingController();
    try {
      final yes = await _inputDialog<bool>(
        (context) => CNDialog(
          title: const Text('导入整理提案'),
          content: SizedBox(
            width: 620,
            child: TextField(
              controller: controller,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: '粘贴漫笺整理 JSON（最多 8 MiB）',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('载入草稿'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      final proposal = session.reviewProposal(controller.text);
      final stale = proposal.revision != session.state.revision;
      if (stale) {
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => CNDialog(
            title: const Text('比较旧提案与当前修订'),
            scrollable: false,
            content: SizedBox(
              width: 640,
              height: 440,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('提案生成后书库已有新修订，请比较差异，再决定是否以旧提案继续编辑。'),
                    const SizedBox(height: 12),
                    _contentSummary(session.history.current, '当前内容'),
                    const Divider(),
                    _contentSummary(proposal.content, '提案内容'),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('保留当前内容'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确认载入旧提案'),
              ),
            ],
          ),
        );
        if (accepted != true || !mounted) return;
      }
      session.loadProposal(controller.text, acceptStaleBase: stale);
      setState(_syncControllers);
    } catch (error) {
      _error(error);
    } finally {
      controller.dispose();
    }
  }

  Widget _tabs() {
    final palette = CNPalette.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: palette.separator),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final item in const [
                  (0, CupertinoIcons.book, '章节'),
                  (1, CupertinoIcons.doc_text, '资料'),
                  (2, CupertinoIcons.viewfinder, '文字识别'),
                ])
                  ChoiceChip(
                    key: ValueKey('editorial-tab-${item.$1}'),
                    label: Text(item.$3),
                    avatar: Icon(item.$2, size: 16),
                    showCheckmark: false,
                    selected: _tab == item.$1,
                    backgroundColor: Colors.transparent,
                    selectedColor: palette.selected,
                    side: BorderSide.none,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      color: _tab == item.$1
                          ? palette.accent
                          : palette.textSecondary,
                      fontWeight: _tab == item.$1
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _tab = item.$1),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: '撤销',
          style: CNCompactWindowToolbar.buttonStyle(context),
          icon: const Icon(CupertinoIcons.arrow_uturn_left, size: 17),
          onPressed: _busy || !session.history.canUndo
              ? null
              : () => setState(() {
                  session.history.undo();
                  _syncControllers();
                  _message = null;
                }),
        ),
        IconButton(
          tooltip: '重做',
          style: CNCompactWindowToolbar.buttonStyle(context),
          icon: const Icon(CupertinoIcons.arrow_uturn_right, size: 17),
          onPressed: _busy || !session.history.canRedo
              ? null
              : () => setState(() {
                  session.history.redo();
                  _syncControllers();
                  _message = null;
                }),
        ),
        TextButton.icon(
          key: const ValueKey('editorial-help'),
          onPressed: _busy
              ? null
              : () => showEditorialHelp(context, section: _tab),
          icon: const Icon(CupertinoIcons.question_circle, size: 16),
          label: const Text('使用说明'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = session.documentIsCurrent;
    final draft = current ? session.catalog.editorialDraft(session.id) : null;
    final palette = CNPalette.of(context);
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: CNDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '整理章节与资料 · ${session.initialEntry.publication.title}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Text(
              '${session.dirty || _invalid.isNotEmpty
                  ? '有未保存修改'
                  : _saved
                  ? '已保存到书库'
                  : '尚无未保存修改'} · '
              '保存到书库，不覆盖漫画原件',
              key: const ValueKey('editorial-save-status'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
        maxWidth: 1040,
        scrollable: false,
        content: SizedBox(
          width: 980,
          height: 620,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tabs(),
              if (draft != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy ? null : _restoreDraft,
                    child: const Text('恢复草稿'),
                  ),
                ),
              if (!current)
                _notice('书库记录已移除或文件版本已变化，请关闭后重新打开；当前内容不会写入其他版本。', error: true),
              if (session.state.hasConflicts)
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _resolveConflicts
                          ? '已选择修订起点，请核对后保存。'
                          : '存在并发修订，原始内容均已保留。',
                    ),
                    TextButton(
                      onPressed: _busy ? null : _reviewConflicts,
                      child: const Text('比较与确认'),
                    ),
                  ],
                ),
              if (_message != null) _notice(_message!, error: _messageIsError),
              if (!const {
                'cbz',
                'epub',
              }.contains(session.initialEntry.document.format.name))
                _notice(
                  '此格式的扩展资料与人工目录目前仅保存在本机，可导出完整 JSON。系列、卷名和版本沿用原有组织同步。',
                  error: false,
                ),
              if (_busy) const LinearProgressIndicator(),
              const Divider(height: 12),
              Expanded(
                child: switch (_tab) {
                  0 => _chapterTab(),
                  1 => _metadataTab(),
                  _ =>
                    session.canReadImages
                        ? EditorialOcrPanel(
                            session: session,
                            pageIndex: widget.pageIndex,
                            quarterTurns: widget.quarterTurns,
                            translationSettings: widget.translationSettings,
                            onCandidates: _receiveCandidates,
                            onUseText: (text, page) =>
                                _editChapter(title: text, page: page),
                          )
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                session.isReflowableEpub
                                    ? '文字 EPUB 可以在阅读器中直接选中并复制正文，无需识别页面图片。'
                                    : '请先连接来源并打开原文件，再识别页面文字。\n目前仍可在“章节”和“资料”中手动整理。',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                },
              ),
            ],
          ),
        ),
        actions: [
          if (_exporting)
            TextButton(
              onPressed: () {
                _exportCancelled = true;
                unawaited(
                  session.native.cancel().catchError(
                    (Object error) => _error(error),
                  ),
                );
              },
              child: const Text('取消当前任务'),
            ),
          CNPopupMenuButton<String>(
            tooltip: '导入与导出',
            enabled: !_busy && _invalid.isEmpty && current,
            onSelected: (value) => switch (value) {
              'import' => _importProposal(),
              'companions' => _companions(),
              _ => _export(value),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'companions',
                child: Text('外挂资料与文件位置…'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'json', child: Text('导出完整整理 JSON…')),
              if (session.localPath != null)
                const PopupMenuItem(value: 'mangatag', child: Text('导出兼容侧车…')),
              if (session.localPath != null && session.readable)
                const PopupMenuItem(
                  value: 'original-mangatag',
                  child: Text('在原文件旁写入 .mangatag.json…'),
                ),
              if (_canExportCopy)
                PopupMenuItem(
                  value: 'copy',
                  child: Text(
                    '预览并导出 ${session.initialEntry.document.format.name.toUpperCase()} 新副本…',
                  ),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'import', child: Text('导入整理提案…')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.square_arrow_up,
                    size: 16,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  const Text('导入与导出'),
                  const SizedBox(width: 4),
                  const Icon(CupertinoIcons.chevron_down, size: 10),
                ],
              ),
            ),
          ),
          TextButton(onPressed: _busy ? null : _close, child: const Text('关闭')),
          FilledButton(
            onPressed:
                _busy ||
                    !current ||
                    _invalid.isNotEmpty ||
                    session.state.hasConflicts && !_resolveConflicts
                ? null
                : _save,
            child: const Text('保存到书库'),
          ),
        ],
      ),
    );
  }

  Widget _notice(String text, {required bool error}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 64),
      child: SingleChildScrollView(
        child: Semantics(
          liveRegion: true,
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: error
                  ? Theme.of(context).colorScheme.error
                  : CNPalette.of(context).textSecondary,
            ),
          ),
        ),
      ),
    ),
  );
}
