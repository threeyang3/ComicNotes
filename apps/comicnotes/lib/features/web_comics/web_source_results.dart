part of 'web_source_browser.dart';

class _CatalogHeader extends StatelessWidget {
  const _CatalogHeader({
    required this.heading,
    required this.count,
    required this.more,
    required this.search,
    required this.submit,
    required this.reset,
    required this.gallery,
    required this.toggle,
  });

  final String heading;
  final int count;
  final bool more, gallery;
  final TextEditingController search;
  final VoidCallback? submit, toggle;
  final VoidCallback reset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final countLabel = more
        ? trf('已载入 {count} 部', {'count': count})
        : trf('{count} 部', {'count': count});
    final label = Wrap(
      spacing: CNSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(heading, style: theme.titleLarge),
        if (count > 0) Text(countLabel, style: theme.labelMedium),
      ],
    );
    Widget field({String? label}) => WebComicSearchField(
      label: label,
      controller: search,
      submit: submit,
      reset: reset,
    );
    final switcher = toggle == null
        ? null
        : WebComicLayoutButton(gallery: gallery, toggle: toggle!);
    return Padding(
      padding: const EdgeInsets.only(bottom: CNSpace.xs),
      child: LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth >= 680) {
            return Row(
              spacing: CNSpace.sm,
              children: [
                Expanded(child: label),
                SizedBox(width: 280, child: field()),
                ?switcher,
              ],
            );
          }
          if (bounds.maxWidth < 420 &&
              MediaQuery.textScalerOf(context).scale(14) > 20) {
            // Keep the result count visible without stacking a large header
            // above the input on small phones with accessibility text.
            return Row(
              children: [
                Expanded(
                  child: field(
                    label: count == 0 ? heading : '$heading · $countLabel',
                  ),
                ),
                ?switcher,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CNSpace.xs,
            children: [
              Row(
                children: [
                  Expanded(child: label),
                  ?switcher,
                ],
              ),
              field(),
            ],
          );
        },
      ),
    );
  }
}

class _CatalogResults extends StatelessWidget {
  const _CatalogResults({
    super.key,
    required this.books,
    required this.gallery,
    required this.more,
    required this.next,
    required this.open,
  });
  final List<_SourceBook> books;
  final bool gallery, more;
  final VoidCallback? next;
  final ValueChanged<_SourceBook> open;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const gap = CNSpace.md;
      final minWidth = gallery ? 142.0 : 300.0;
      final columns = ((bounds.maxWidth + gap) / (minWidth + gap))
          .floor()
          .clamp(1, gallery ? 12 : 6);
      final width = (bounds.maxWidth - (columns - 1) * gap) / columns;
      final rows = (books.length + columns - 1) ~/ columns;
      return ListView.builder(
        key: PageStorageKey((key, gallery)),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        scrollCacheExtent: const ScrollCacheExtent.pixels(96),
        padding: const EdgeInsets.only(top: CNSpace.xs, bottom: CNSpace.lg),
        itemCount: rows + (more ? 1 : 0),
        itemBuilder: (context, row) {
          if (row == rows) {
            return Center(
              child: TextButton(onPressed: next, child: Text(tr('更多结果'))),
            );
          }
          return Padding(
            padding: EdgeInsets.only(
              bottom: gallery ? CNSpace.md : CNSpace.xxs,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                for (
                  int i = row * columns;
                  i < (row + 1) * columns && i < books.length;
                  i++
                )
                  SizedBox(
                    width: width,
                    child: _tile(context, books[i], width),
                  ),
              ],
            ),
          );
        },
      );
    },
  );

  Widget _tile(BuildContext context, _SourceBook book, double width) {
    const thumb = 54.0;
    final url = book.cover;
    final placeholder = CNPosterPlaceholder(
      title: book.title,
      seed: book.id,
      showTitle: false,
    );
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final cover = url == null
        ? placeholder
        : Image.network(
            url.toString(),
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            cacheWidth: webCoverDecodeWidth(
              url,
              gallery ? width : thumb,
              ratio,
            ),
            frameBuilder: (_, image, frame, _) =>
                frame == null ? placeholder : image,
            errorBuilder: (_, _, _) => placeholder,
          );
    final theme = Theme.of(context).textTheme;
    final secondary = theme.labelMedium!.copyWith(
      color: CNPalette.of(context).textSecondary,
    );
    final subtitle = book.subtitle.isEmpty
        ? null
        : Text(
            book.subtitle,
            style: secondary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    if (gallery) {
      return CNPosterCard(
        cover: cover,
        title: book.title,
        metadata: subtitle,
        subtitle: book.note,
        onTap: () => open(book),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: CNPalette.of(context).separator, width: .5),
        ),
      ),
      child: InkWell(
        borderRadius: CNRadius.item,
        onTap: () => open(book),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CNSpace.xxs,
            vertical: CNSpace.xs,
          ),
          child: Row(
            spacing: CNSpace.sm,
            children: [
              SizedBox(
                width: thumb,
                height: 72,
                child: ClipRRect(borderRadius: CNRadius.card, child: cover),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 3,
                  children: [
                    Tooltip(
                      message: book.title,
                      excludeFromSemantics: true,
                      child: Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ?subtitle,
                    if (book.note case final note?)
                      Text(
                        note,
                        style: theme.labelSmall!.copyWith(
                          color: CNPalette.of(context).textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
