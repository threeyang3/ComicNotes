import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show LicenseEntry, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/settings/settings_reference_page.dart';

/// Canonical files are also used by the renderer or native resource bundle.
/// Reading them here neither grants a project license nor fetches online terms.
List<({String title, String asset})> get bundledThirdPartyNotices => [
  (
    title: 'EPUB.js 0.3.93',
    asset:
        'packages/comicnotes_editorial_native/assets/epub/EPUBJS-LICENSE.txt',
  ),
  (
    title: tr('EPUB.js 内含组件'),
    asset:
        'packages/comicnotes_editorial_native/assets/epub/THIRD-PARTY-NOTICES.txt',
  ),
  (
    title: tr('MangaTag 参考与署名'),
    asset:
        'packages/comicnotes_editorial_native/darwin/Resources/MangaTag-NOTICE.txt',
  ),
  (
    title: tr('MangaTag 参考项目许可'),
    asset:
        'packages/comicnotes_editorial_native/darwin/Resources/MangaTag-LICENSE.txt',
  ),
  (title: 'QuickJS', asset: 'assets/licenses/QuickJS-NOTICE.txt'),
  (title: tr('网盘服务图标出处'), asset: 'assets/cloud_providers/README.md'),
  (title: tr('资料站点图标出处'), asset: 'assets/series_links/README.md'),
  (
    title: tr('OpenCC 与 Unihan 汉字资料'),
    asset: 'assets/series_artwork/NOTICE.txt',
  ),
  (title: tr('Waifu2x 2× 模型'), asset: 'assets/reader/WAIFU2X-NOTICE.txt'),
];

class ThirdPartyNotice {
  const ThirdPartyNotice.text(this.title, String text)
    : _text = text,
      _entry = null;

  ThirdPartyNotice.dependency(LicenseEntry entry)
    : title = entry.packages.join(' · '),
      _text = null,
      _entry = entry;

  final String title;
  final String? _text;
  final LicenseEntry? _entry;

  /// Bundled notices retain their original text. Flutter-generated notices use
  /// the same paragraphs supplied to its standard LicensePage, on demand.
  String get text =>
      _text ??
      _entry!.paragraphs
          .map(
            (paragraph) =>
                '${paragraph.indent > 0 ? '  ' * paragraph.indent : ''}${paragraph.text}',
          )
          .join('\n\n');
}

/// No work occurs until the license page is opened. Do not call from startup,
/// settings snapshots or a library rebuild: Flutter's collector can be costly.
Future<List<ThirdPartyNotice>> loadThirdPartyNotices({
  AssetBundle? bundle,
  Stream<LicenseEntry>? dependencyLicenses,
}) async {
  final notices = <ThirdPartyNotice>[];
  await for (final entry in dependencyLicenses ?? LicenseRegistry.licenses) {
    notices.add(ThirdPartyNotice.dependency(entry));
  }
  final assets = bundle ?? rootBundle;
  for (final notice in bundledThirdPartyNotices) {
    final text = await assets.loadString(notice.asset, cache: false);
    notices.add(ThirdPartyNotice.text(notice.title, text));
  }
  if (Platform.isAndroid) {
    notices.add(
      ThirdPartyNotice.text(
        'Google ML Kit',
        tr(
          'Android 版可显示由 Google 提供的本机译文。Google 对译文不提供任何明示或默示保证，'
          '包括准确性、可靠性、适销性、特定用途适用性及不侵权的保证。\n\n'
          'https://developers.google.com/ml-kit/language/translation/translation-terms',
        ),
      ),
    );
  }
  notices.sort(
    (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  );
  return List.unmodifiable(notices);
}

Future<void> showThirdPartyLicenses(BuildContext context) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => const ThirdPartyLicensesPage()));

class ThirdPartyLicensesPage extends StatefulWidget {
  const ThirdPartyLicensesPage({super.key, this.load});

  final Future<List<ThirdPartyNotice>> Function()? load;

  @override
  State<ThirdPartyLicensesPage> createState() => _ThirdPartyLicensesPageState();
}

class _ThirdPartyLicensesPageState extends State<ThirdPartyLicensesPage> {
  late Future<List<ThirdPartyNotice>> _notices = _load();
  final _search = TextEditingController();

  Future<List<ThirdPartyNotice>> _load() =>
      widget.load?.call() ?? loadThirdPartyNotices();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsReferencePage(
    title: tr('第三方许可'),
    search: SettingsSearchField(
      fieldKey: const ValueKey('third-party-license-search'),
      controller: _search,
      hint: tr('搜索组件或来源'),
      clearLabel: tr('清除许可搜索'),
      onChanged: (_) => setState(() {}),
    ),
    body: FutureBuilder<List<ThirdPartyNotice>>(
      future: _notices,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: CNSpace.xs,
              children: [
                Text(tr('暂时无法读取许可文本。')),
                TextButton(
                  onPressed: () {
                    final notices = _load();
                    setState(() {
                      _notices = notices;
                    });
                  },
                  child: Text(tr('重试')),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final query = _search.text.trim().toLowerCase();
        final notices = snapshot.data!
            .where((notice) => notice.title.toLowerCase().contains(query))
            .toList();
        return SettingsReferenceList(
          itemCount: notices.length,
          emptyMessage: tr('没有匹配的组件或来源。'),
          itemBuilder: (context, index) {
            final notice = notices[index];
            return SettingsReferenceRow(
              title: notice.title,
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _ThirdPartyNoticePage(notice: notice),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _ThirdPartyNoticePage extends StatelessWidget {
  const _ThirdPartyNoticePage({required this.notice});

  final ThirdPartyNotice notice;

  @override
  Widget build(BuildContext context) => SettingsReferencePage(
    title: notice.title,
    body: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: CNSpace.xl),
      child: SelectableText(
        notice.text,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.6),
      ),
    ),
  );
}
