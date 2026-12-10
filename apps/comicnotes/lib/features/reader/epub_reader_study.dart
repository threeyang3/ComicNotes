part of 'epub_reader_screen.dart';

extension _EpubReaderStudy on _EpubReaderScreenState {
  bool get _studyAvailable =>
      widget.translationSettings != null && widget.vocabulary != null;

  bool get _studyActive => _studyEnabled && _studyAvailable;

  void _setStudyEnabled(bool enabled) {
    if (_busy || _studyUiOpen || !_studyAvailable) return;
    _studyEnabled = enabled;
    _studyRevision++;
    if (!enabled && !_notesEnabled) {
      unawaited(_clearTextSelection());
    } else {
      _refresh();
    }
  }

  Widget _studyControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile.adaptive(
        key: const ValueKey('epub-study-enable'),
        contentPadding: EdgeInsets.zero,
        title: Text(tr('日语阅读辅助')),
        subtitle: Text(tr('本次阅读开启后，选中文字即可翻译、查词或收藏。')),
        value: _studyActive,
        onChanged: _busy || _studyUiOpen ? null : _setStudyEnabled,
      ),
      if (widget.onOpenVocabulary != null)
        TextButton.icon(
          key: const ValueKey('epub-study-vocabulary'),
          onPressed: _busy || _studyUiOpen ? null : _openStudyVocabulary,
          icon: const Icon(CupertinoIcons.book, size: 17),
          label: Text(tr('日语生词本…')),
        ),
    ],
  );

  Future<void> _openStudyVocabulary() async {
    final open = widget.onOpenVocabulary;
    if (open == null || _busy || _studyUiOpen) return;
    _studyUiOpen = true;
    _refresh();
    widget.onPaused?.call(true);
    try {
      await open();
    } catch (_) {
      if (mounted && !_closing) {
        cnShowNotice(
          context,
          CNNotice(title: tr('生词本暂时无法打开，请重试。'), kind: CNNoticeKind.error),
          replaceCurrent: true,
        );
      }
    } finally {
      if (mounted && !_closing) {
        _studyUiOpen = false;
        _refresh();
        widget.onPaused?.call(_pausedForUi);
      }
    }
  }

  Future<void> _studySelection({bool addOnly = false}) async {
    final anchor = _selection;
    final settings = widget.translationSettings;
    final vocabulary = widget.vocabulary;
    if (!_studyActive ||
        anchor == null ||
        settings == null ||
        vocabulary == null ||
        _busy ||
        _studyUiOpen) {
      return;
    }
    // The query text may be edited, and native selection may clear when the
    // dialog receives focus. Its source always remains the captured range.
    final revision = _studyRevision;
    final surface = _surfaceVersion;
    bool isCurrent() =>
        mounted &&
        !_busy &&
        _error == null &&
        _studyActive &&
        revision == _studyRevision &&
        surface == _surfaceVersion &&
        identical(settings, widget.translationSettings) &&
        identical(vocabulary, widget.vocabulary) &&
        (widget.isCurrent?.call() ?? true);
    if (!isCurrent()) return;

    _studyUiOpen = true;
    _refresh();
    widget.onPaused?.call(true);
    try {
      await showReadingStudyDialog(
        context,
        text: anchor.quote,
        contextText: '${anchor.prefix}${anchor.quote}${anchor.suffix}',
        settings: settings,
        vocabulary: vocabulary,
        documentId: _documentId,
        textSource: VocabularyTextSource(
          fingerprint: anchor.fingerprint,
          href: anchor.href,
          cfi: anchor.cfi,
          quote: anchor.quote,
          prefix: anchor.prefix,
          suffix: anchor.suffix,
          chapterTitle: anchor.chapterTitle,
          bookTitle: _epubSourceTitle(_bookTitle, 1024),
        ),
        allowParagraph: true,
        addOnly: addOnly,
        isCurrent: isCurrent,
        onSaveNote: _notesEnabled
            ? (request, result) =>
                  _saveStudyNote(anchor, request, result, isCurrent)
            : null,
      );
    } finally {
      if (mounted && !_closing) {
        _studyUiOpen = false;
        _refresh();
        widget.onPaused?.call(_pausedForUi);
      }
    }
  }

  Future<bool> _saveStudyNote(
    LightNovelTextAnchor anchor,
    JapaneseLookupRequest request,
    JapanesePhraseExplanation result,
    bool Function() isCurrent,
  ) async {
    final store = widget.lightNovels;
    if (!isCurrent() || !_notesEnabled || store == null) {
      throw TranslationFailure('cancelled', tr('原文或文字笔记模块已关闭，请重新打开后保存。'));
    }
    final sections = <String>[
      if (request.text.trim() != anchor.quote.trim())
        [tr('查询词句'), request.text].join('\n'),
      if (result.translation.isNotEmpty)
        [tr('译文'), result.translation].join('\n'),
      if (result.reading.isNotEmpty) [tr('读音'), result.reading].join('\n'),
      if (result.dictionaryForm.isNotEmpty)
        [tr('辞书形 / 原形'), result.dictionaryForm].join('\n'),
      if (result.partOfSpeech.isNotEmpty)
        [tr('词性 / 表达类型'), result.partOfSpeech].join('\n'),
      if (result.explanation.isNotEmpty)
        [tr('用法与语法讲解'), result.explanation].join('\n'),
      if (result.example.isNotEmpty) [tr('学习例句'), result.example].join('\n'),
      if (result.notes.isNotEmpty) [tr('我的笔记'), result.notes].join('\n'),
    ];
    final body = sections.join('\n\n');
    if (body.length > 16000) {
      throw TranslationFailure(
        'note_length',
        tr('译文与讲解合计超过文字笔记的 16000 字限制，请删减查询结果后再保存；原文与结果仍保留。'),
      );
    }
    final edited = await showLightNovelNoteEditor(
      context,
      quote: anchor.quote,
      body: body,
      tags: [tr('日语学习')],
      title: tr('保存日语阅读笔记'),
      onSave: (draft) {
        if (!isCurrent() ||
            !_notesEnabled ||
            !identical(store, widget.lightNovels)) {
          throw StateError(tr('原文或文字笔记模块已关闭'));
        }
        store.addNote(
          seriesId: widget.seriesId!,
          publicationId: widget.publicationId!,
          anchor: anchor,
          kind: draft.body.isEmpty
              ? LightNovelNoteKind.excerpt
              : LightNovelNoteKind.note,
          body: draft.body,
          tags: draft.tags,
        );
      },
    );
    return edited != null;
  }
}

/// Titles are display metadata; bounding them must never alter the selection
/// or its exact CFI, which are separately validated and stored in full.
String _epubSourceTitle(String value, int maximum) {
  final title = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
  if (title.length <= maximum) return title;
  var end = maximum;
  final code = title.codeUnitAt(end - 1);
  if (code >= 0xD800 && code <= 0xDBFF) end--;
  return title.substring(0, end);
}
