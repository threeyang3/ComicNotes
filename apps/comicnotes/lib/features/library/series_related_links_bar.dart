import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/series_web_link.dart';
import '../discovery/series_metadata_panel.dart';
import 'series_link_icons.dart';
import 'series_related_links_store.dart';

typedef SeriesRelatedLinksBuilder =
    Widget Function(SeriesId id, {int? bangumiId, bool inTable});

typedef _TableLink = ({String label, Widget icon, VoidCallback open});

class SeriesRelatedLinksBar extends StatefulWidget {
  const SeriesRelatedLinksBar({
    super.key,
    required this.seriesId,
    required this.store,
    required this.icons,
    this.bangumiId,
    this.inTable = false,
  });

  final SeriesId seriesId;
  final SeriesRelatedLinksStore store;
  final SeriesLinkIcons icons;
  final int? bangumiId;
  final bool inTable;

  @override
  State<SeriesRelatedLinksBar> createState() => _SeriesRelatedLinksBarState();
}

enum _LinkAction { edit, copy, remove, manage }

typedef _LinkDraft = ({String url, String label});

String _linkEditorTitle(SeriesRelatedLink? link) =>
    link == null ? tr('添加网页书签') : tr('编辑网页书签');

String? _webAddressError(String? input) =>
    parseSeriesWebUrl(input ?? '') == null
    ? tr('请输入完整的 HTTP 或 HTTPS 网页地址。')
    : null;

class _SeriesRelatedLinksBarState extends State<SeriesRelatedLinksBar> {
  List<SeriesRelatedLink> get _links => widget.store.linksFor(widget.seriesId);

