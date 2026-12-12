part of 'web_comic_source_test.dart';

void _offlineFavoriteChecks() {
  testWidgets(
    'favorites open a saved local chapter and resume the same page online after restarting',
    (tester) async {
      addTearDown(() {
        rootBundle.evict('assets/web_comics/source_runtime.js');
        rootBundle.evict('assets/web_comics/legacy_source.js');
      });
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-offline-favorite-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final documents = Directory(p.join(dir.path, 'documents'))..createSync();
      final libraryPath = p.join(dir.path, 'library.sqlite'),
          webPath = p.join(dir.path, 'web-comics.sqlite');
      const work = WebFavorite(
        source: 'sample',
        sourceName: '示例网站',
        comic: '1',
        title: '作品',
      );
      const other = WebFavorite(
        source: 'other',
        sourceName: '另一书源',
        comic: '1',
        title: '作品',
      );
      const chapters = [
        WebDownloadChapter('c1', '第一话'),
        WebDownloadChapter('c2', '第二话'),
      ];
      final png = img.encodePng(img.Image(width: 32, height: 48));
      var requests = 0;
      final server = (await tester.runAsync(() async {
        final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        listener.listen((request) {
          requests++;
          request.response.add(png);
          unawaited(request.response.close());
        });
        return listener;
      }))!;
      addTearDown(() => server.close(force: true));
      List<String> urls(String ep) => [
        for (var n = 0; n < 3; n++) 'https://example.org/$ep-$n.png',
      ];
      await HttpOverrides.runWithHttpOverrides(() async {
        late String volumeId;
        await tester.runAsync(() async {
          final writer = WebComicStore(webPath),
              catalog = SqliteLibraryCatalog(sqlite3.open(libraryPath));
          try {
            writer.favorites.save(work);
            writer.save(
              {'key': 'sample', 'name': '示例网站', 'version': '1'},
              _sampleSource
                  .replaceFirst("['c1', '第一话']", "['c1', '第一话'],['c2','第二话']")
                  .replaceFirst(
                    "loadEp: async () => ({images: ['https://example.org/page1.jpg']})",
                    "loadEp: async (_, ep) => ({images:[0,1,2].map(n=>'https://example.org/'+ep+'-'+n+'.png')})",
                  ),
            );
            Future<void> download(
              List<WebDownloadChapter> selected,
              String title, {
              bool legacy = false,
            }) => downloadWebComic(
              series: work.title,
              title: title,
              chapters: selected,
              temporaryParent: dir,
              open: (c, _) async => WebComicDocument.website(
                work.source,
                work.comic,
                c.id,
                urls(c.id!),
              ),
              importFile: (path, token, parts) async {
                final r = await LocalComicImporter(
                  catalog: catalog,
                  directory: documents.path,
                  temporarySources: true,
                  freshDownload: true,
                ).importFile(path, cancellation: token);
                final doc = r.entry.document;
                if (!legacy) {
                  writer.archives.record(doc.id.value, doc.fingerprint!, parts);
                }
                if (selected.length == 2) volumeId = doc.id.value;
              },
              token: CancellationController().token,
              onProgress: (_, _, _) {},
            );
            await download(chapters, '合卷');
            await download([chapters.first], '单话');
            await download([chapters.last], '旧版单话', legacy: true);
          } finally {
            writer.close();
            catalog.close();
          }
        });
        final catalog = SqliteLibraryCatalog(sqlite3.open(libraryPath));
        addTearDown(catalog.close);
        final check = WebComicStore(webPath);
        addTearDown(check.close);
        final service = WebOfflineLibrary(
          check,
          catalog,
          (_) => true,
          (_, _) async {},
        );
        final volumes = (await tester.runAsync(
          () => service.volumes([work, other]),
        ))!;
        final files = volumes[(work.source, work.comic)]!;
        expect(files.length, 3);
        expect(
          files.singleWhere((v) => v.file.title == '单话').chapters.single.title,
          '第一话',
        );
        expect(
          files
              .singleWhere((v) => v.file.id == volumeId)
              .chapters
              .last
              .pageIndex,
          3,
        );
        final legacy = volumes[(other.source, other.comic)]!.single;
        expect(legacy.legacy, isTrue);
        expect(
          (await tester.runAsync(() => service.chapters(legacy)))!.single.title,
          '第二话',
        );
        expect(
          await tester.runAsync(
            () => WebOfflineLibrary(
              check,
              catalog,
              (_) => false,
              (_, _) async {},
            ).volumes([work]),
          ),
          isEmpty,
        );
        final fetched = requests;
        tester.view.physicalSize = const Size(1150, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Future<void> launch() async {
          await tester.pumpWidget(
            ComicNotesApp(
              key: UniqueKey(),
              catalog: catalog,
              documentsDirectory: documents.path,
            ),
          );
          await tester.pumpAndSettle();
          await tapLibrarySidebar(tester, '在线收藏');
          await _until(tester, find.textContaining('已下载 2 章'));
        }

        await launch();
        await tester.tap(find.textContaining('已下载 2 章'));
        await _until(tester, find.text('合卷 · 第 4 页'));
        await tester.tap(find.text('合卷 · 第 4 页'));
        await _until(tester, find.byType(ComicReaderScreen));
        final offline = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(offline.document.id.value, volumeId);
        expect(offline.initialPage, 3);
        final artwork = find.descendant(
          of: find.byType(ComicReaderScreen),
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image != null,
          ),
        );
        await _until(tester, artwork);
        final pageView = tester.widget<PageView>(find.byType(PageView));
        pageView.controller!.jumpToPage(4);
        for (
          var i = 0;
          i < 100 &&
              catalog
                      .browseDocument(DocumentId(volumeId))
                      ?.progress
                      ?.pageIndex !=
                  4;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(
          catalog.browseDocument(DocumentId(volumeId))?.progress?.pageIndex,
          4,
        );
        Navigator.pop(tester.element(find.byType(ComicReaderScreen)));
        await _until(tester, find.text('在线续读'));
        expect(
          catalog.browseDocument(DocumentId(volumeId))!.progress!.pageIndex,
          4,
        );
        expect(requests, fetched);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await launch();
        await tester.tap(find.text('在线续读'));
        await _until(tester, find.byType(ComicReaderScreen));
        final online = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(online.subtitle, endsWith('第二话'));
        expect(online.initialPage, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final deleted = files.singleWhere((v) => v.file.id == volumeId);
          await File(deleted.file.path).delete();
          final left = await service.volumes([work]);
          expect(
            left[(work.source, work.comic)]!.any((v) => v.file.id == volumeId),
            isFalse,
          );
        });
      }, ChapterImageFixture(server.port, host: 'example.org'));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
