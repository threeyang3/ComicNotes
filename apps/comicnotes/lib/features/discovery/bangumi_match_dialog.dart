import 'dart:async';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import 'series_metadata.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<SeriesMetadata?> showBangumiMatchDialog(
  BuildContext context, {
  required String title,
  required Future<List<SeriesMetadata>> Function(String) search,
  List<SeriesMetadata>? initialResults,
  String? confirmLabel,
}) async => (await showBangumiMatchSelection(
  context,
  title: title,
  search: search,
  initialResults: initialResults,
  confirmLabel: confirmLabel,
))?.metadata;

typedef BangumiMatchSelection = ({SeriesMetadata metadata, bool adoptCover});

Future<BangumiMatchSelection?> showBangumiMatchSelection(
  BuildContext context, {
  required String title,
  required Future<List<SeriesMetadata>> Function(String) search,
  List<SeriesMetadata>? initialResults,
  String? confirmLabel,
  bool? adoptCoverByDefault,
}) => showDialog<BangumiMatchSelection>(
  context: context,
  builder: (_) => _BangumiMatchDialog(
    title: title,
    search: search,
    confirmLabel: confirmLabel ?? tr('匹配此作品'),
    initialResults: initialResults,
    adoptCoverByDefault: adoptCoverByDefault,
  ),
);

class _BangumiMatchDialog extends StatefulWidget {
  const _BangumiMatchDialog({
    required this.title,
    required this.search,
    required this.confirmLabel,
    required this.initialResults,
    this.adoptCoverByDefault,
  });

  final String title;
  final Future<List<SeriesMetadata>> Function(String) search;
  final String confirmLabel;
  final List<SeriesMetadata>? initialResults;
  final bool? adoptCoverByDefault;

  @override
  State<_BangumiMatchDialog> createState() => _BangumiMatchDialogState();
}

class _BangumiMatchDialogState extends State<_BangumiMatchDialog> {
  late final _field = TextEditingController(text: widget.title);
  final _focus = FocusNode();
  int _request = 0;
  String? _submittedQuery;
  bool _loading = false;
  List<SeriesMetadata>? _results;
  SeriesMetadata? _selected;
  String? _error;
  late bool _adoptCover = widget.adoptCoverByDefault ?? false;

  String get _query => _field.text.trim();

  @override
  void initState() {
    super.initState();
    _results = widget.initialResults;
    if (_results != null) _submittedQuery = _query;
    _field.addListener(_queryChanged);
    AppLocale.addListener(_languageChanged);
    if (_results == null && _query.isNotEmpty) unawaited(_search());
  }

