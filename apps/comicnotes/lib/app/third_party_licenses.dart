import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show LicenseEntry, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Canonical files are also used by the renderer or native resource bundle.
/// Reading them here neither grants a project license nor fetches online terms.
const bundledThirdPartyNotices = <({String title, String asset})>[
  (
    title: 'EPUB.js 0.3.93',
    asset:
        'packages/comicnotes_editorial_native/assets/epub/EPUBJS-LICENSE.txt',
  ),
  (
    title: 'EPUB.js 内含组件',
    asset:
        'packages/comicnotes_editorial_native/assets/epub/THIRD-PARTY-NOTICES.txt',
  ),
  (
    title: 'MangaTag 参考与署名',
    asset:
        'packages/comicnotes_editorial_native/darwin/Resources/MangaTag-NOTICE.txt',
  ),
  (
    title: 'MangaTag 参考项目许可',
    asset:
        'packages/comicnotes_editorial_native/darwin/Resources/MangaTag-LICENSE.txt',
  ),
  (title: '网盘服务图标出处', asset: 'assets/cloud_providers/README.md'),
  (title: '资料站点图标出处', asset: 'assets/series_links/README.md'),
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
  String _query = '';

  Future<List<ThirdPartyNotice>> _load() =>
      widget.load?.call() ?? loadThirdPartyNotices();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: CNCompactWindowToolbar(
      onBack: () => Navigator.of(context).pop(),
      title: const Text('第三方许可'),
      actions: const [],
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
            child: TextField(
              key: const ValueKey('third-party-license-search'),
              decoration: const InputDecoration(
                hintText: '搜索组件或来源',
                prefixIcon: Icon(CupertinoIcons.search),
              ),
              onChanged: (value) => setState(() => _query = value.trim()),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<ThirdPartyNotice>>(
              future: _notices,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('暂时无法读取许可文本。'),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            final notices = _load();
                            setState(() {
                              _notices = notices;
                            });
                          },
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final query = _query.toLowerCase();
                final notices = snapshot.data!
                    .where(
                      (notice) => notice.title.toLowerCase().contains(query),
                    )
                    .toList();
                if (notices.isEmpty) {
                  return const Center(child: Text('没有匹配的组件或来源。'));
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: notices.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final notice = notices[index];
                    return ListTile(
                      title: Text(notice.title),
                      trailing: const Icon(
                        CupertinoIcons.chevron_right,
                        size: 16,
                      ),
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
          ),
        ],
      ),
    ),
  );
}

class _ThirdPartyNoticePage extends StatelessWidget {
  const _ThirdPartyNoticePage({required this.notice});

  final ThirdPartyNotice notice;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: CNCompactWindowToolbar(
      onBack: () => Navigator.of(context).pop(),
      title: Text(notice.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: const [],
    ),
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: SelectableText(notice.text),
      ),
    ),
  );
}
