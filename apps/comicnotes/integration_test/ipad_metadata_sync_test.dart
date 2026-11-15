import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/fixtures/ipad_metadata_sync.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('iPad displays metadata and links received from Mac sync', (
    tester,
  ) async {
    expect(Platform.isIOS, isTrue);
    const rawEndpoint = String.fromEnvironment('MANJIAN_IPAD_METADATA_DAV_URL');
    final endpoint = Uri.tryParse(rawEndpoint);
    expect(endpoint?.scheme, 'http');
    expect(endpoint?.host, '127.0.0.1');

    final temp = await Directory.systemTemp.createTemp(
      'manjian-ipad-metadata.',
    );
    addTearDown(() => temp.delete(recursive: true));
    final root = Directory(await temp.resolveSymbolicLinks());
    final deps = await openAppDependencies(isolatedTestDirectory: root);
    final source = metadataDAVSource(
      endpoint!,
      const SourceId('metadata-ipad'),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      deps.nutstoreSync.dispose();
      deps.downloadQueue.dispose();
      deps.sources.dispose();
      deps.preparations.dispose();
      deps.readingProgressSync.dispose();
      deps.baiduImportUpload.dispose();
      deps.accounts.dispose();
      deps.agentSettings.dispose();
      deps.readingStatistics.dispose();
      deps.personalReviews.dispose();
      deps.appPreferences.dispose();
      deps.readerPreferences.dispose();
      deps.sources.registry.unregister(source.id);
      source.dispose();
      await tester.pump();
      deps.database.dispose();
    });
    final ready = Stopwatch()..start();
    while (deps.accounts.restoring &&
        ready.elapsed < const Duration(seconds: 5)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(deps.accounts.restoring, isFalse);
    expect(deps.catalog.browseEntries, isEmpty);

    deps.accounts.accounts.records.save(metadataDAVAccount(source.id));
    deps.sources.registry.register(source);
    deps.nutstoreSync.setPollingPaused(true);
    await deps.nutstoreSync.chooseFolder(source.id, metadataDAVFolder);
    expect(deps.nutstoreSync.message, isNull);
    expect(deps.nutstoreSync.libraryRevision, greaterThan(0));
    final book = deps.catalog.browseDocument(metadataDocument)!;
    expect(book.series.id, metadataSeries);
    expect(book.edition, metadataEdition);
    expect(book.replica, isNull, reason: 'Only metadata was published by Mac.');
    final publication = deps.sources.discovery!.wikipedia!;
    expect(
      publication.reference(metadataSeries.value)?.page.title,
      metadataReferenceTitle,
    );
    expect(publication.publicationVolumeCount(metadataSeries.value), 1);

    await tester.pumpWidget(IPadComicNotesApp(dependencies: deps));
    await tester.pumpAndSettle();
    final drawer = find.byTooltip('打开导航');
    if (drawer.evaluate().isNotEmpty) {
      await tester.tap(drawer);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(CNSidebarItem, '全部').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CNPosterCard, metadataTitle));
    await tester.pumpAndSettle();
    expect(find.text(metadataTitle), findsOneWidget);

    final detailScroll = find.byType(CustomScrollView).last;
    Future<void> reveal(Finder finder) async {
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          finder,
          220,
          scrollable: find
              .descendant(of: detailScroll, matching: find.byType(Scrollable))
              .first,
        );
      } else {
        await tester.ensureVisible(finder.first);
      }
      await tester.pumpAndSettle();
      expect(finder.hitTestable(), findsWidgets);
    }

    for (final text in [
      metadataAuthor,
      metadataPublisher,
      metadataTag,
      metadataDescription,
    ]) {
      await reveal(find.text(text));
    }

    final volume = find.byKey(const ValueKey(metadataDocument));
    await reveal(find.textContaining(metadataVolumeTitle));
    await reveal(
      find.descendant(of: volume, matching: find.text(metadataEdition)),
    );

    // Preserve the real sync and widget flows. Capture only the final native
    // browser request so this test leaves the simulator in the app.
    const platform = MethodChannel('comicnotes/platform');
    final messenger = tester.binding.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method != 'openSeriesWebLink') return null;
      opened.add((call.arguments as Map)['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));

    final customLink = find.text(metadataLinkTitle);
    await reveal(customLink);
    await tester.tap(customLink);
    await tester.pumpAndSettle();
    expect(opened, [metadataLinkUrl]);
    final bangumi = find.byTooltip('打开 Bangumi 条目');
    await reveal(bangumi);
    await tester.tap(bangumi);
    await tester.pumpAndSettle();
    expect(opened.last, 'https://bgm.tv/subject/$metadataBangumiId');
    final scrollController = tester
        .state<ScrollableState>(
          find
              .descendant(of: detailScroll, matching: find.byType(Scrollable))
              .first,
        )
        .position;
    scrollController.jumpTo(scrollController.minScrollExtent);
    await tester.pumpAndSettle();
    final reference = find.descendant(
      of: find.byType(SeriesPublicationStatus),
      matching: find.widgetWithText(TextButton, '1 卷'),
    );
    await reveal(reference);
    await tester.tap(reference);
    await tester.pumpAndSettle();
    expect(find.text(metadataReferenceTitle), findsOneWidget);
    await tester.tap(find.text('逐卷发行记录').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.textContaining(metadataReferenceDate), findsOneWidget);
    await tester.tap(find.text('查看维基原文').hitTestable().first);
    await tester.pumpAndSettle();
    expect(opened, [
      metadataLinkUrl,
      'https://bgm.tv/subject/$metadataBangumiId',
      Uri.https(
        'zh.wikipedia.org',
        '/wiki/$metadataReferenceTitle',
      ).replace(fragment: metadataReferenceSection).toString(),
    ]);
    expect(tester.takeException(), isNull);
    stdout.writeln(
      'iPad rendered synced series, volume, edition, Bangumi and publication '
      'fields without a local comic. Verified original browser URL dispatch.',
    );
  });
}
