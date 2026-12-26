part of 'online_catalog_screen.dart';

bool _isFolder(CatalogEntry entry) =>
    entry.navigationUri != null &&
    entry.pse == null &&
    entry.acquisitions.isEmpty;

extension _CatalogShelf on _OnlineCatalogScreenState {
  Widget _shelf(List<CatalogEntry> entries) {
    final folders = entries.where(_isFolder).toList();
    final books = entries.where((e) => !_isFolder(e)).toList();
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = ((box.maxWidth + 16) / 168).floor().clamp(1, 10);
        final width = (box.maxWidth + 16) / columns - 16;
        return CustomScrollView(
          key: ValueKey((_model.feed?.uri, _model.filter)),
          slivers: [
            if (folders.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(top: 6, bottom: 20),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 310,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: 40 + 44 * scale,
                  ),
                  itemCount: folders.length,
                  itemBuilder: (_, i) => _tile(folders[i], folder: true),
                ),
              ),
            SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 16,
                mainAxisSpacing: 20,
                mainAxisExtent: width * 1.32 + 58 * scale + 54,
              ),
              itemCount: books.length,
              itemBuilder: (_, i) => _tile(books[i], folder: false),
            ),
          ],
        );
      },
    );
  }

  Widget _tile(CatalogEntry entry, {required bool folder}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final connection = _model.connection;
    final choices = widget.service.choices(entry);
    final quick = entry.identityIsStable && entry.detailUri == null
        ? choices.singleOrNull
        : null;
    final title = Text(
      entry.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    );
    return Material(
      color: folder
          ? colors.primary.withValues(alpha: .075)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('catalog-entry-${entry.id}'),
        onTap: _opening || connection == null
            ? null
            : () => _showEntry(connection, entry),
        child: folder
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.folder_fill,
                      size: 29,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: title),
                    const Icon(CupertinoIcons.chevron_right, size: 14),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: CatalogEntryCover(
                      key: ValueKey('${_model.coverGeneration}:${entry.id}'),
                      model: _model,
                      entry: entry,
                      size: Size.infinite,
                      placeholder: _BookJacket(entry.title),
                    ),
                  ),
                  const SizedBox(height: 8),
                  title,
                  SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.authors.isNotEmpty
                                ? entry.authors.join('、')
                                : quick == null
                                ? tr('查看获取方式')
                                : quick.format == DocumentFormat.remotePages
                                ? tr('按页在线阅读')
                                : quick.format.name.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        if (quick != null && connection != null)
                          IconButton.filledTonal(
                            key: ValueKey('catalog-read-${entry.id}'),
                            tooltip: tr('阅读'),
                            onPressed: _opening
                                ? null
                                : () => _readFromFeed(connection, entry, quick),
                            icon: const Icon(CupertinoIcons.book, size: 18),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// A local, typographic cover for feeds without artwork. Never opens a book.
class _BookJacket extends StatelessWidget {
  const _BookJacket(this.title, {this.compact = false});
  final String title;
  final bool compact;
  static const inks = [
    Color(0xff204442),
    Color(0xff823e33),
    Color(0xff3e4863),
    Color(0xff745637),
  ];
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: ColoredBox(
        color: inks[title.hashCode % inks.length],
        child: CustomPaint(
          painter: const _JacketPattern(),
          child: Padding(
            padding: EdgeInsets.all(compact ? 5 : 16),
            child: Align(
              alignment: Alignment.topLeft,
              child: Text(
                title,
                maxLines: compact ? 2 : 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: const Color(0xfffff9eb),
                  fontSize: compact ? 10 : 19,
                  height: 1.3,
                  fontFamily: 'serif',
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _JacketPattern extends CustomPainter {
  const _JacketPattern();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()..color = const Color(0xffe88660);
    canvas.drawCircle(Offset(.73 * w, .63 * h), .13 * w, paint);
    paint
      ..color = const Color(0x80fff6dc)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .007;
    for (var i = 0; i < 14; i++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(.84 * w, 1.42 * h),
          width: w * (.6 + i * .14),
          height: h * (.55 + i * .075),
        ),
        paint,
      );
    }
    paint
      ..color = const Color(0x33000000)
      ..strokeWidth = .036 * w;
    canvas.drawLine(Offset(.028 * w, 0), Offset(.028 * w, h), paint);
  }

  @override
  bool shouldRepaint(_JacketPattern oldDelegate) => false;
}
