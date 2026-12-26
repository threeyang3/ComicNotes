import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<void> showWebReadingHistory(
  BuildContext context, {
  required WebComicStore store,
  required Map<String, String> sourceNames,
  required Future<void> Function(BuildContext, WebHistoryEntry) resume,
  String? source,
}) => Navigator.push(
  context,
  webComicEntryRoute<void>(
    (_) => _WebReadingHistory(
      store: store,
      sourceNames: sourceNames,
      resume: resume,
      source: source,
    ),
  ),
);

class _WebReadingHistory extends StatefulWidget {
  const _WebReadingHistory({
    required this.store,
    required this.sourceNames,
    this.source,
    required this.resume,
  });
  final String? source;
  final WebComicStore store;
  final Map<String, String> sourceNames;
  final Future<void> Function(BuildContext, WebHistoryEntry) resume;
  @override
  State<_WebReadingHistory> createState() => _WebReadingHistoryState();
}

class _WebReadingHistoryState extends State<_WebReadingHistory> {
  static const _batch = 40;
  final _entries = <WebHistoryEntry>[];
  bool _more = false;
  final _search = TextEditingController();
  String _query = '';

  void _filter() {
    final query = _search.text.trim();
    if (_query == query) return;
    setState(() {
      _query = query;
      _entries.clear();
      _read(_batch);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _read(_batch);
  }

  void _read(int count) {
    final rows = widget.store.history(
      before: _entries.lastOrNull,
      query: _query,
      source: widget.source,
      limit: count + 1,
    );
    _more = rows.length > count;
    _entries.addAll(rows.take(count));
  }

  Future<void> _resume(WebHistoryEntry entry) async {
    await widget.resume(context, entry);
    if (!mounted) return;
    setState(() {
      final count = _entries.length;
      _entries.clear();
      _read(count);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CNPalette.of(context).canvas,
    appBar: webComicBar(context, tr('阅读历史')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: CNSpace.md,
              vertical: CNSpace.xs,
            ),
            child: WebComicSearchField(
              controller: _search,
              submit: _filter,
              reset: _filter,
              hint: tr('搜索作品或章节'),
            ),
          ),
          Expanded(
            child: _entries.isEmpty
                ? _query.isNotEmpty
                      ? CNEmptyState(title: tr('没有找到相关作品'))
                      : CNEmptyState(
                          title: tr('还没有在线阅读记录'),
                          description: tr('打开漫画章节后，可以在这里继续阅读。'),
                        )
                : ListView.separated(
                    key: ValueKey(_query),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    itemCount: _entries.length + (_more ? 1 : 0),
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      if (index == _entries.length) {
                        return TextButton(
                          onPressed: () => setState(() => _read(_batch)),
                          child: Text(tr('更早的记录')),
                        );
                      }
                      final entry = _entries[index];
                      final sourceName = widget.sourceNames[entry.source];
                      final date = DateTime.fromMicrosecondsSinceEpoch(
                        entry.seen,
                      );
                      final local = MaterialLocalizations.of(context);
                      return CNMediaRow(
                        title: entry.title,
                        subtitle: [
                          sourceName ?? entry.source,
                          if (entry.chapter.isNotEmpty) entry.chapter,
                          trf('第 {page} 页', {'page': entry.page + 1}),
                          local.formatShortDate(date),
                          local.formatTimeOfDay(TimeOfDay.fromDateTime(date)),
                          if (sourceName == null) tr('需重新导入书源'),
                        ].join(' · '),
                        onTap: sourceName != null ? () => _resume(entry) : null,
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}
