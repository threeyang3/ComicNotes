import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// A saved annotation and its destination label in the reader's series.
class ReaderNavigatorAnnotation {
  const ReaderNavigatorAnnotation({
    required this.annotation,
    required this.pageIndex,
    required this.volumeLabel,
    this.localDocumentId,
    this.localPageIds,
  });

  final Annotation annotation;
  final int? pageIndex;
  final String volumeLabel;
  final DocumentId? localDocumentId;
  final Set<PageId>? localPageIds;

  DocumentId get documentId => localDocumentId ?? annotation.documentId;

  Set<PageId> get pageIds =>
      localPageIds ??
      {
        annotation.pageId,
        if (annotation.spread case final spread?) ...[
          spread.left.pageId,
          spread.right.pageId,
        ],
      };

  String get kindLabel => switch (annotation.kind) {
    AnnotationKind.region => tr('画面收藏'),
    AnnotationKind.pageNote =>
      annotation.point != null ? tr('点批注') : tr('整页笔记'),
    AnnotationKind.bookmark => tr('页面书签'),
  };

  String get title => annotation.title.trim().isNotEmpty
      ? annotation.title
      : annotation.body.isNotEmpty
      ? annotation.body
      : kindLabel;

  String get detail => [
    if (volumeLabel.isNotEmpty) volumeLabel,
    if (pageIndex case final page?)
      trf('第 {page} 页', {'page': page + 1})
    else
      tr('页码待核对'),
    kindLabel,
  ].join(' · ');
}

enum ReaderNavigatorScope {
  page('本页笔记', '本页还没有笔记或书签。'),
  volume('本卷', '本卷还没有笔记或书签。'),
  series('全系列', '这个系列还没有笔记或书签。');

  const ReaderNavigatorScope(this._label, this._emptyLabel);
  final String _label, _emptyLabel;
  String get label => tr(_label);
  String get emptyLabel => tr(_emptyLabel);
}

class ReaderNavigatorNotes {
  ReaderNavigatorNotes(
    this.series, {
    required DocumentId currentDocument,
    required Set<PageId> visiblePages,
  }) {
    for (final item in series) {
      if (item.documentId != currentDocument) continue;
      volume.add(item);
      if (item.pageIds.any(visiblePages.contains)) page.add(item);
    }
  }

  final List<ReaderNavigatorAnnotation> series;
  final List<ReaderNavigatorAnnotation> volume = [];
  final List<ReaderNavigatorAnnotation> page = [];

  ReaderNavigatorScope get initialScope => page.isNotEmpty
      ? ReaderNavigatorScope.page
      : volume.isNotEmpty
      ? ReaderNavigatorScope.volume
      : ReaderNavigatorScope.series;

  List<ReaderNavigatorAnnotation> forScope(ReaderNavigatorScope scope) =>
      switch (scope) {
        ReaderNavigatorScope.page => page,
        ReaderNavigatorScope.volume => volume,
        ReaderNavigatorScope.series => series,
      };

  String label(ReaderNavigatorScope scope) =>
      '${scope.label} ${forScope(scope).length}';
}

enum ReaderNavigatorAction { editDocument }

int? readerChapterIndexForPage(List<ComicChapter> chapters, int page) {
  int? active;
  var start = -1;
  for (final (index, chapter) in chapters.indexed) {
    if (chapter.pageIndex <= page && chapter.pageIndex > start) {
      active = index;
      start = chapter.pageIndex;
    }
  }
  return active;
}

/// Uses existing page metadata only; opening navigation never fetches images.
class ReaderNavigator extends StatefulWidget {
  const ReaderNavigator({
    super.key,
    required this.document,
    required this.page,
    required this.annotations,
    this.visiblePages,
    this.chapters,
    this.chaptersStatus,
    this.onRetryChapters,
    this.canEditDocument = false,
  });
  final ComicDocument document;
  final int page;
  final List<ReaderNavigatorAnnotation> annotations;
  final Set<PageId>? visiblePages;
  final List<ComicChapter>? chapters;
  final String? chaptersStatus;
  final VoidCallback? onRetryChapters;
  final bool canEditDocument;
  @override
  State<ReaderNavigator> createState() => _ReaderNavigatorState();
}

class _ReaderNavigatorState extends State<ReaderNavigator> {
  late final _pageNumber = TextEditingController(text: '${widget.page + 1}');
  late final _notes = ReaderNavigatorNotes(
    widget.annotations,
    currentDocument: widget.document.id,
    visiblePages:
        widget.visiblePages ?? {widget.document.pageAt(widget.page).id},
  );
  late var _scope = _notes.initialScope;
  String? _error;
  void _jump() {
    final page = int.tryParse(_pageNumber.text);
    if (page == null || page < 1 || page > widget.document.pageCount) {
      setState(
        () => _error = trf('请输入 1–{pageCount}', {
          'pageCount': widget.document.pageCount,
        }),
      );
      return;
    }
    Navigator.pop(context, page - 1);
  }