  @override
  void dispose() {
    AppLocale.removeListener(_languageChanged);
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _languageChanged() {
    if (!mounted) return;
    final submitted = _submittedQuery != null;
    _submittedQuery = null;
    _queryChanged();
    if (submitted) unawaited(_search());
  }

  void _queryChanged() {
    if (_query == _submittedQuery) return;
    setState(() {
      ++_request;
      _submittedQuery = null;
      _loading = false;
      _results = null;
      _selected = null;
      _error = null;
    });
  }

  Future<void> _search() async {
    final query = _query;
    if (query.isEmpty || _loading) return;
    final request = ++_request;
    setState(() {
      _submittedQuery = query;
      _loading = true;
      _results = null;
      _selected = null;
      _error = null;
    });
    try {
      final results = await widget.search(query);
      if (!mounted || request != _request) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = switch (error) {
          FormatException(:final message) => message,
          HttpException(:final message) => message,
          _ => trf('暂时无法搜索 {source}，请重试。', {
            'source': AppLocale.isJapanese ? tr('日文维基百科') : 'Bangumi',
          }),
        };
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = CNTheme.usesDesktopControls(context);
    final results = _results;
    final selected = _selected;
    final canAdoptCover = selected?.canAdoptCover ?? false;
    final showCoverChoice =
        widget.adoptCoverByDefault != null && selected != null;
    final resultHeight = (MediaQuery.sizeOf(context).height - 280)
        .clamp(112.0, 420.0)
        .toDouble();
    return CNDialog(
      scrollable: false,
      maxWidth: 660,
      title: mac
          ? Text(AppLocale.isJapanese ? tr('匹配在线漫画资料') : tr('匹配 Bangumi 漫画'))
          : Text(
              AppLocale.isJapanese ? tr('匹配在线漫画资料') : tr('匹配 Bangumi 漫画'),
              style: CNTypography.title.copyWith(color: palette.textPrimary),
            ),
      content: SizedBox(
        width: 600,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('bangumi-match-search'),
                    controller: _field,
                    focusNode: _focus,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      hintText: tr('作品名、条目链接或 ID'),
                      prefixIcon: const Icon(CupertinoIcons.search, size: 17),
                      suffixIcon: _field.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: tr('清除搜索'),
                              onPressed: () {
                                _field.clear();
                                _focus.requestFocus();
                              },
                              icon: const Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 16,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: CNSpace.xs),
                OutlinedButton(
                  onPressed: _query.isEmpty || _loading ? null : _search,
                  child: Text(tr('搜索')),
                ),
              ],
            ),
            const SizedBox(height: CNSpace.md),
            Divider(height: 1, color: palette.separator),
            if (results != null && results.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: resultHeight),
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, candidate) in results.indexed) ...[
                        if (index > 0)
                          Divider(height: 1, color: palette.separator),
                        BangumiCandidateRow(
                          candidate: candidate,
                          selected: selected?.identity == candidate.identity,
                          onSelected: () => setState(() {
                            _selected = candidate;
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              SizedBox(
                height: resultHeight.clamp(112.0, 144.0).toDouble(),
                child: _searchStatus(context),
              ),
            if (showCoverChoice)
              CNCheckboxListTile(
                key: const ValueKey('bangumi-adopt-cover'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(tr('同时采用此作品封面')),
                value: canAdoptCover && _adoptCover,
                onChanged: canAdoptCover
                    ? (value) => setState(() => _adoptCover = value ?? false)
                    : null,
              ),
            Divider(height: 1, color: palette.separator),
            if (results != null && results.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: CNSpace.xs),
                child: Text(
                  trf('{resultsLength} 个候选作品', {
                    'resultsLength': results.length,
                  }),
                  style: CNTypography.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.pop<BangumiMatchSelection>(context, (
                  metadata: selected,
                  adoptCover: showCoverChoice && canAdoptCover && _adoptCover,
                )),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }

  Widget _searchStatus(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = CNTheme.usesDesktopControls(context);
    final error = _error;
    final (title, detail) = switch ((_loading, error, _results)) {
      (true, _, _) => (
        trf('正在搜索 {source}', {
          'source': AppLocale.isJapanese ? tr('日文维基百科') : 'Bangumi',
        }),
        null,
      ),
      (_, final String error, _) => (tr('搜索未完成'), error),
      (_, _, final List<SeriesMetadata> _) => (
        tr('未找到漫画条目'),
        AppLocale.isJapanese
            ? tr('支持系列、单行本和短篇。试试原名、其他译名，或粘贴维基百科 / Bangumi 条目链接。')
            : tr('支持系列、单行本和短篇。试试原名、其他译名，或粘贴 Bangumi 条目链接 / ID。'),
      ),
      _ => (
        tr('查找漫画条目'),
        AppLocale.isJapanese
            ? tr('输入作品名，或粘贴维基百科 / Bangumi 条目链接。')
            : tr('输入作品名、Bangumi 条目链接或 ID。'),
      ),
    };
    if (mac && !_loading) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(CNSpace.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Semantics(
              liveRegion: true,
              child: CNNotice(
                title: title,
                detail: detail,
                kind: error == null ? CNNoticeKind.info : CNNoticeKind.error,
              ),
            ),
          ),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(CNSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading) ...[
              if (mac)
                const CupertinoActivityIndicator(radius: 9)
              else
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const SizedBox(height: CNSpace.xs),
            ],
            Text(
              title,
              style: CNTypography.headline.copyWith(color: palette.textPrimary),
            ),
            if (detail != null) ...[
              const SizedBox(height: CNSpace.xxs),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class BangumiCandidateRow extends StatelessWidget {
  const BangumiCandidateRow({
    super.key,
    required this.candidate,
    required this.selected,
    this.onSelected,
  });

  final SeriesMetadata candidate;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    final original = candidate.originalTitle;
    final image = candidate.thumbnail;
    final date = candidate.releaseDate;
    final publication = candidate.publicationLabel;
    final description = [
      if (original.isNotEmpty && original != candidate.title) original,
      if (candidate.author.isNotEmpty) candidate.author,
    ].join(' · ');
    final placeholder = ColoredBox(
      color: palette.hover,
      child: Center(
        child: Icon(CupertinoIcons.book, color: palette.textTertiary, size: 19),
      ),
    );
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? palette.selected : Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onSelected,
          child: Padding(
            padding: const EdgeInsets.all(CNSpace.xs),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: CNRadius.card,
                  child: SizedBox(
                    width: 46,
                    height: 66,
                    child: image == null
                        ? placeholder
                        : Image.network(
                            image,
                            fit: BoxFit.cover,
                            cacheWidth: 92,
                            excludeFromSemantics: true,
                            errorBuilder: (_, _, _) => placeholder,
                          ),
                  ),
                ),
                const SizedBox(width: CNSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        candidate.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: CNTypography.headline.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                      if (description.isNotEmpty)
                        Text(
                          description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: secondary,
                        ),
                      const SizedBox(height: CNSpace.xxs),
                      Wrap(
                        spacing: CNSpace.xs,
                        runSpacing: CNSpace.xxs,
                        children: [
                          Text(candidate.category, style: secondary),
                          Text(
                            candidate.publisher ?? tr('出版社未收录'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: secondary,
                          ),
                          if (date != null) Text(date, style: secondary),
                        ],
                      ),
                      if (publication != null)
                        Text(
                          publication,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: secondary,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: CNSpace.xs),
                Icon(
                  selected
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.circle,
                  color: selected ? palette.accent : palette.textTertiary,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
