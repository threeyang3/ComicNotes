import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_preferences.dart' show ShelfGlyph;
import 'shelf_management.dart';

class PhoneLibraryNavigation extends StatelessWidget {
  const PhoneLibraryNavigation({
    super.key,
    required this.section,
    required this.onSelect,
    required this.showSources,
  });

  final String section;
  final ValueChanged<String> onSelect;
  final bool showSources;

  static String rootSection(String section) => switch (section) {
    '阅读统计' => '主页', // l10n-ignore
    '主页' || '网盘来源' || '笔记' || '设置' => section, // l10n-ignore
    _ => '媒体库', // l10n-ignore
  };

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final destinations = [
      (
        section: '主页', // l10n-ignore
        label: tr('在读'),
        symbol: 'book',
        activeSymbol: 'book.fill',
        fallback: CupertinoIcons.book,
      ),
      (
        section: '媒体库', // l10n-ignore
        label: tr('书库'),
        symbol: 'books.vertical',
        activeSymbol: 'books.vertical.fill',
        fallback: CupertinoIcons.square_grid_2x2,
      ),
      if (showSources)
        (
          section: '网盘来源', // l10n-ignore
          label: tr('网盘'),
          symbol: 'icloud',
          activeSymbol: 'icloud.fill',
          fallback: CupertinoIcons.cloud,
        ),
      (
        section: '笔记', // l10n-ignore
        label: tr('笔记'),
        symbol: 'note.text',
        activeSymbol: 'note.text',
        fallback: CupertinoIcons.doc_text,
      ),
      (
        section: '设置', // l10n-ignore
        label: tr('设置'),
        symbol: 'gearshape',
        activeSymbol: 'gearshape.fill',
        fallback: CupertinoIcons.gear,
      ),
    ];
    final root = rootSection(section);
    final index = destinations.indexWhere((item) => item.section == root);
    final selected = index < 0 ? 0 : index;
    final count = destinations.length;
    final labelHeight = MediaQuery.textScalerOf(context).scale(11);
    return SafeArea(
      key: const ValueKey('phone-library-tabs'),
      top: false,
      minimum: const EdgeInsets.fromLTRB(19, 5, 19, 10),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: CNGlassCapsule(
            radius: 32,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: SizedBox(
                height: 40 + labelHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedAlign(
                      alignment: AlignmentDirectional(
                        2 * selected / (count - 1) - 1,
                        0,
                      ),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      child: FractionallySizedBox(
                        widthFactor: 1 / count,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: palette.textPrimary.withValues(
                              alpha: palette.dark ? .13 : .07,
                            ),
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, item) in destinations.indexed)
                            Expanded(
                              child: _PhoneTab(
                                label: item.label,
                                symbol: i == selected
                                    ? item.activeSymbol
                                    : item.symbol,
                                fallback: item.fallback,
                                selected: i == selected,
                                onTap: () {
                                  if (i != selected) {
                                    HapticFeedback.selectionClick();
                                  }
                                  onSelect(item.section);
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhoneTab extends StatelessWidget {
  const _PhoneTab({
    required this.label,
    required this.symbol,
    required this.fallback,
    required this.selected,
    required this.onTap,
  });

  final String label, symbol;
  final IconData fallback;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final color = selected ? palette.accent : palette.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(28),
        splashFactory: NoSplash.splashFactory,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 2,
          children: [
            CNSystemSymbol(symbol, fallback: fallback, size: 25, color: color),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> showPhoneLibraryShelves(
  BuildContext context, {
  required String selected,
  required bool showArtbooks,
  required bool showLightNovels,
  required List<Shelf> shelves,
  Map<String, ShelfGlyph> shelfIcons = const {},
  VoidCallback? onCreateShelf,
  void Function(Shelf, LibraryShelfAction)? onShelfAction,
}) => showModalBottomSheet<String>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: CNPalette.of(context).surfaceElevated,
  builder: (context) {
    final palette = CNPalette.of(context);
    final sections = [
      (
        '媒体库', // l10n-ignore
        tr('所有作品'),
        CupertinoIcons.square_grid_2x2,
      ),
      (
        '全部', // l10n-ignore
        tr('漫画'),
        CupertinoIcons.book,
      ),
      (
        '在线漫画', // l10n-ignore
        tr('在线漫画'),
        CupertinoIcons.globe,
      ),
      (
        '在线收藏', // l10n-ignore
        tr('在线收藏'),
        CupertinoIcons.star,
      ),
      if (showArtbooks)
        (
          '画集', // l10n-ignore
          tr('画集'),
          CupertinoIcons.photo_on_rectangle,
        ),
      if (showLightNovels)
        (
          '轻小说', // l10n-ignore
          tr('轻小说'),
          CupertinoIcons.book,
        ),
      (
        '欲读清单', // l10n-ignore
        tr('欲读清单'),
        CupertinoIcons.bookmark,
      ),
      (
        '题材标签', // l10n-ignore
        tr('题材标签'),
        CupertinoIcons.tag,
      ),
      (
        '已下载', // l10n-ignore
        tr('已下载'),
        CupertinoIcons.arrow_down_circle,
      ),
      (
        '本地导入', // l10n-ignore
        tr('本地导入'),
        CupertinoIcons.folder,
      ),
    ];
    Widget destination(String id, String title, IconData icon, {Widget? menu}) {
      final check = selected == id
          ? Icon(CupertinoIcons.checkmark, color: palette.accent)
          : null;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 48,
        leading:
            id ==
                '轻小说' // l10n-ignore
            ? CNSystemSymbol(
                'text.book.closed',
                fallback: icon,
                color: palette.accent,
              )
            : Icon(icon, color: palette.accent),
        title: Text(title),
        selected: selected == id,
        trailing: menu == null
            ? check
            : Row(mainAxisSize: MainAxisSize.min, children: [?check, menu]),
        onTap: () => Navigator.pop(context, id),
      );
    }

    return SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              tr('书库分类'),
              style: CNTypography.headline.copyWith(color: palette.textPrimary),
            ),
          ),
          for (final (id, title, icon) in sections)
            destination(id, title, icon),
          for (final shelf in shelves)
            destination(
              'shelf:${shelf.id.value}',
              shelf.title,
              shelfIcons[shelf.id.value]?.icon ?? CupertinoIcons.collections,
              menu: onShelfAction == null
                  ? null
                  : CNPopupMenuButton<LibraryShelfAction>(
                      tooltip: trf('管理书架 {title}', {'title': shelf.title}),
                      icon: const Icon(CupertinoIcons.ellipsis),
                      itemBuilder: (context) =>
                          libraryShelfActionItems(context, shelves, shelf),
                      onSelected: (action) {
                        Navigator.pop(context);
                        onShelfAction(shelf, action);
                      },
                    ),
            ),
          if (onCreateShelf != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: 48,
              leading: Icon(CupertinoIcons.plus, color: palette.accent),
              title: Text(tr('新建书架')),
              onTap: () {
                Navigator.pop(context);
                onCreateShelf();
              },
            ),
        ],
      ),
    );
  },
);
