import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/series_web_link.dart';
import 'series_link_icons.dart';
import 'series_related_links_store.dart';

class SeriesRelatedLinksBar extends StatefulWidget {
  const SeriesRelatedLinksBar({
    super.key,
    required this.seriesId,
    required this.store,
    required this.icons,
  });

  final SeriesId seriesId;
  final SeriesRelatedLinksStore store;
  final SeriesLinkIcons icons;

  @override
  State<SeriesRelatedLinksBar> createState() => _SeriesRelatedLinksBarState();
}

enum _LinkAction { edit, copy, remove, manage }

typedef _LinkDraft = ({String url, String label});

class _SeriesRelatedLinksBarState extends State<SeriesRelatedLinksBar> {
  List<SeriesRelatedLink> get _links => widget.store.linksFor(widget.seriesId);

  @override
  Widget build(BuildContext context) {
    final links = _links;
    final palette = CNPalette.of(context);
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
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
          tooltip: '添加网页书签',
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

  Widget _iconButton({
    required String tooltip,
    required Widget icon,
    required VoidCallback onPressed,
  }) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(30),
      fixedSize: const Size.square(30),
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
    final cached = widget.icons.cached(uri);
    if (cached == null) return fallback;
    return Image.file(
      cached,
      width: 18,
      height: 18,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  Future<void> _open(SeriesRelatedLink link) async {
    if (await openSeriesWebLink(link.url)) return;
    _notify('无法打开网页。可从书签菜单复制网址。');
  }

  void _notify(String message) {
    if (mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _edit([SeriesRelatedLink? link]) async {
    final result = await showDialog<Object>(
      context: context,
      builder: (_) =>
          _LinkEditor(link: link, canManage: link == null && _links.isNotEmpty),
    );
    if (!mounted || result == null) return;
    if (result == _LinkAction.manage) {
      await _manage();
      return;
    }
    final draft = result as _LinkDraft;
    try {
      final saved = link == null
          ? widget.store.add(
              widget.seriesId,
              url: draft.url,
              label: draft.label,
            )
          : widget.store.edit(
              widget.seriesId,
              link.id,
              url: draft.url,
              label: draft.label,
            );
      setState(() {});
      if (saved.url != link?.url) unawaited(_fetchIcon(saved.uri));
    } catch (_) {
      _notify('书签未能保存。');
    }
  }

  Future<void> _fetchIcon(Uri uri) async {
    final fetched = await widget.icons.fetch(uri);
    if (mounted && fetched) setState(() {});
  }

  Future<void> _showActions(SeriesRelatedLink link, Offset point) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = overlay.globalToLocal(point);
    final action = await showMenu<_LinkAction>(
      context: context,
      position: RelativeRect.fromRect(
        local & Size.zero,
        Offset.zero & overlay.size,
      ),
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
        _notify('已复制网址。');
      case _LinkAction.remove:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除书签？'),
            content: Text(link.label ?? link.uri.host),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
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
      _notify('书签未能更新。');
    }
  }

  Future<void> _manage() => showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        final links = _links;
        return AlertDialog(
          title: const Text('管理网页书签'),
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
                          (-1, '上移', Icons.keyboard_arrow_up_rounded),
                          (1, '下移', Icons.keyboard_arrow_down_rounded),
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
                        PopupMenuButton<_LinkAction>(
                          tooltip: '书签操作',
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
              child: const Text('完成'),
            ),
          ],
        );
      },
    ),
  );
}

List<PopupMenuEntry<_LinkAction>> _linkActions({bool includeManage = false}) =>
    [
      const PopupMenuItem(value: _LinkAction.edit, child: Text('编辑书签…')),
      const PopupMenuItem(value: _LinkAction.copy, child: Text('复制网址')),
      const PopupMenuItem(value: _LinkAction.remove, child: Text('删除书签…')),
      if (includeManage)
        const PopupMenuItem(value: _LinkAction.manage, child: Text('管理书签…')),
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
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.link == null ? '添加网页书签' : '编辑网页书签'),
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
              decoration: const InputDecoration(
                labelText: '网页地址',
                hintText: 'https://…',
              ),
              validator: (value) => parseSeriesWebUrl(value ?? '') == null
                  ? '请输入完整的 HTTP 或 HTTPS 网页地址。'
                  : null,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _label,
              decoration: const InputDecoration(labelText: '名称／备注（可选）'),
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
          child: const Text('管理书签…'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存')),
    ],
  );
}
