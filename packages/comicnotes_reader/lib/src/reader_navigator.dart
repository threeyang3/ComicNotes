import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

/// A saved annotation and its destination label in the reader's series.
class ReaderNavigatorAnnotation {
  const ReaderNavigatorAnnotation({
    required this.annotation,
    required this.pageIndex,
    required this.volumeLabel,
  });

  final Annotation annotation;
  final int? pageIndex;
  final String volumeLabel;

  String get title => annotation.title.trim().isNotEmpty
      ? annotation.title
      : annotation.body.isNotEmpty
      ? annotation.body
      : switch (annotation.kind) {
          AnnotationKind.region => '画面收藏',
          AnnotationKind.pageNote => '整页笔记',
          AnnotationKind.bookmark => '页面书签',
        };

  String get detail => [
    if (volumeLabel.isNotEmpty) volumeLabel,
    if (pageIndex case final page?) '第 ${page + 1} 页' else '页码待核对',
  ].join(' · ');
}

enum ReaderNavigatorAction { editDocument }

/// Uses existing page metadata only; opening navigation never fetches images.
class ReaderNavigator extends StatefulWidget {
  const ReaderNavigator({
    super.key,
    required this.document,
    required this.page,
    required this.annotations,
    this.chapters,
    this.canEditDocument = false,
  });
  final ComicDocument document;
  final int page;
  final List<ReaderNavigatorAnnotation> annotations;
  final List<ComicChapter>? chapters;
  final bool canEditDocument;
  @override
  State<ReaderNavigator> createState() => _ReaderNavigatorState();
}

class _ReaderNavigatorState extends State<ReaderNavigator> {
  late final _pageNumber = TextEditingController(text: '${widget.page + 1}');
  String? _error;
  void _jump() {
    final page = int.tryParse(_pageNumber.text);
    if (page == null || page < 1 || page > widget.document.pageCount) {
      setState(() => _error = '请输入 1–${widget.document.pageCount}');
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
            labelText: '跳转页码',
            suffixText: '/ ${widget.document.pageCount}',
            errorText: _error,
            isDense: true,
          ),
          onSubmitted: (_) => _jump(),
        ),
      ),
      const SizedBox(width: 12),
      FilledButton(onPressed: _jump, child: const Text('跳转')),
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

  @override
  Widget build(BuildContext context) {
    final notes = <ReaderNavigatorAnnotation>[];
    final bookmarks = <ReaderNavigatorAnnotation>[];
    for (final item in widget.annotations) {
      (item.annotation.kind == AnnotationKind.bookmark ? bookmarks : notes).add(
        item,
      );
    }
    final chapters =
        widget.chapters ??
        widget.document.embeddedComicInfo?.chapters ??
        const [];
    final pagesTab = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        _pageJump(),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text('系列书签', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        Expanded(child: _annotationList(bookmarks, '这个系列还没有页面书签。')),
      ],
    );
    final notesTab = _annotationList(notes, '这个系列还没有笔记。');
    return DefaultTabController(
      length: 3,
      child: CNDialog(
        title: Row(
          children: [
            const Expanded(child: Text('导航')),
            IconButton(
              tooltip: '关闭导航',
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
              child: const Text('章节与资料…'),
            ),
        ],
        content: SizedBox(
          width: 520,
          height: 440,
          child: Builder(
            builder: (context) {
              final tabs = DefaultTabController.of(context);
              final apple =
                  Theme.of(context).platform == TargetPlatform.macOS ||
                  Theme.of(context).platform == TargetPlatform.iOS;
              return Column(
                children: [
                  if (apple)
                    AnimatedBuilder(
                      animation: tabs,
                      builder: (context, _) => CNSegmentedButton<int>(
                        segments: [
                          ButtonSegment(
                            value: 0,
                            label: Text('目录 ${chapters.length}'),
                          ),
                          ButtonSegment(
                            value: 1,
                            label: Text('笔记 ${notes.length}'),
                          ),
                          const ButtonSegment(value: 2, label: Text('页面')),
                        ],
                        selected: {tabs.index},
                        onSelectionChanged: (value) =>
                            tabs.animateTo(value.single),
                      ),
                    )
                  else
                    TabBar(
                      tabs: [
                        Tab(text: '目录 ${chapters.length}'),
                        Tab(text: '笔记 ${notes.length}'),
                        const Tab(text: '页面'),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: TabBarView(
                      children: [
                        if (chapters.isEmpty)
                          const Center(
                            child: Text(
                              '此卷没有可用的章节目录',
                              style: TextStyle(fontSize: 13),
                            ),
                          )
                        else
                          ListView.builder(
                            itemCount: chapters.length,
                            itemBuilder: (context, index) {
                              final chapter = chapters[index];
                              return ListTile(
                                selected: chapter.pageIndex == widget.page,
                                dense: true,
                                title: Text(chapter.title),
                                trailing: Text('第 ${chapter.pageIndex + 1} 页'),
                                onTap: () =>
                                    Navigator.pop(context, chapter.pageIndex),
                              );
                            },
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
