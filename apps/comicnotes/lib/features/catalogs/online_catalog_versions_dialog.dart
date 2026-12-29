import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'online_catalog_service.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String catalogVersionLabel(CatalogResource resource) {
  final format = switch (resource.format) {
    DocumentFormat.remotePages => tr('按页在线'),
    DocumentFormat.epub => tr('图片 EPUB'),
    _ => resource.format.name.toUpperCase(),
  };
  final date = resource.createdAt.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '$format · ${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
}

/// Inspect retained versions using local metadata only. At most one page of
/// resources is held; opening this picker never restores server access.
Future<CatalogResource?> showCatalogVersionsDialog(
  BuildContext context,
  OnlineCatalogService service, {
  required String connectionId,
  required String entryId,
  CatalogVisibility visibility = CatalogVisibility.unrestricted,
  DocumentId? selected,
}) => showDialog<CatalogResource>(
  context: context,
  builder: (_) => _CatalogVersionsDialog(
    service: service,
    connectionId: connectionId,
    entryId: entryId,
    visibility: visibility,
    selected: selected,
  ),
);

class _CatalogVersionsDialog extends StatefulWidget {
  const _CatalogVersionsDialog({
    required this.service,
    required this.connectionId,
    required this.entryId,
    required this.visibility,
    this.selected,
  });

  final OnlineCatalogService service;
  final String connectionId, entryId;
  final CatalogVisibility visibility;
  final DocumentId? selected;

  @override
  State<_CatalogVersionsDialog> createState() => _CatalogVersionsDialogState();
}

class _CatalogVersionsDialogState extends State<_CatalogVersionsDialog> {
  static const _pageSize = 20;
  int _offset = 0;
  bool _more = false;
  List<CatalogResource> _resources = const [];
  final _latest = <String, DocumentId?>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final store = widget.service.store;
    final page = store.resourcesForEntry(
      widget.connectionId,
      widget.entryId,
      visibility: widget.visibility,
      limit: _pageSize + 1,
      offset: _offset,
    );
    _more = page.length > _pageSize;
    _resources = page.take(_pageSize).toList();
    _latest.clear();
    for (final key
        in _resources.map((resource) => resource.resourceKey).toSet()) {
      _latest[key] = store
          .resourceFor(widget.connectionId, widget.entryId, key)
          ?.documentId;
    }
  }

  void _page(int direction) => setState(() {
    _offset += direction * _pageSize;
    _load();
  });

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    return CNDialog(
      title: Text(
        tr('已保留的阅读版本'),
        style: CNTypography.title.copyWith(color: palette.textPrimary),
      ),
      scrollable: false,
      content: Container(
        width: 520,
        constraints: BoxConstraints(
          maxHeight: (MediaQuery.sizeOf(context).height * .5).clamp(
            120.0,
            380.0,
          ),
        ),
        child: ListView.separated(
          key: ValueKey(_offset),
          shrinkWrap: true,
          itemCount: _resources.length,
          separatorBuilder: (_, _) =>
              Divider(height: 1, thickness: .5, color: palette.separator),
          itemBuilder: (context, index) {
            final resource = _resources[index];
            final offline = widget.service.hasOfflineCopy(resource.documentId);
            final progress = widget.service.store.progressForDocument(
              resource.documentId,
            );
            final current =
                _latest[resource.resourceKey] == resource.documentId;
            final selected = resource.documentId == widget.selected;
            return ListTile(
              key: ValueKey('retained-${resource.documentId.value}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: CNSpace.xxs,
              ),
              minVerticalPadding: CNSpace.xs,
              minLeadingWidth: 18,
              leading: Icon(
                offline ? CupertinoIcons.arrow_down_circle : CupertinoIcons.doc,
                color: palette.textTertiary,
                size: 18,
              ),
              title: Text(
                catalogVersionLabel(resource),
                style: CNTypography.headline.copyWith(
                  color: palette.textPrimary,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: CNSpace.xxs),
                child: Wrap(
                  spacing: CNSpace.sm,
                  runSpacing: CNSpace.xxs,
                  children: [
                    Text(
                      offline
                          ? tr('离线可读')
                          : current
                          ? tr('当前来源版本')
                          : tr('旧版本 · 记录保留'),
                      style: secondary,
                    ),
                    if (progress != null)
                      Text(
                        trf('读到第 {pageIndex} 页', {
                          'pageIndex': progress.pageIndex + 1,
                        }),
                        style: secondary,
                      ),
                    if (resource.pageCount > 0)
                      Text(
                        trf('共 {pageCount} 页', {
                          'pageCount': resource.pageCount,
                        }),
                        style: secondary,
                      ),
                  ],
                ),
              ),
              selected: selected,
              trailing: selected
                  ? Icon(
                      CupertinoIcons.check_mark,
                      size: 16,
                      color: palette.accent,
                    )
                  : null,
              onTap: () => Navigator.pop(context, resource),
            );
          },
        ),
      ),
      actions: [
        if (_offset > 0)
          TextButton(onPressed: () => _page(-1), child: Text(tr('上一页'))),
        if (_more)
          TextButton(onPressed: () => _page(1), child: Text(tr('下一页'))),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
      ],
    );
  }
}
