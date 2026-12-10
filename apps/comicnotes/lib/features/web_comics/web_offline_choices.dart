part of 'web_favorites.dart';

String _offlineLabel(List<WebOfflineVolume> volumes) {
  final linked = volumes.where((v) => !v.legacy);
  if (linked.isEmpty) {
    return trf('同名本地下载 · {title}', {'title': volumes.first.file.title});
  }
  final chapters = {
    for (final volume in linked)
      for (final part in volume.parts)
        if (part.start == part.chapterStart) part.origin.episode: part.chapter,
  };
  if (chapters.isEmpty) {
    return trf('已下载 · {title}', {'title': linked.first.file.title});
  }
  return chapters.length == 1
      ? trf('已下载 · {first}', {'first': chapters.values.first})
      : trf('已下载 {chaptersLength} 章 · {first} 等', {
          'chaptersLength': chapters.length,
          'first': chapters.values.first,
        });
}

typedef _OfflineChoice = ({
  WebOfflineVolume volume,
  OfflineChapter chapter,
  int end,
});

Future<void> chooseOfflineWebChapter(
  BuildContext context,
  WebOfflineLibrary library,
  WebFavorite work,
  List<WebOfflineVolume> volumes,
) async {
  final choices = <_OfflineChoice>[];
  for (final volume in volumes) {
    final chapters = await library.chapters(volume);
    for (var i = 0; i < chapters.length; i++) {
      choices.add((
        volume: volume,
        chapter: chapters[i],
        end: i + 1 < chapters.length
            ? chapters[i + 1].pageIndex
            : volume.file.pageCount,
      ));
    }
  }
  if (!context.mounted || choices.isEmpty) return;
  final selected = choices.length == 1
      ? choices.single
      : await showDialog<_OfflineChoice>(
          context: context,
          builder: (context) => CNDialog(
            scrollable: false,
            title: Text(tr('离线阅读')),
            content: SizedBox(
              width: 420,
              height: (choices.length * 72.0).clamp(
                72.0,
                MediaQuery.sizeOf(context).height * .55,
              ),
              child: ListView.separated(
                itemCount: choices.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final choice = choices[index], volume = choice.volume;
                  return ListTile(
                    title: Text(choice.chapter.title),
                    subtitle: Text(
                      [
                        if (volume.legacy) tr('同名本地下载'),
                        volume.file.title,
                        trf('第 {pageIndex} 页', {
                          'pageIndex': choice.chapter.pageIndex + 1,
                        }),
                      ].join(' · '),
                    ),
                    onTap: () => Navigator.pop(context, choice),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('取消')),
              ),
            ],
          ),
        );
  if (!context.mounted || selected == null) return;
  await library.read(
    work,
    selected.volume,
    selected.chapter,
    selected.end,
    active: () => context.mounted && ModalRoute.of(context)?.isCurrent == true,
  );
}
