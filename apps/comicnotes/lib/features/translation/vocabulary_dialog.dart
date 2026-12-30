import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../privacy/privacy_space_scope.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<void> showVocabularyDialog(
  BuildContext context, {
  required SqliteVocabularyStore store,
  Future<void> Function(VocabularyEntry entry)? onOpenSource,
}) async {
  final selected = await showDialog<VocabularyEntry>(
    context: context,
    builder: (_) => VocabularyDialog(
      store: store,
      allowSourceNavigation: onOpenSource != null,
    ),
  );
  if (selected != null && context.mounted && onOpenSource != null) {
    await onOpenSource(selected);
  }
}

class VocabularyDialog extends StatefulWidget {
  const VocabularyDialog({
    super.key,
    required this.store,
    this.allowSourceNavigation = false,
  });
  final SqliteVocabularyStore store;
  final bool allowSourceNavigation;

  @override
  State<VocabularyDialog> createState() => _VocabularyDialogState();
}

class _VocabularyDialogState extends State<VocabularyDialog> {
  static const _pageSize = 50;
  final _search = TextEditingController();
  List<VocabularyEntry> _entries = [];
  Map<String, int> _duplicateCounts = const {};
  Set<String> _conflictIds = const {};
  bool _hasMore = false;
  String? _error;
  StreamSubscription<PersonalDataChange>? _changes;
  Timer? _searchDebounce;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _changes = widget.store.personalData?.changes.listen((change) {
      if (mounted && change.kinds.contains('vocabulary')) _load();
    });
  }

  PrivacySpaceScope? _privacy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPrivacy = PrivacySpaceScope.maybeOf(context);
    if (!_initialized || _privacy != nextPrivacy) {
      _initialized = true;
      _privacy = nextPrivacy;
      _fetchEntries();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    unawaited(_changes?.cancel());
    _search.dispose();
    super.dispose();
  }

  void _fetchEntries({bool more = false, bool resetWindow = false}) {
    try {
      final privacy = _privacy?.privacy;
      final limit = more
          ? _pageSize
          : resetWindow
          ? _pageSize
          : math.max(_pageSize, _entries.length);
      final page = privacy?.unavailable == true
          ? const <VocabularyEntry>[]
          : widget.store.list(
              query: _search.text,
              limit: limit + 1,
              offset: more ? _entries.length : 0,
              excludedSeries: privacy?.hiddenSeriesIds ?? const {},
            );
      final nextEntries = [if (more) ..._entries, ...page.take(limit)];
      final duplicates = <String, int>{};
      final conflicts = <String>{};
      for (final entry in nextEntries) {
        duplicates[entry.id] = widget.store.samePassageCount(entry) - 1;
        if (widget.store.hasSyncConflict(entry.id)) conflicts.add(entry.id);
      }
      _entries = nextEntries;
      _duplicateCounts = duplicates;
      _conflictIds = conflicts;
      _hasMore = page.length > limit;
      _error = null;
    } catch (_) {
      _error = tr('生词本未能读取，请重试。');
    }
  }

  void _load({bool more = false, bool resetWindow = false}) {
    setState(() => _fetchEntries(more: more, resetWindow: resetWindow));
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _load(resetWindow: true);
    });
  }

  Future<void> _edit(VocabularyEntry entry) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          PrivacySpaceScope.maybeOf(
                context,
              )?.isPublicDocument(entry.documentId) ==
              false
          ? CNDialog(
              title: Text(tr('词条暂不可用')),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr('关闭')),
                ),
              ],
            )
          : _VocabularyEditor(store: widget.store, entry: entry),
    );
    if (mounted) _load();
  }

  Future<void> _copy(VocabularyEntry entry) async {
    if (_privacy?.isPublicDocument(entry.documentId) == false) return;
    try {
      await Clipboard.setData(ClipboardData(text: entry.term));
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('已复制词句'), kind: CNNoticeKind.success),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr('未能复制，请重试。'));
    }
  }

  void _openSource(VocabularyEntry entry) {
    if (_privacy?.isPublicDocument(entry.documentId) == false) return;
    try {
      final saved = widget.store.get(entry.id);
      if (saved?.textSource == null || saved?.documentId == null) {
        setState(() => _error = tr('此词条的原文位置已不可用，释义和笔记仍然保留。'));
        return;
      }
      // Finish the modal before opening a reader, keeping the caller's route
      // (and any note draft beneath it) intact for the return journey.
      Navigator.of(context).pop(saved);
    } catch (_) {
      setState(() => _error = tr('原文位置未能读取，请重试。'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return CNDialog(
      title: Text(tr('日语生词本')),
      maxWidth: 740,
      scrollable: false,
      content: SizedBox(
        width: 680,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('vocabulary-search'),
              controller: _search,
              maxLength: 2000,
              decoration: cnSearchDecoration(
                context,
                hint: tr('搜索词句、读音、释义或笔记'),
                compact: true,
                onClear: _search.text.isEmpty
                    ? null
                    : () {
                        _searchDebounce?.cancel();
                        _search.clear();
                        _load(resetWindow: true);
                      },
              ).copyWith(counterText: ''),
              onChanged: _onSearchChanged,
            ),
            const SizedBox(height: 10),
            Text(
              tr('清理翻译缓存不会删除收藏。点开词条可修改释义和笔记；开启个人资料同步后也会同步收藏。'),
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 10),
            Flexible(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .45,
                child: _entries.isEmpty
                    ? Center(
                        child: Text(
                          _search.text.trim().isEmpty
                              ? tr(
                                  '还没有收藏词句。在 EPUB 正文、OCR 文字或原译对照中选中日语，点击「加入生词本」。',
                                )
                              : tr('没有匹配的词句。'),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.separated(
                        key: const ValueKey('vocabulary-list'),
                        itemCount: _entries.length + (_hasMore ? 1 : 0),
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          thickness: .5,
                          color: palette.separator.withValues(alpha: .55),
                        ),
                        itemBuilder: (_, index) {
                          if (index == _entries.length) {
                            return TextButton(
                              onPressed: () => _load(more: true),
                              child: Text(tr('加载更多')),
                            );
                          }
                          final entry = _entries[index];
                          final duplicates = _duplicateCounts[entry.id] ?? 0;
                          final hasConflict = _conflictIds.contains(entry.id);
                          return ListTile(
                            key: ValueKey('vocabulary-${entry.id}'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 3,
                            ),
                            title: Text(
                              entry.term,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (entry.reading.isNotEmpty)
                                  Text(
                                    entry.reading,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                Text(
                                  entry.translation.isEmpty
                                      ? tr('尚未填写释义')
                                      : entry.translation,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (entry.pageIndex case final page?)
                                  Text(
                                    trf('来源第 {page} 页', {'page': page + 1}),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                if (entry.textSource case final source?)
                                  Text(
                                    _sourceLabel(source),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                if (duplicates > 0)
                                  Text(
                                    trf('同一来源另有 {duplicates} 条独立收藏，已分别保留。', {
                                      'duplicates': duplicates,
                                    }),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                if (hasConflict)
                                  Text(
                                    tr('有并发修改，请在同步设置核对版本。'),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: palette.warning,
                                    ),
                                  ),
                              ],
                            ),
                            onTap: () => unawaited(_edit(entry)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.allowSourceNavigation &&
                                    entry.textSource != null)
                                  IconButton(
                                    key: ValueKey(
                                      'vocabulary-source-${entry.id}',
                                    ),
                                    tooltip: tr('回到 EPUB 原文'),
                                    onPressed: () => _openSource(entry),
                                    icon: const CNSystemSymbol(
                                      'book',
                                      fallback: CupertinoIcons.book,
                                      size: 16,
                                    ),
                                  ),
                                IconButton(
                                  tooltip: tr('复制词句'),
                                  onPressed: () => unawaited(_copy(entry)),
                                  icon: const CNSystemSymbol(
                                    'doc.on.doc',
                                    fallback: CupertinoIcons.doc_on_doc,
                                    size: 16,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('关闭')),
        ),
      ],
    );
  }
}

String _sourceLabel(VocabularyTextSource source) => [
  'EPUB',
  if (source.bookTitle.isNotEmpty) source.bookTitle,
  if (source.chapterTitle.isNotEmpty) source.chapterTitle,
].join(' · ');

class _VocabularyEditor extends StatefulWidget {
  const _VocabularyEditor({required this.store, required this.entry});
  final SqliteVocabularyStore store;
  final VocabularyEntry entry;

  @override
  State<_VocabularyEditor> createState() => _VocabularyEditorState();
}

class _VocabularyEditorState extends State<_VocabularyEditor> {
  late final _term = TextEditingController(text: widget.entry.term);
  late final _context = TextEditingController(text: widget.entry.context);
  late final _translation = TextEditingController(
    text: widget.entry.translation,
  );
  late final _reading = TextEditingController(text: widget.entry.reading);
  late final _dictionaryForm = TextEditingController(
    text: widget.entry.dictionaryForm,
  );
  late final _partOfSpeech = TextEditingController(
    text: widget.entry.partOfSpeech,
  );
  late final _explanation = TextEditingController(
    text: widget.entry.explanation,
  );
  late final _example = TextEditingController(text: widget.entry.example);
  late final _notes = TextEditingController(text: widget.entry.notes);
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _term,
      _context,
      _translation,
      _reading,
      _dictionaryForm,
      _partOfSpeech,
      _explanation,
      _example,
      _notes,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (_term.text.trim().isEmpty) {
      setState(() => _error = tr('词句不能为空。'));
      return;
    }
    try {
      widget.store.update(
        widget.entry.copyWith(
          term: _term.text,
          context: _context.text,
          translation: _translation.text,
          reading: _reading.text,
          dictionaryForm: _dictionaryForm.text,
          partOfSpeech: _partOfSpeech.text,
          explanation: _explanation.text,
          example: _example.text,
          notes: _notes.text,
        ),
      );
      Navigator.of(context).pop();
    } on PersonalDataConflictException catch (error) {
      setState(
        () => _error = trf('{message} 当前草稿仍保留，可先复制后核对。', {
          'message': error.message,
        }),
      );
    } on StateError {
      setState(() => _error = tr('未能保存：相同来源的词句可能已经存在，请核对词句和上下文。'));
    } catch (_) {
      setState(() => _error = tr('生词修改未能保存，请重试。'));
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(tr('删除这个词条？')),
        content: Text(tr('此词条的释义与个人笔记也会一并删除。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('删除词条')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      widget.store.delete(
        widget.entry.id,
        expectedToken: widget.entry.syncToken,
      );
      Navigator.of(context).pop();
    } on PersonalDataConflictException catch (error) {
      setState(
        () => _error = trf('{message} 当前草稿仍保留。', {'message': error.message}),
      );
    } catch (_) {
      setState(() => _error = tr('词条未能删除，请重试。'));
    }
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    int maxLines = 3,
    int maxLength = 16000,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      minLines: 1,
      maxLines: maxLines,
      maxLength: maxLength,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        alignLabelWithHint: true,
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
    ),
  );

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(tr('编辑生词')),
    maxWidth: 700,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.entry.textSource case final source?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_sourceLabel(source)),
                const SizedBox(height: 6),
                Text(tr('收藏时的原文（编辑词条不会改变定位）')),
                SelectableText(source.quote),
              ],
            ),
          ),
        if (widget.entry.pageIndex case final page?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(trf('收藏自第 {page} 页', {'page': page + 1})),
          ),
        _field(
          'vocabulary-term',
          tr('日语词句'),
          _term,
          maxLength: SqliteVocabularyStore.maximumTermLength,
        ),
        _field('vocabulary-translation', tr('释义 / 译文'), _translation),
        _field('vocabulary-reading', tr('读音（假名）'), _reading, maxLength: 4000),
        _field('vocabulary-notes', tr('补充说明 / 我的笔记'), _notes, maxLines: 6),
        ExpansionTile(
          title: Text(tr('上下文与完整讲解')),
          tilePadding: EdgeInsets.zero,
          children: [
            _field(
              'vocabulary-context',
              tr('原文上下文'),
              _context,
              maxLines: 6,
              maxLength: SqliteVocabularyStore.maximumContextLength,
            ),
            _field(
              'vocabulary-dictionary-form',
              tr('辞书形 / 原形'),
              _dictionaryForm,
              maxLength: 4000,
            ),
            _field(
              'vocabulary-part-of-speech',
              tr('词性 / 表达类型'),
              _partOfSpeech,
              maxLength: 1000,
            ),
            _field(
              'vocabulary-explanation',
              tr('用法与语法讲解'),
              _explanation,
              maxLines: 8,
              maxLength: 32000,
            ),
            _field(
              'vocabulary-example',
              tr('例句'),
              _example,
              maxLines: 6,
              maxLength: 16000,
            ),
          ],
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => unawaited(_delete()), child: Text(tr('删除'))),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('保存修改'))),
    ],
  );
}
