import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chapter_candidates.dart';
import 'editorial_ocr_panel.dart';
import 'editorial_session.dart';
import 'online_metadata_dialog.dart';
import '../companions/companion_dialog.dart';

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
}) => showDialog<EditorialResult>(
  context: context,
  barrierDismissible: false,
  builder: (context) => EditorialDialog(
    session: session,
    pageIndex: pageIndex,
    quarterTurns: quarterTurns,
  ),
);

class EditorialDialog extends StatefulWidget {
  const EditorialDialog({
    super.key,
    required this.session,
    this.pageIndex = 0,
    this.quarterTurns = 0,
  });
  final EditorialSession session;
  final int pageIndex, quarterTurns;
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
  bool _busy = false,
      _saved = false,
      _allowPop = false,
      _resolveConflicts = false;
  int _tab = 0;
  bool _exporting = false, _exportCancelled = false;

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
      if (mounted) setState(() => _message = '$error');
    }
  }

  void _syncControllers() {
    final fields = session.displayedFields;
    for (final field in EditorialField.values) {
      (_controllers[field] ??= TextEditingController()).text =
          fields[field] ?? '';
    }
    _invalid.clear();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _error(Object error) {
    if (mounted) setState(() => _message = '$error');
  }

  /// A popped route is still mounted during its reverse animation. Keep input
  /// controllers alive until the route's overlay entries have been removed.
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
        _message = '已保存到书库，原文件保持原样。';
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
    if (!session.canAnchorPages) return;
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
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: name,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: '章节标题'),
                      maxLength: 256,
                      validator: (value) =>
                          value?.trim().isEmpty != false ? '请输入章节标题' : null,
                    ),
                    TextFormField(
                      controller: number,
                      decoration: const InputDecoration(labelText: '编号（可留空）'),
                      maxLength: 64,
                    ),
                    TextFormField(
                      controller: location,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: '文件起始页（1–${session.document.pageCount}）',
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
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: parent ?? '',
                      decoration: const InputDecoration(labelText: '父章节'),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('无（顶层章节）'),
                        ),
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
                        '这里使用文件页序，不是纸面印刷页码。',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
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
      if (result != true || !mounted) return;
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
        setState(() {});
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
      _message = candidates.isEmpty ? '没有找到明确的章节标题，可用识别文字手工创建。' : null;
    });
  }

  void _acceptCandidates() {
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
      });
    } catch (error) {
      _error(error);
    }
  }

  Widget _chapterTab() {
    final chapters = session.history.current.chapters;
    final locked = _busy || !session.canAnchorPages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: locked ? null : () => _editChapter(),
                icon: const Icon(Icons.add),
                label: const Text('当前页建章节'),
              ),
              TextButton(
                onPressed: locked
                    ? null
                    : () => _receiveCandidates(
                        filenameChapterCandidates(session.document),
                      ),
                child: const Text('从文件名找候选'),
              ),
              TextButton(
                onPressed: locked || _selected.isEmpty
                    ? null
                    : () {
                        var i = 1;
                        session.replaceChapters([
                          for (final chapter in chapters)
                            _selected.contains(chapter.id)
                                ? chapter.copyWith(number: (i++).toString())
                                : chapter,
                        ]);
                        setState(() {});
                      },
                child: const Text('为所选编号'),
              ),
              TextButton(
                onPressed: locked || _selected.isEmpty
                    ? null
                    : () {
                        // Deleting a parent explicitly promotes its retained children.
                        session.replaceChapters([
                          for (final chapter in chapters)
                            if (!_selected.contains(chapter.id))
                              _selected.contains(chapter.parentId)
                                  ? chapter.copyWith(clearParent: true)
                                  : chapter,
                        ]);
                        setState(() => _selected.clear());
                      },
                child: const Text('删除所选'),
              ),
              TextButton(
                onPressed: locked
                    ? null
                    : () async {
                        final yes = await _confirm(
                          '恢复文件目录？',
                          '库内的章节修改将被替换为文件目录，保存前可以撤销。',
                        );
                        if (yes && mounted) setState(session.useFileChapters);
                      },
                child: const Text('使用文件目录'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (!session.canAnchorPages)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('当前设备尚未验证页面映射，可继续编辑资料；请先打开或下载原文件，再修改章节与起始页。'),
                ),
              if (_candidates.isNotEmpty)
                Card(
                  margin: const EdgeInsets.all(12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '待审核候选 · ${_candidates.length}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text('目录页中的印刷页码需要逐项核对；候选不会自动覆盖人工章节。'),
                        for (final candidate in _candidates)
                          CheckboxListTile(
                            value: _candidateSelected.contains(
                              candidate.chapter.id,
                            ),
                            onChanged: locked || !candidate.pageReviewed
                                ? null
                                : (value) => setState(() {
                                    if (value == true) {
                                      _candidateSelected.add(
                                        candidate.chapter.id,
                                      );
                                    } else {
                                      _candidateSelected.remove(
                                        candidate.chapter.id,
                                      );
                                    }
                                  }),
                            title: Text(candidate.chapter.title),
                            subtitle: Text(
                              candidate.pageReviewed
                                  ? '文件第 ${candidate.chapter.pageIndex + 1} 页 · ${candidate.chapter.source}'
                                  : '印刷页 ${candidate.printedPage} · 起始页待核对',
                            ),
                            secondary: IconButton(
                              tooltip: '核对标题与文件页',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: locked
                                  ? null
                                  : () => _editChapter(
                                      chapter: candidate.chapter,
                                      onEdited: (edited) {
                                        final index = _candidates.indexOf(
                                          candidate,
                                        );
                                        setState(() {
                                          _candidates[index] = candidate
                                              .reviewed(edited);
                                          _candidateSelected.add(edited.id);
                                        });
                                      },
                                    ),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            onPressed: locked || _candidateSelected.isEmpty
                                ? null
                                : _acceptCandidates,
                            child: const Text('加入所选候选'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (chapters.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('还没有章节。可以从当前页添加，或从文件名、OCR 生成候选。')),
                ),
              for (final (index, chapter) in chapters.indexed)
                ListTile(
                  key: ValueKey(chapter.id),
                  leading: Checkbox(
                    value: _selected.contains(chapter.id),
                    onChanged: locked
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _selected.add(chapter.id);
                            } else {
                              _selected.remove(chapter.id);
                            }
                          }),
                  ),
                  title: Text(
                    (chapter.parentId == null ? '' : '↳ ') +
                        chapter.displayTitle,
                  ),
                  subtitle: Text(
                    '文件第 ${chapter.pageIndex + 1} 页 · ${chapter.source == 'manual' ? '手动' : chapter.source}',
                  ),
                  onTap: locked ? null : () => _editChapter(chapter: chapter),
                  trailing: Wrap(
                    spacing: 0,
                    children: [
                      if (index > 0)
                        IconButton(
                          tooltip: '向上移动',
                          icon: const Icon(Icons.arrow_upward, size: 18),
                          onPressed: locked
                              ? null
                              : () {
                                  final next = [...chapters];
                                  next.removeAt(index);
                                  next.insert(index - 1, chapter);
                                  setState(() => session.replaceChapters(next));
                                },
                        ),
                      IconButton(
                        tooltip: '跳到章节',
                        icon: const Icon(Icons.open_in_new, size: 18),
                        onPressed: locked
                            ? null
                            : () {
                                final page = resolveEditorialPage(
                                  chapter,
                                  session.document.documentPages,
                                );
                                if (page == null) {
                                  _error('页面锚点失效，请重新指定起始页。');
                                } else {
                                  unawaited(_close(pageIndex: page));
                                }
                              },
                      ),
                    ],
                  ),
                ),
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

  Future<void> _onlineMetadata() async {
    if (_busy || !session.documentIsCurrent) return;
    final accepted = await _inputDialog<bool>(
      (context) => OnlineMetadataReviewDialog(session: session),
    );
    if (accepted == true && mounted) {
      setState(() {
        _syncControllers();
        _message = '已将在线候选加入整理草稿，请核对字段后保存到书库。';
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
            _message = '外挂资料已载入草稿，请核对后保存到书库。';
          }
        });
      }
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _sourceDifferences() async {
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('来源差异'),
        content: SizedBox(
          width: 620,
          height: math.min(480, MediaQuery.sizeOf(context).height * .6),
          child: ListView(
            children: [
              if (_suggestions.isEmpty)
                const Text('当前没有已缓存的资料候选。可以先在系列资料中关联来源，再回到这里比较。'),
              for (final suggestion in _suggestions)
                ListTile(
                  title: Text(
                    '${suggestion.field.label} · ${suggestion.source}',
                  ),
                  subtitle: SelectableText(
                    '当前：${session.displayedFields[suggestion.field] ?? '空'}\n候选：${suggestion.value}${suggestion.url == null ? '' : '\n来源：${suggestion.url!}'}',
                  ),
                  trailing: TextButton(
                    onPressed: () {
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

  Widget _metadataTab() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () {
                      var count = 0;
                      try {
                        for (final suggestion in _suggestions) {
                          if (session.history.current.metadata.containsKey(
                                suggestion.field,
                              ) ||
                              (session.displayedFields[suggestion.field]
                                      ?.trim()
                                      .isNotEmpty ??
                                  false)) {
                            continue;
                          }
                          _applySuggestion(suggestion);
                          count++;
                        }
                        setState(() => _message = '已补入 $count 个空白字段，请核对后保存。');
                      } catch (error) {
                        _error(error);
                      }
                    },
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('补全缺失资料'),
            ),
            TextButton.icon(
              onPressed: _busy || !session.documentIsCurrent
                  ? null
                  : _onlineMetadata,
              icon: const Icon(Icons.travel_explore),
              label: const Text('在线匹配单本资料'),
            ),
            TextButton(
              onPressed: _busy ? null : _sourceDifferences,
              child: const Text('查看来源差异'),
            ),
            const Text(
              '系列字段与同系列共享；卷册名称与同卷各版本共享。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('日本单行本日期与当前版本日期分别记录。原文中的连载日期不会自动充当发行日期。'),
            ),
            for (final field in EditorialField.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: TextField(
                  controller: _controllers[field],
                  enabled: !_busy,
                  minLines: 1,
                  maxLines:
                      const {
                        EditorialField.summary,
                        EditorialField.seriesSummary,
                        EditorialField.aliases,
                        EditorialField.sourceLinks,
                      }.contains(field)
                      ? 5
                      : 1,
                  decoration: InputDecoration(
                    labelText: field.label,
                    errorText: _invalid[field],
                    helperText: field == EditorialField.readingDirection
                        ? 'rightToLeft / leftToRight'
                        : const {
                            EditorialField.releaseDate,
                            EditorialField.japaneseReleaseDate,
                          }.contains(field)
                        ? 'YYYY-MM-DD'
                        : null,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    try {
                      session.setField(field, value);
                      setState(() => _invalid.remove(field));
                    } catch (error) {
                      setState(() => _invalid[field] = '$error');
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    ],
  );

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

  Widget _contentSummary(EditorialContent content, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      for (final field in content.metadata.entries)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(
            '${field.key.label}：${(field.value ?? '（明确清空）').length > 800 ? '${(field.value ?? '').substring(0, 800)}…' : field.value ?? '（明确清空）'}',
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
          content: SizedBox(
            width: 640,
            height: math.min(480, MediaQuery.sizeOf(context).height * .6),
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
        _message = '已载入本机草稿，请核对后保存。';
      });
    } catch (error) {
      _error(error);
    }
  }

  Future<bool> _previewCopy() async {
    final fields = session.history.current.metadata.entries
        .where(
          (entry) => comicInfoWriteFields({entry.key: entry.value}).isNotEmpty,
        )
        .toList();
    final omitted = session.history.current.metadata.keys.where(
      (field) => comicInfoWriteFields({
        field: session.history.current.metadata[field],
      }).isEmpty,
    );
    return await showDialog<bool>(
          context: context,
          builder: (context) => CNDialog(
            title: const Text('预览 CBZ 新副本'),
            content: SizedBox(
              width: 640,
              height: math.min(480, MediaQuery.sizeOf(context).height * .6),
              child: ListView(
                children: [
                  const Text('原件和书库关联保持原样。新副本保留原图字节、阅读顺序及未修改的资料。'),
                  const SizedBox(height: 12),
                  if (fields.isEmpty) const Text('没有待写入的资料字段。'),
                  for (final field in fields)
                    ListTile(
                      title: Text(field.key.label),
                      subtitle: Text(
                        '文件原值：${documentEditorialFields(session.document)[field.key] ?? '空'}\n新副本：${field.value ?? '（清空）'}',
                      ),
                    ),
                  const Divider(),
                  Text(
                    session.history.current.overridesChapters
                        ? '将替换为下列已审核章节：'
                        : '保留文件原有目录。',
                  ),
                  if (session.history.current.overridesChapters)
                    for (final chapter in session.history.current.chapters.take(
                      100,
                    ))
                      Text(
                        '${_chapterPageLabel(chapter)} · ${chapter.displayTitle}',
                      ),
                  if (session.history.current.chapters.length > 100)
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
                onPressed: () => Navigator.pop(context, true),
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
        content: SizedBox(
          width: 620,
          height: math.min(480, MediaQuery.sizeOf(context).height * .6),
          child: ListView(
            children: [
              const Text('先选择一个版本作为编辑起点。正式保存时才将本次结果设为确认版本。可先导出 JSON 保留全部冲突内容。'),
              for (final head in session.state.heads)
                Card(
                  child: ExpansionTile(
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
    if (format == 'copy' && !await _previewCopy()) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _exporting = true;
      _exportCancelled = false;
      _message = null;
    });
    StagedComicCopy? staged;
    try {
      String? output;
      if (format == 'copy') {
        staged = await session.stageCopy(
          isCurrent: () => mounted && !_exportCancelled,
        );
        if (!mounted || _exportCancelled) return;
        output = await session.native.publishCBZ(
          staged,
          name: session.suggestedFileName,
        );
      } else {
        final text = format == 'mangatag'
            ? await session.mangaTagJSON(
                isCurrent: () => mounted && !_exportCancelled,
              )
            : session.exportJSON();
        if (!mounted || _exportCancelled) return;
        output = await session.native.exportJSON(
          text,
          name: format == 'mangatag'
              ? 'comic.mangatag.json'
              : 'comic-editorial.json',
        );
      }
      if (mounted) {
        setState(() => _message = output == null ? '已取消导出。' : '已导出：$output');
      }
    } catch (error) {
      _error(error);
    } finally {
      if (staged != null) {
        try {
          await session.native.discard(staged);
        } catch (error) {
          _error(error);
        }
      }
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
            content: SizedBox(
              width: 640,
              height: math.min(480, MediaQuery.sizeOf(context).height * .6),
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

  @override
  Widget build(BuildContext context) {
    final documentIsCurrent = session.documentIsCurrent;
    final draft = documentIsCurrent
        ? session.catalog.editorialDraft(session.id)
        : null;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: CNDialog(
        title: Text('整理章节与资料 · ${session.initialEntry.publication.title}'),
        maxWidth: 1040,
        content: SizedBox(
          width: math.min(980, MediaQuery.sizeOf(context).width - 48),
          height: math.min(690, MediaQuery.sizeOf(context).height * .72),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final item in const [
                    (0, Icons.format_list_bulleted, '章节'),
                    (1, Icons.edit_note, '资料'),
                    (2, Icons.document_scanner_outlined, '文字识别'),
                  ])
                    ChoiceChip(
                      avatar: Icon(item.$2, size: 18),
                      label: Text(item.$3),
                      selected: _tab == item.$1,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _tab = item.$1),
                    ),
                  IconButton(
                    tooltip: '撤销',
                    icon: const Icon(Icons.undo),
                    onPressed: _busy || !session.history.canUndo
                        ? null
                        : () => setState(() {
                            session.history.undo();
                            _syncControllers();
                          }),
                  ),
                  IconButton(
                    tooltip: '重做',
                    icon: const Icon(Icons.redo),
                    onPressed: _busy || !session.history.canRedo
                        ? null
                        : () => setState(() {
                            session.history.redo();
                            _syncControllers();
                          }),
                  ),
                  if (draft != null)
                    TextButton(
                      onPressed: _busy ? null : _restoreDraft,
                      child: const Text('恢复草稿'),
                    ),
                ],
              ),
              if (!documentIsCurrent)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('书库记录已移除或文件版本已变化，请关闭后重新打开；当前内容不会写入其他版本。'),
                ),
              if (session.state.hasConflicts)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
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
                ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SelectableText(
                    _message!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (!const {
                'cbz',
                'epub',
              }.contains(session.initialEntry.document.format.name))
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '此格式的扩展资料与人工目录目前仅保存在本机，可导出完整 JSON。系列、卷名和版本沿用原有组织同步。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
              const Divider(),
              Expanded(
                child: switch (_tab) {
                  0 => _chapterTab(),
                  1 => _metadataTab(),
                  _ =>
                    session.readable
                        ? EditorialOcrPanel(
                            session: session,
                            pageIndex: widget.pageIndex,
                            quarterTurns: widget.quarterTurns,
                            onCandidates: _receiveCandidates,
                            onUseText: (text, page) =>
                                _editChapter(title: text, page: page),
                          )
                        : const Center(child: Text('请先连接来源并打开原文件，再识别页面文字。')),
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
            enabled: !_busy && _invalid.isEmpty && documentIsCurrent,
            icon: const Icon(Icons.ios_share),
            onSelected: (value) => switch (value) {
              'import' => _importProposal(),
              'companions' => _companions(),
              _ => _export(value),
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'companions',
                child: Text('外挂资料与文件位置…'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'json', child: Text('导出完整整理 JSON…')),
              if (session.localPath != null)
                const PopupMenuItem(value: 'mangatag', child: Text('导出兼容侧车…')),
              if (_capabilities?.cbzCopy == true &&
                  session.localPath != null &&
                  session.initialEntry.document.format.name == 'cbz')
                const PopupMenuItem(
                  value: 'copy',
                  child: Text('预览并导出 CBZ 新副本…'),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'import', child: Text('导入整理提案…')),
            ],
          ),
          TextButton(onPressed: _busy ? null : _close, child: const Text('关闭')),
          FilledButton(
            onPressed:
                _busy ||
                    !documentIsCurrent ||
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
}
