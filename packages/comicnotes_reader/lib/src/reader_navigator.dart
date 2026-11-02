import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

/// Uses existing page metadata only; opening navigation never fetches images.
class ReaderNavigator extends StatefulWidget {
  const ReaderNavigator({
    super.key,
    required this.document,
    required this.page,
    required this.annotations,
  });
  final ComicDocument document;
  final int page;
  final List<Annotation> annotations;
  @override
  State<ReaderNavigator> createState() => _ReaderNavigatorState();
}

class _ReaderNavigatorState extends State<ReaderNavigator> {
  late final _pageNumber = TextEditingController(text: '${widget.page + 1}');
  late final _pages = ScrollController(initialScrollOffset: widget.page * 52.0);
  String? _error;
  void _jump() {
    final page = int.tryParse(_pageNumber.text);
    if (page == null || page < 1 || page > widget.document.pageCount) {
      setState(() => _error = '请输入 1–${widget.document.pageCount}');
      return;
    }
    Navigator.pop(context, page - 1);
  }

  @override
  void dispose() {
    _pageNumber.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notes = [
      for (final note in widget.annotations)
        for (var i = 0; i < widget.document.pageCount; i++)
          if (widget.document.pageAt(i).id == note.pageId) (note, i),
    ];
    notes.sort((a, b) => a.$2.compareTo(b.$2));
    return Dialog(
      child: SizedBox(
        width: 520,
        height: 540,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: DefaultTabController(
            length: 2,
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '页面与笔记',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭目录',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _pageNumber,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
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
                ),
                const SizedBox(height: 12),
                TabBar(
                  tabs: [
                    Tab(text: '页面 ${widget.document.pageCount}'),
                    Tab(text: '笔记 ${notes.length}'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      ListView.builder(
                        controller: _pages,
                        itemExtent: 52,
                        itemCount: widget.document.pageCount,
                        itemBuilder: (context, index) => ListTile(
                          selected: index == widget.page,
                          leading: SizedBox(
                            width: 30,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          title: Text(
                            '第 ${index + 1} 页',
                            style: const TextStyle(fontSize: 13),
                          ),
                          subtitle: Text(
                            widget.document.pages[index].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: index == widget.page
                              ? const Icon(Icons.check, size: 16)
                              : null,
                          onTap: () => Navigator.pop(context, index),
                        ),
                      ),
                      if (notes.isEmpty)
                        const Center(
                          child: Text(
                            '还没有笔记，使用铅笔框选区域即可添加。',
                            style: TextStyle(fontSize: 13),
                          ),
                        )
                      else
                        ListView.builder(
                          itemCount: notes.length,
                          itemBuilder: (context, index) {
                            final (note, page) = notes[index];
                            return ListTile(
                              title: Text(
                                note.body.isNotEmpty
                                    ? note.body
                                    : switch (note.kind) {
                                        AnnotationKind.region => '画面收藏',
                                        AnnotationKind.pageNote => '整页笔记',
                                        AnnotationKind.bookmark => '页面书签',
                                      },
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              subtitle: Text('第 ${page + 1} 页'),
                              onTap: () => Navigator.pop(context, page),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