  @override
  Widget build(BuildContext context) {
    final links = _links;
    final bangumiId = widget.bangumiId;
    if (widget.inTable) return _tableIcons(links, bangumiId);
    if (CNTheme.usesTouchLayout(context)) {
      return _readingLinks(links, bangumiId);
    }
    final palette = CNPalette.of(context);
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (bangumiId != null) BangumiSubjectLink(id: bangumiId),
        for (final link in links)
          GestureDetector(
            key: ValueKey(link.id),
            onSecondaryTapDown: (details) =>
                _showActions(link, details.globalPosition),
            onLongPressStart: (details) =>
                _showActions(link, details.globalPosition),
            child: _iconButton(
              tooltip: [?link.label, link.uri.host].join('\n'),
              icon: _siteIcon(link.uri),
              onPressed: () => _open(link),
            ),
          ),
        _iconButton(
          tooltip: tr('添加网页书签'),
          icon: Icon(
            CupertinoIcons.add,
            size: 17,
            color: palette.textSecondary,
          ),
          onPressed: () => _edit(),
        ),
      ],
    );
  }

  Widget _readingLinks(List<SeriesRelatedLink> links, int? bangumiId) {
    final style = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      visualDensity: VisualDensity.standard,
    );
    return Wrap(
      spacing: 4,
      children: [
        if (bangumiId != null)
          TextButton.icon(
            onPressed: () => openBangumiSubject(bangumiId),
            style: style,
            icon: const BangumiSubjectIcon(),
            label: const Text('Bangumi'),
          ),
        for (final link in links)
          TextButton.icon(
            onPressed: () => _open(link),
            style: style,
            icon: _siteIcon(link.uri),
            label: Text(link.label ?? link.uri.host),
          ),
      ],
    );
  }

  Widget _tableIcons(List<SeriesRelatedLink> links, int? bangumiId) {
    final items = <_TableLink>[
      if (bangumiId != null)
        (
          label: tr('打开 Bangumi 条目'),
          icon: const BangumiSubjectIcon(),
          open: () => openBangumiSubject(bangumiId),
        ),
      for (final link in links)
        (
          label: [?link.label, link.uri.host].join(' · '),
          icon: _siteIcon(link.uri),
          open: () => _open(link),
        ),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    const buttonSize = 24.0;
    return LayoutBuilder(
      builder: (context, bounds) {
        final capacity = (bounds.maxWidth / buttonSize).floor();
        final visible = capacity >= items.length
            ? items.length
            : (capacity - 1).clamp(0, items.length);
        final hidden = items.skip(visible).toList();
        return Row(
          children: [
            for (final item in items.take(visible))
              _iconButton(
                tooltip: item.label,
                icon: item.icon,
                onPressed: item.open,
                size: buttonSize,
              ),
            if (hidden.isNotEmpty && capacity > 0)
              CNPopupMenuButton<int>(
                tooltip: tr('更多相关链接'),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(buttonSize),
                  minimumSize: const Size.square(buttonSize),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(CupertinoIcons.ellipsis, size: 16),
                onSelected: (index) => hidden[index].open(),
                itemBuilder: (_) => [
                  for (final (index, item) in hidden.indexed)
                    PopupMenuItem(
                      value: index,
                      child: Row(
                        spacing: 8,
                        children: [
                          item.icon,
                          Flexible(
                            child: Text(
                              item.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _iconButton({
    required String tooltip,
    required Widget icon,
    required VoidCallback onPressed,
    double size = 30,
  }) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: Size.square(size),
      fixedSize: Size.square(size),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: icon,
  );

  Widget _siteIcon(Uri uri) {
    final fallback = Icon(
      CupertinoIcons.globe,
      size: 18,
      color: CNPalette.of(context).textSecondary,
    );
    final asset = SeriesLinkIcons.assetFor(uri);
    if (asset != null) {
      return Image.asset(
        asset,
        width: 18,
        height: 18,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    final cached = widget.icons.imageFor(uri);
    if (cached == null) return fallback;
    return Image(
      image: cached,
      width: 18,
      height: 18,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  Future<void> _open(SeriesRelatedLink link) async {
    if (await openSeriesWebLink(link.url) || !mounted) return;
    if (CNTheme.usesTouchLayout(context)) {
      await Clipboard.setData(ClipboardData(text: link.url));
      _notify(tr('无法打开网页，已复制网址。'), kind: CNNoticeKind.error);
      return;
    }
    _notify(tr('无法打开网页。可从书签菜单复制网址。'), kind: CNNoticeKind.error);
  }

  void _notify(String message, {CNNoticeKind kind = CNNoticeKind.success}) {
    if (mounted) {
      cnShowNotice(context, CNNotice(title: message, kind: kind));
    }
  }

  Future<Object?> _showEditor(SeriesRelatedLink? link) async {
    final canManage = link == null && _links.isNotEmpty;
    if (CNNativeForms.available) {
      try {
        var url = link?.url ?? '';
        var label = link?.label ?? '';
        var validation = '';
        while (mounted) {
          final values = await CNNativeForms.show(
            title: _linkEditorTitle(link),
            message: validation,
            secondaryAction: canManage ? tr('管理书签…') : null,
            fields: [
              {
                'id': 'url',
                'label': tr('网页地址'),
                'placeholder': 'https://…',
                'value': url,
                'required': true,
              },
              {'id': 'label', 'label': tr('名称／备注（可选）'), 'value': label},
            ],
          );
          if (values == null || !mounted) return null;
          if (canManage && values['_secondary'] == true) {
            return _LinkAction.manage;
          }
          url = values['url'] as String? ?? '';
          label = values['label'] as String? ?? '';
          final error = _webAddressError(url);
          if (error == null) return (url: url, label: label);
          validation = error;
        }
        return null;
      } on MissingPluginException {
        // A preview or older host can still use the in-app editor.
      } on PlatformException catch (error) {
        _notify(error.message ?? tr('书签编辑窗口未能打开。'), kind: CNNoticeKind.error);
        return null;
      }
    }
    if (!mounted) return null;
    return showDialog<Object>(
      context: context,
      builder: (_) => _LinkEditor(link: link, canManage: canManage),
    );
  }

  Future<void> _edit([SeriesRelatedLink? link]) async {
    final seriesId = widget.seriesId;
    final store = widget.store;
    final result = await _showEditor(link);
    if (!mounted ||
        result == null ||
        widget.seriesId != seriesId ||
        widget.store != store) {
      return;
    }
    if (result == _LinkAction.manage) {
      await _manage();
      return;
    }
    final draft = result as _LinkDraft;
    try {
      final saved = link == null
          ? store.add(seriesId, url: draft.url, label: draft.label)
          : store.edit(seriesId, link.id, url: draft.url, label: draft.label);
      setState(() {});
      if (saved.url != link?.url) unawaited(_fetchIcon(saved.uri));
    } catch (_) {
      _notify(tr('书签未能保存。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _fetchIcon(Uri uri) async {
    final fetched = await widget.icons.fetch(uri);
    if (mounted && fetched) setState(() {});
  }

  Future<void> _showActions(SeriesRelatedLink link, Offset point) async {
    final action = await cnShowMenu<_LinkAction>(
      context: context,
      globalPosition: point,
      items: _linkActions(includeManage: true),
    );
    if (mounted && action != null) await _perform(action, link);
  }

  Future<void> _perform(_LinkAction action, SeriesRelatedLink link) async {
    switch (action) {
      case _LinkAction.edit:
        await _edit(link);
      case _LinkAction.copy:
        await Clipboard.setData(ClipboardData(text: link.url));
        _notify(tr('已复制网址。'));
      case _LinkAction.remove:
        final confirmed = await cnConfirm(
          context,
          title: tr('删除书签？'),
          message: link.label ?? link.uri.host,
          confirm: tr('删除'),
          destructive: true,
        );
        if (mounted && confirmed == true) {
          _change(() => widget.store.remove(widget.seriesId, link.id));
        }
      case _LinkAction.manage:
        await _manage();
    }
  }

  void _change(VoidCallback operation) {
    try {
      operation();
      setState(() {});
    } catch (_) {
      _notify(tr('书签未能更新。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _manage() => showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        final links = _links;
        return CNDialog(
          title: Text(tr('管理网页书签')),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(
              children: [
                for (final (index, link) in links.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _siteIcon(link.uri),
                    title: Text(link.label ?? link.uri.host),
                    subtitle: Text(
                      link.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (offset, label, icon) in [
                          (-1, tr('上移'), CupertinoIcons.chevron_up),
                          (1, tr('下移'), CupertinoIcons.chevron_down),
                        ])
                          IconButton(
                            tooltip: label,
                            icon: Icon(icon),
                            onPressed:
                                index + offset < 0 ||
                                    index + offset >= links.length
                                ? null
                                : () {
                                    _change(
                                      () => widget.store.move(
                                        widget.seriesId,
                                        link.id,
                                        offset,
                                      ),
                                    );
                                    refresh(() {});
                                  },
                          ),
                        CNPopupMenuButton<_LinkAction>(
                          tooltip: tr('书签操作'),
                          itemBuilder: (_) => _linkActions(),
                          onSelected: (action) async {
                            await _perform(action, link);
                            if (context.mounted) refresh(() {});
                          },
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
              child: Text(tr('完成')),
            ),
          ],
        );
      },
    ),
  );
}

List<PopupMenuEntry<_LinkAction>> _linkActions({bool includeManage = false}) =>
    [
      PopupMenuItem(value: _LinkAction.edit, child: Text(tr('编辑书签…'))),
      PopupMenuItem(value: _LinkAction.copy, child: Text(tr('复制网址'))),
      PopupMenuItem(value: _LinkAction.remove, child: Text(tr('删除书签…'))),
      if (includeManage)
        PopupMenuItem(value: _LinkAction.manage, child: Text(tr('管理书签…'))),
    ];

class _LinkEditor extends StatefulWidget {
  const _LinkEditor({this.link, required this.canManage});

  final SeriesRelatedLink? link;
  final bool canManage;

  @override
  State<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends State<_LinkEditor> {
  final _form = GlobalKey<FormState>();
  late final _url = TextEditingController(text: widget.link?.url);
  late final _label = TextEditingController(text: widget.link?.label);

  @override
  void dispose() {
    _url.dispose();
    _label.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.currentState!.validate()) {
      Navigator.pop<_LinkDraft>(context, (url: _url.text, label: _label.text));
    }
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(_linkEditorTitle(widget.link)),
    scrollable: true,
    content: SizedBox(
      width: 390,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: tr('网页地址'),
                hintText: 'https://…',
              ),
              validator: _webAddressError,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _label,
              decoration: InputDecoration(labelText: tr('名称／备注（可选）')),
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.canManage)
        TextButton(
          onPressed: () => Navigator.pop(context, _LinkAction.manage),
          child: Text(tr('管理书签…')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('保存'))),
    ],
  );
}
