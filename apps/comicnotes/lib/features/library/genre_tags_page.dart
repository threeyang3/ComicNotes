import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageToolsBuilder;

/// A stable system-color accent for a genre, independent of list order.
Color genreTagColor(String tag, {required bool dark}) {
  const light = [
    Color(0xff007aff),
    Color(0xff008d9e),
    Color(0xff27813b),
    Color(0xffad6500),
    Color(0xffc34d14),
    Color(0xffc13b67),
    Color(0xff8a46bf),
    Color(0xff5856b4),
  ];
  const night = [
    Color(0xff64b5ff),
    Color(0xff64cbd7),
    Color(0xff77ce8a),
    Color(0xffe7bb61),
    Color(0xffffaa78),
    Color(0xffed8eae),
    Color(0xffc89ae9),
    Color(0xffa9a6ed),
  ];
  var hash = 2166136261;
  for (final rune in tag.runes) {
    hash = ((hash ^ rune) * 16777619) & 0xffffffff;
  }
  return (dark ? night : light)[hash % light.length];
}

/// A genre directory, kept out of the sidebar so large collections stay usable.
class GenreTagsPage extends StatefulWidget {
  const GenreTagsPage({
    super.key,
    required this.tagCounts,
    required this.onSelected,
    this.searchController,
    this.pageTools,
    this.showHeading = true,
  });
  final Map<String, int> tagCounts;
  final ValueChanged<String> onSelected;
  final TextEditingController? searchController;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;

  @override
  State<GenreTagsPage> createState() => _GenreTagsPageState();
}

class _GenreTagsPageState extends State<GenreTagsPage> {
  late TextEditingController _search;
  late bool _ownsSearch;
  final _searchFocus = FocusNode(debugLabel: 'genre-tag-search');

  @override
  void initState() {
    super.initState();
    _attachSearch(widget.searchController);
  }

  void _attachSearch(TextEditingController? controller, {String text = ''}) {
    _ownsSearch = controller == null;
    _search = controller ?? TextEditingController(text: text);
    _search.addListener(_searchChanged);
  }

  void _searchChanged() => setState(() {});

  @override
  void didUpdateWidget(covariant GenreTagsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchController != widget.searchController) {
      final text = _search.text;
      _search.removeListener(_searchChanged);
      if (_ownsSearch) _search.dispose();
      _attachSearch(widget.searchController, text: text);
    }
  }

  @override
  void dispose() {
    _search.removeListener(_searchChanged);
    if (_ownsSearch) _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final query = japaneseSearchKey(_search.text.trim());
    final tags =
        widget.tagCounts.keys
            .where((tag) => japaneseSearchKey(tag).contains(query))
            .toList()
          ..sort((a, b) {
            final count = widget.tagCounts[b]!.compareTo(widget.tagCounts[a]!);
            return count == 0 ? a.compareTo(b) : count;
          });
    final heading = Text(
      tr('题材标签'),
      style: Theme.of(context).textTheme.displaySmall!.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 12, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.pageTools case final buildTools?)
                    LibraryPageHeading(heading: heading, buildTools: buildTools)
                  else if (widget.showHeading)
                    heading,
                  const SizedBox(height: 18),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: _searchField(),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    query.isEmpty
                        ? trf('{count} 个标签', {'count': widget.tagCounts.length})
                        : trf('{count} 个匹配标签', {'count': tags.length}),
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: tags.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.tag,
                                size: 30,
                                color: palette.textTertiary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                widget.tagCounts.isEmpty
                                    ? tr('还没有题材标签')
                                    : tr('没有找到匹配的标签'),
                                style: TextStyle(
                                  fontSize: 15,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                widget.tagCounts.isEmpty
                                    ? tr('为作品匹配 Bangumi 信息后，可在这里按题材浏览。')
                                    : tr('试试其他关键词，或清除搜索查看全部标签。'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : GridView.builder(
                      key: const PageStorageKey('genre-tag-grid'),
                      padding: EdgeInsets.fromLTRB(
                        MediaQuery.sizeOf(context).width < 520 ? 16 : 32,
                        0,
                        MediaQuery.sizeOf(context).width < 520 ? 16 : 24,
                        28,
                      ),
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 240,
                        mainAxisExtent:
                            (24 +
                                    MediaQuery.textScalerOf(context).scale(14) *
                                        1.3 +
                                    3 +
                                    MediaQuery.textScalerOf(context).scale(11) *
                                        1.3)
                                .clamp(64.0, 120.0),
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                      ),
                      itemCount: tags.length,
                      itemBuilder: (context, index) {
                        final tag = tags[index];
                        final color = genreTagColor(tag, dark: palette.dark);
                        return Material(
                          color: color.withValues(
                            alpha: palette.dark ? .10 : .07,
                          ),
                          borderRadius: BorderRadius.circular(9),
                          child: InkWell(
                            key: ValueKey('genre-tag-$tag'),
                            borderRadius: BorderRadius.circular(9),
                            onTap: () => widget.onSelected(tag),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    CupertinoIcons.tag_fill,
                                    size: 18,
                                    color: color,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tag,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: palette.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          trf('{count} 个作品', {
                                            'count': widget.tagCounts[tag],
                                          }),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    CupertinoIcons.chevron_right,
                                    size: 11,
                                    color: palette.textTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchField() => Focus(
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          _searchFocus.hasFocus &&
          _search.text.isNotEmpty) {
        _search.clear();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: TextField(
      key: const ValueKey('genre-tag-search'),
      controller: _search,
      focusNode: _searchFocus,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: tr('搜索题材标签'),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 40,
        ),
        prefixIcon: const Icon(CupertinoIcons.search, size: 16),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: tr('清除标签搜索'),
                icon: const Icon(CupertinoIcons.xmark_circle_fill, size: 15),
                onPressed: () {
                  _search.clear();
                  _searchFocus.requestFocus();
                },
              ),
      ),
    ),
  );
}