  Widget _pageJump() => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _pageNumber,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: tr('跳转页码'),
            suffixText: '/ ${widget.document.pageCount}',
            errorText: _error,
            isDense: true,
          ),
          onSubmitted: (_) => _jump(),
        ),
      ),
      const SizedBox(width: 12),
      FilledButton(onPressed: _jump, child: Text(tr('跳转'))),
    ],
  );

  @override
  void dispose() {
    _pageNumber.dispose();
    super.dispose();
  }

  Widget _annotationList(List<ReaderNavigatorAnnotation> items, String empty) {
    if (items.isEmpty) {
      return Center(child: Text(empty, style: const TextStyle(fontSize: 13)));
    }
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return ListTile(
          title: Text(
            item.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          subtitle: Text(item.detail),
          onTap: () => Navigator.pop(context, item.annotation),
        );
      },
    );
  }

  Widget _chapterStatus(String status) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    children: [
      Text(status, style: const TextStyle(fontSize: 13)),
      if (widget.onRetryChapters case final retry?)
        TextButton(onPressed: retry, child: Text(tr('重试目录'))),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final bookmarks = widget.annotations
        .where((item) => item.annotation.kind == AnnotationKind.bookmark)
        .toList(growable: false);
    final chapters =
        widget.chapters ??
        widget.document.embeddedComicInfo?.chapters ??
        const [];
    final activeChapter = readerChapterIndexForPage(chapters, widget.page);
    final pagesTab = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        _pageJump(),
        Padding(
          padding: EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(
            tr('系列书签'),
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: _annotationList(bookmarks, tr('这个系列还没有页面书签。'))),
      ],
    );
    final notesCount = _notes.series.length;
    final notesTab = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CNSegmentedButton<ReaderNavigatorScope>(
          segments: [
            for (final scope in ReaderNavigatorScope.values)
              ButtonSegment(value: scope, label: Text(_notes.label(scope))),
          ],
          selected: {_scope},
          onSelectionChanged: (value) => setState(() => _scope = value.single),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _annotationList(_notes.forScope(_scope), _scope.emptyLabel),
        ),
      ],
    );
    return DefaultTabController(
      length: 3,
      child: CNDialog(
        title: Row(
          children: [
            Expanded(child: Text(tr('导航'))),
            IconButton(
              tooltip: tr('关闭导航'),
              onPressed: () => Navigator.pop(context),
              icon: const Icon(CupertinoIcons.xmark, size: 16),
            ),
          ],
        ),
        scrollable: false,
        actions: [
          if (widget.canEditDocument)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, ReaderNavigatorAction.editDocument),
              child: Text(tr('章节与资料…')),
            ),
        ],
        content: SizedBox(
          width: 520,
          height: 440,
          child: Builder(
            builder: (context) {
              final tabs = DefaultTabController.of(context);
              final integratedHeading =
                  Theme.of(context).platform == TargetPlatform.macOS ||
                  CNTheme.usesTouchLayout(context);
              return Column(
                children: [
                  if (integratedHeading)
                    AnimatedBuilder(
                      animation: tabs,
                      builder: (context, _) => CNSegmentedButton<int>(
                        segments: [
                          ButtonSegment(
                            value: 0,
                            label: Text(
                              trf('目录 {chaptersLength}', {
                                'chaptersLength': chapters.length,
                              }),
                            ),
                          ),
                          ButtonSegment(
                            value: 1,
                            label: Text(
                              trf('笔记 {notesCount}', {
                                'notesCount': notesCount,
                              }),
                            ),
                          ),
                          ButtonSegment(value: 2, label: Text(tr('页面'))),
                        ],
                        selected: {tabs.index},
                        onSelectionChanged: (value) =>
                            tabs.animateTo(value.single),
                      ),
                    )
                  else
                    TabBar(
                      tabs: [
                        Tab(
                          text: trf('目录 {chaptersLength}', {
                            'chaptersLength': chapters.length,
                          }),
                        ),
                        Tab(
                          text: trf('笔记 {notesCount}', {
                            'notesCount': notesCount,
                          }),
                        ),
                        Tab(text: tr('页面')),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: TabBarView(
                      children: [
                        if (chapters.isEmpty)
                          Center(
                            child: _chapterStatus(
                              widget.chaptersStatus ?? tr('此卷没有可用的章节目录'),
                            ),
                          )
                        else
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (widget.chaptersStatus case final status?)
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: _chapterStatus(status),
                                ),
                              Expanded(
                                child: ListView.builder(
                                  itemCount: chapters.length,
                                  itemBuilder: (context, index) {
                                    final chapter = chapters[index];
                                    return ListTile(
                                      selected: index == activeChapter,
                                      dense: true,
                                      title: Text(chapter.title),
                                      trailing: Text(
                                        trf('第 {pageIndex} 页', {
                                          'pageIndex': chapter.pageIndex + 1,
                                        }),
                                      ),
                                      onTap: () => Navigator.pop(
                                        context,
                                        chapter.pageIndex,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        notesTab,
                        pagesTab,
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
