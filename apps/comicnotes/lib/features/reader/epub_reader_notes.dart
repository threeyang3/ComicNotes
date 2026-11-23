part of 'epub_reader_screen.dart';

extension _EpubReaderNotes on _EpubReaderScreenState {
  bool get _notesEnabled =>
      widget.lightNovels?.enabled == true &&
      widget.seriesId != null &&
      widget.publicationId != null;

  List<LightNovelTextNote> get _currentNotes =>
      widget.lightNovels?.notes(
        documentId: widget.document.id,
        fingerprint: _fingerprint,
      ) ??
      const [];

  void _novelNotesChanged() {
    if (!mounted || _closing) return;
    final wasShowingNotes = _panel == _EpubPanel.notes;
    if (!_notesEnabled) {
      if (!_studyActive) _selection = null;
      if (_panel == _EpubPanel.notes) _panel = null;
    }
    _refresh();
    if (wasShowingNotes && _panel == null) {
      widget.onPaused?.call(_pausedForUi);
    }
    unawaited(_syncNoteHighlights());
  }

  void _receiveSelection(Map<String, Object?>? value) {
    if (!mounted || _closing || (!_notesEnabled && !_studyActive)) return;
    if (value == null) {
      _selection = null;
      _refresh();
      return;
    }
    try {
      final href = value['href'];
      final chapterPath = href is String
          ? Uri.tryParse(href)?.pathSegments.join('/')
          : null;
      final chapter = _publication.spine.indexWhere(
        (item) => item.path == chapterPath,
      );
      if (chapter < 0) throw const FormatException('章节不存在');
      final anchor = LightNovelTextAnchor.fromJson({
        'documentId': _documentId,
        'fingerprint': _fingerprint,
        'href': value['href'],
        'cfi': value['cfi'],
        'quote': value['text'],
        'prefix': value['prefix'] ?? '',
        'suffix': value['suffix'] ?? '',
        'chapterTitle': _epubSourceTitle(
          _publication.spine[chapter].title,
          256,
        ),
      });
      if (anchor.cfi == null || anchor.quote.trim().isEmpty) {
        throw const FormatException('未选择正文');
      }
      _selection = anchor;
      _refresh();
    } on FormatException {
      // Ignore malformed/oversized selections without losing the reading view.
      _selection = null;
      _refresh();
    }
  }

  Future<void> _clearTextSelection() async {
    if (mounted) {
      _selection = null;
      _refresh();
    }
    try {
      await _controller.clearSelection();
    } catch (_) {
      /* Native selection is transient. */
    }
  }

  Future<void> _saveSelection({required bool withNote}) async {
    final anchor = _selection;
    final store = widget.lightNovels;
    if (!_notesEnabled || store == null || anchor == null || _busy) return;
    void save(LightNovelNoteDraft draft) {
      if (!_notesEnabled || _busy) throw StateError('文字笔记模块暂不可用');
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
    }

    if (withNote) {
      widget.onPaused?.call(true);
      final edited = await showLightNovelNoteEditor(
        context,
        quote: anchor.quote,
        onSave: save,
      );
      if (!mounted || _closing) return;
      widget.onPaused?.call(_pausedForUi);
      if (edited == null) return;
    }
    try {
      if (!withNote) save((body: '', tags: const []));
      await _clearTextSelection();
      if (mounted && !_closing) {
        cnShowNotice(
          context,
          const CNNotice(title: '已保存到文字笔记', kind: CNNoticeKind.success),
          replaceCurrent: true,
        );
      }
    } catch (_) {
      if (mounted && !_closing) {
        cnShowNotice(
          context,
          const CNNotice(
            title: '文字笔记未能保存，请检查本机存储权限。',
            kind: CNNoticeKind.error,
          ),
          replaceCurrent: true,
        );
      }
    }
  }

  Future<void> _syncNoteHighlights() async {
    _highlightsDirty = true;
    if (_syncingHighlights || !_ready || _closing) return;
    _syncingHighlights = true;
    final controller = _controller;
    try {
      while (_highlightsDirty &&
          !_closing &&
          identical(controller, _controller)) {
        _highlightsDirty = false;
        final desired = <String, String>{
          if (_notesEnabled)
            for (final note
                in _currentNotes
                    .where((note) => note.anchor.cfi != null)
                    .take(NativeEpubController.maximumHighlights))
              note.id: note.anchor.cfi!,
        };
        for (final id in _highlightedNotes.keys.toList()) {
          if (desired[id] != _highlightedNotes[id]) {
            try {
              await controller.removeHighlight(id);
            } catch (_) {
              continue;
            }
            if (_closing || !identical(controller, _controller)) return;
            _highlightedNotes.remove(id);
          }
        }
        for (final entry in desired.entries) {
          if (_highlightedNotes[entry.key] == entry.value) continue;
          try {
            await controller.highlight(id: entry.key, cfi: entry.value);
          } catch (_) {
            continue;
          }
          if (_closing || !identical(controller, _controller)) return;
          _highlightedNotes[entry.key] = entry.value;
        }
      }
    } finally {
      _syncingHighlights = false;
      if (_highlightsDirty &&
          _ready &&
          !_closing &&
          !identical(controller, _controller)) {
        unawaited(_syncNoteHighlights());
      }
    }
  }

  Widget _selectionActions() => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final quote = Text(
            _selection!.quote,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          );
          final actions = Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_studyActive) ...[
                TextButton(
                  key: const ValueKey('epub-study-selection'),
                  onPressed: _busy || _studyUiOpen
                      ? null
                      : () => _studySelection(),
                  child: const Text('翻译 / 查词'),
                ),
                TextButton(
                  key: const ValueKey('epub-study-add-vocabulary'),
                  onPressed: _busy || _studyUiOpen
                      ? null
                      : () => _studySelection(addOnly: true),
                  child: const Text('加入生词本'),
                ),
              ],
              if (_notesEnabled) ...[
                TextButton(
                  onPressed: _busy || _studyUiOpen
                      ? null
                      : () => _saveSelection(withNote: false),
                  child: const Text('保存摘录'),
                ),
                TextButton(
                  onPressed: _busy || _studyUiOpen
                      ? null
                      : () => _saveSelection(withNote: true),
                  child: const Text('写笔记'),
                ),
              ],
              IconButton(
                tooltip: '取消选中',
                onPressed: _studyUiOpen ? null : _clearTextSelection,
                icon: const CNSystemSymbol(
                  'xmark',
                  fallback: CupertinoIcons.xmark,
                  size: 16,
                ),
              ),
            ],
          );
          if (bounds.maxWidth < 820) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [quote, const SizedBox(height: 4), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: quote),
              const SizedBox(width: 8),
              actions,
            ],
          );
        },
      ),
    ),
  );

  Widget _textNotes() {
    final store = widget.lightNovels;
    if (store == null || !_notesEnabled) {
      return const Center(child: Text('启用轻小说模块后可保存文字笔记。'));
    }
    final notes = _currentNotes;
    return Column(
      children: [
        if (notes.where((note) => note.anchor.cfi != null).length >
            NativeEpubController.maximumHighlights)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('正文显示最近 2,000 条笔记的高亮，全部笔记仍可浏览和回跳。'),
          ),
        Expanded(
          child: LightNovelNotesList(
            store: store,
            notes: notes,
            canRead: (note) =>
                note.anchor.matches(widget.document.id, _fingerprint),
            onRead: (note) => _display(note.anchor.displayTarget),
          ),
        ),
      ],
    );
  }
}
