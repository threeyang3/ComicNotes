import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/automation/agent_library_service.dart';
import 'package:comicnotes/features/automation/agent_server.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/sources_controller.dart'
    show BrowseSourceInfo;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

import 'fixtures/library_navigation.dart';

const _accountId = 'synthetic-account';
const _fsid = '9007199254740993';
const _second = '9007199254740995';

void main() {
  late _Library library;
  final bytes = remoteArchive(count: 2);
  setUp(() async => library = await _Library.create(bytes));

  test(
    'cloud locator imports revalidate the frozen version on commit',
    () async {
      final remote = _WebDav(bytes);
      library.registry.register(remote);
      final now = DateTime.utc(2026, 11, 14);
      library.accounts.save(
        SourceAccount(
          id: remote.id,
          provider: 'webdav',
          accountId: 'fixture-dav',
          authProfileId: 'fixture',
          displayName: 'Fixture WebDAV',
          credentialRef: 'fixture-only',
          createdAt: now,
          updatedAt: now,
          lifecycle: SourceLifecycle.configured,
          enabled: true,
        ),
      );
      Future<Map<String, Object?>> preview() =>
          library.service.call('preview_imports', {
            'sourceId': remote.id.value,
            'accountId': 'fixture-dav',
            'directory': 'webdav:/漫画/',
            'recursive': false,
            'defaults': {'newSeriesTitle': 'WebDAV 工作'},
          });
      final first = await preview();
      expect(
        (first['items'] as List).single['source']['locator'],
        _WebDav.file.value,
      );
      remote.revision = 'changed';
      final stale = await library.service.call('commit_imports', {
        'planId': first['planId'],
        'requestId': 'dav-stale',
      });
      final staleJob = await library.waitForJob(stale['jobId']);
      expect((staleJob['items'] as List).single['code'], 'version_changed');
      expect(library.catalog.summaryEntries, isEmpty);
      final fresh = await preview();
      final committed = await library.service.call('commit_imports', {
        'planId': fresh['planId'],
        'requestId': 'dav-fresh',
      });
      final job = await library.waitForJob(committed['jobId']);
      expect((job['items'] as List).single['state'], 'registered');
      expect(library.catalog.summaryEntries.single.series.title, 'WebDAV 工作');
    },
  );

  test(
    'agent uses verified pages, revisions and existing workflow targets',
    () async {
      final preview = await library.preview(_fsid);
      final job = await library.service.call('commit_imports', {
        'planId': preview['planId'],
        'requestId': 'workflows-import',
      });
      final finished = await library.waitForJob(job['jobId']);
      final documentId =
          (finished['items'] as List).single['documentId'] as String;
      final args = {'documentId': documentId};
      final service = library.service;
      final pages = await service.call('list_document_pages', {
        ...args,
        'limit': 1,
      });
      final pageId = (pages['items'] as List).single['pageId'] as String;
      expect(pages['nextOffset'], 1);

      final newNote = await service.call('create_annotation', {
        ...args,
        'pageId': pageId,
        'body': '可搜索的摘录',
        'tags': ['漫画'],
      });
      final id = (newNote['annotation'] as Map)['id'];
      final edited = await service.call('change_annotation', {
        'annotationId': id,
        'expectedRevision': newNote['revision'],
        'action': 'edit',
        'title': '读书笔记',
      });
      expect((edited['annotation'] as Map)['pageId'], pageId);
      expect((edited['annotation'] as Map)['body'], '可搜索的摘录');
      expect(
        (await service.call('search_annotations', {'query': '可搜索'}))['items'],
        hasLength(1),
      );
      await expectLater(
        service.call('change_annotation', {
          'annotationId': id,
          'expectedRevision': newNote['revision'],
          'action': 'trash',
        }),
        throwsA(_error('revision_conflict')),
      );
      await service.call('open_resource', {'annotationId': id});
      expect(library.opened.single.host, 'note');
      final trashed = await service.call('change_annotation', {
        'annotationId': id,
        'expectedRevision': edited['revision'],
        'action': 'trash',
      });
      expect(
        (await service.call('search_annotations', {
          'deletion': 'deleted',
        }))['items'],
        hasLength(1),
      );
      await service.call('change_annotation', {
        'annotationId': id,
        'expectedRevision': trashed['revision'],
        'action': 'restore',
      });
      expect(
        library.annotations.noteForSync(AnnotationId(id as String))?.deletedAt,
        isNull,
      );

      final document = await service.call('set_reading_progress', {
        ...args,
        'pageIndex': 1,
        'expectedUpdatedAt': null,
      });
      expect((document['progress'] as Map)['pageIndex'], 1);
      await expectLater(
        service.call('set_reading_progress', {
          ...args,
          'pageIndex': 0,
          'expectedUpdatedAt': null,
        }),
        throwsA(_error('revision_conflict')),
      );
      expect(
        library.catalog
            .browseDocument(DocumentId(documentId))
            ?.progress
            ?.pageIndex,
        1,
      );

      final work = {'targetId': document['seriesId'], 'targetType': 'series'};
      final review = await service.call('save_personal_review', {
        ...work,
        'rating': 8.5,
        'comment': '本机短评',
        'expectedRevision': 0,
      });
      expect((review['review'] as Map)['rating'], 8.5);
      final remark = await service.call('save_library_remark', {
        ...work,
        'text': '整理备注',
        'expectedText': '',
      });
      expect(remark['text'], '整理备注');
      await expectLater(
        service.call('save_library_remark', {
          ...work,
          'text': '覆盖',
          'expectedText': '',
        }),
        throwsA(_error('revision_conflict')),
      );

      final state = await service.call('get_editorial', args);
      final metadata = await service.call('search_volume_metadata', {
        ...args,
        'source': 'taiwanIsbn',
        'query': 'Synthetic',
        'scope': 'current',
      });
      expect((metadata['matches'] as List).single['publisher'], '测试出版社');
      expect(
        (await service.call('get_editorial', args))['revision'],
        state['revision'],
      );
      final revision = await service.call('save_editorial', {
        ...args,
        'expectedRevision': state['revision'],
        'content': {
          'overridesChapters': false,
          'chapters': [],
          'metadata': {'publisher': '测试出版社'},
        },
      });
      expect((revision['content'] as Map)['metadata'], {'publisher': '测试出版社'});
      expect(
        (await service.call('manage_downloads', {
          ...args,
          'action': 'enqueue',
          'start': false,
        }))['result'],
        'added',
      );
      expect((await service.call('list_downloads', {}))['running'], false);
      expect((await service.call('list_downloads', {}))['items'], hasLength(1));
      expect((await service.call('get_sync_status', {}))['enabled'], false);
      final preferences = await service.call('set_preferences', {
        'scope': 'reading',
        'patch': {
          'brightness': .75,
          'direction': 'rightToLeft',
          'lineEnhancement': true,
        },
      });
      expect((preferences['readerDefaults'] as Map)['brightness'], .75);
      expect(
        (preferences['readerDefaults'] as Map)['lineEnhancement'],
        'light',
      );
      final stronger = await service.call('set_preferences', {
        'scope': 'reading',
        'patch': {'lineEnhancement': 'strong'},
      });
      expect((stronger['readerDefaults'] as Map)['lineEnhancement'], 'strong');
      expect(library.readingPreferences.defaults.direction, 'rightToLeft');
      await expectLater(
        service.call('set_preferences', {
          'scope': 'appearance',
          'patch': {'theme': 'dark', 'bogus': true},
        }),
        throwsA(_error('invalid_arguments')),
      );
      expect(library.appearance.value.theme.name, 'system');
      await service.call('set_preferences', {
        'scope': 'appearance',
        'patch': {'theme': 'dark', 'homeCoverWidth': 160},
      });
      expect(library.appearance.value.theme.name, 'dark');

      await service.call('open_workflow', {...args, 'workflow': 'kindleSend'});
      await service.call('open_workflow', {'workflow': 'backup'});
      expect(library.workflows, [
        (AgentWorkflow.kindleSend, DocumentId(documentId)),
        (AgentWorkflow.backup, null),
      ]);
      expect(
        (await service.call('browse_source', {
          ...library.binding,
          'limit': 1,
        }))['nextOffset'],
        1,
      );
      await expectLater(
        service.call('browse_source', {
          ...library.binding,
          'accountId': 'wrong',
        }),
        throwsA(_error('account_mismatch')),
      );
    },
  );

  test(
    'editorial source fields are opt-in and do not alter the catalog',
    () async {
      library.remote.bytes = remoteArchive(
        count: 2,
        comicInfo:
            '<ComicInfo><Title>Source title</Title><Publisher>Source press</Publisher>'
            '<LanguageISO>zh-TW</LanguageISO></ComicInfo>',
      );
      final preview = await library.preview(_fsid);
      final job = await library.service.call('commit_imports', {
        'planId': preview['planId'],
        'requestId': 'editorial-source-metadata',
      });
      final finished = await library.waitForJob(job['jobId']);
      final id = (finished['items'] as List).single['documentId'] as String;
      final args = {'documentId': id};
      final saved = await library.service.call('get_editorial', args);
      expect(saved, isNot(contains('sourceMetadata')));
      final source = await library.service.call('get_editorial', {
        ...args,
        'includeSourceMetadata': true,
      });
      expect(
        source['sourceMetadata'],
        containsPair('publisher', 'Source press'),
      );
      expect(source['sourceMetadata'], containsPair('language', 'zh-TW'));
      expect(source['sourceMetadata'], containsPair('title', 'Source title'));
      expect(source['revision'], saved['revision']);
      expect(await library.service.call('get_editorial', args), saved);
    },
  );

  test('annotation pages use stable source identities and only read', () async {
    const seriesId = SeriesId('noted-series');
    const publicationId = PublicationId('noted-volume');
    for (final id in ['notes target', 'other-document', 'empty-document']) {
      library.catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: 'Series'),
          publication: const Publication(
            id: publicationId,
            seriesId: seriesId,
            title: 'Volume',
          ),
          document: Document(
            id: DocumentId(id),
            format: DocumentFormat.cbz,
            pageCount: 2,
          ),
        ),
      );
    }
    final stamp = DateTime.utc(2026, 11, 6);
    Annotation note(
      String id, {
      String documentId = 'notes target',
      AnnotationKind kind = AnnotationKind.pageNote,
      String title = '',
      String body = '',
      int? pageIndex,
      DateTime? updatedAt,
      DateTime? deletedAt,
    }) => Annotation(
      id: id,
      documentId: documentId,
      pageId: 'page + 2',
      pageIndex: pageIndex,
      kind: kind,
      title: title,
      body: body,
      createdAt: stamp,
      updatedAt: updatedAt ?? stamp,
      deletedAt: deletedAt,
    );

    final previewText = List.filled(200, '📖').join();
    final titled = note(
      'note-b',
      title: 'My title',
      body: 'Full text stays in Manjian.',
      pageIndex: 1,
      updatedAt: stamp.add(const Duration(seconds: 1)),
    );
    library.annotations.saveAll([
      note('note-c', kind: AnnotationKind.bookmark),
      titled,
      note('note-a', body: previewText),
      note('trashed', deletedAt: stamp),
      note('different-document', documentId: 'other-document'),
    ]);

    final service = library.service;
    library.db.execute('PRAGMA query_only=ON');
    final info = await service.call('get_library_info', {});
    final args = {
      'libraryId': info['libraryId'],
      'documentId': 'notes target',
      'limit': 2,
    };
    final first = await service.call('list_annotations', args);
    expect(first['libraryId'], info['libraryId']);
    expect(first['documentId'], 'notes target');
    expect(first['nextOffset'], 2);
    final rows = first['items'] as List<Map<String, Object?>>;
    expect(rows.map((item) => item['annotationId']), ['note-b', 'note-a']);
    expect(rows.first, {
      'documentId': 'notes target',
      'annotationId': 'note-b',
      'pageId': 'page + 2',
      'kind': 'pageNote',
      'pageIndex': 1,
      'title': 'My title',
      'link': NoteSourceLink.fromAnnotation(titled).uri.toString(),
    });
    final parsed = NoteSourceLink.parse(rows.first['link'] as String);
    expect(parsed.documentId, titled.documentId);
    expect(parsed.annotationId, titled.id);
    expect(parsed.pageId, titled.pageId);
    expect(rows.last['summary'], '${List.filled(159, '📖').join()}…');
    expect(rows.last.containsKey('pageIndex'), isFalse);
    final last = await service.call('list_annotations', {
      ...args,
      'offset': first['nextOffset'],
    });
    expect(last['nextOffset'], isNull);
    expect((last['items'] as List).single['annotationId'], 'note-c');
    expect((last['items'] as List).single['kind'], 'bookmark');

    expect(
      (await service.call('list_annotations', {
        'documentId': 'empty-document',
      }))['items'],
      isEmpty,
    );
    await expectLater(
      service.call('list_annotations', {...args, 'documentId': 'missing'}),
      throwsA(_error('document_not_found')),
    );
    await expectLater(
      service.call('list_annotations', {...args, 'libraryId': 'wrong-library'}),
      throwsA(_error('library_mismatch')),
    );
    await expectLater(
      service.call('list_annotations', {...args, 'limit': 101}),
      throwsA(_error('invalid_arguments')),
    );
    expect(library.remote.opens, 0);
    expect(library.opened, isEmpty);
  });

  test(
    'personal review export preserves identity, sources and clear intent',
    () async {
      final store = library.service.personalReviews;
      final volume = ReviewTarget.publication(const PublicationId('same-id'));
      final series = ReviewTarget.series(const SeriesId('same-id'));
      store.save(
        volume,
        rating: 8.25,
        comment: 'My volume review',
        expectedRevision: 0,
      );
      store.save(
        series,
        rating: 9,
        comment: 'Independent series review',
        expectedRevision: 0,
      );
      final source = ReviewSourceIdentity(
        provider: ReviewSourceProvider.bangumi,
        accountScope: 'synthetic-user-id',
        entityType: 'subject',
        entityId: '123',
      );
      store.linkSource(series, source);
      store.recordSourceSnapshot(
        series,
        ReviewSourceSnapshot(
          source: source,
          sourceRevision: 'collection-r1',
          acquiredAt: DateTime.utc(2026, 11, 9),
          rating: 7,
          comment: 'Separate source comment',
        ),
      );
      store.clear(series, expectedRevision: 1);

      library.db.execute('PRAGMA query_only=ON');
      final service = library.service;
      final info = await service.call('get_library_info', {});
      expect(info['capabilityVersion'], 5);
      final libraryId = info['libraryId'] as String;
      final volumeArgs = {
        'targetType': 'publication',
        'targetId': volume.id,
        'libraryId': libraryId,
      };
      final volumeResult = await service.call(
        'get_personal_review',
        volumeArgs,
      );
      expect(volumeResult, store.exportReview(volume, libraryId: libraryId));
      expect(volumeResult['protocol'], 'manjian-personal-review/v1');
      expect((volumeResult['review'] as Map)['rating'], 8.25);
      expect(volumeResult['libraryId'], libraryId);

      final cleared = await service.call('get_personal_review', {
        ...volumeArgs,
        'targetType': 'series',
      });
      expect(cleared, store.exportReview(series, libraryId: libraryId));
      expect((cleared['review'] as Map)['revision'], 2);
      expect((cleared['review'] as Map)['deletedAt'], isNotNull);
      expect((cleared['review'] as Map)['rating'], isNull);
      expect(cleared.containsKey('mediaCoreCollection'), isFalse);
      expect(
        (cleared['sources'] as List).single['snapshot']['fields']['rating'],
        7.0,
      );
      final empty = await service.call('get_personal_review', {
        ...volumeArgs,
        'targetId': 'not-yet-reviewed',
      });
      expect(empty['review'], isNull);
      expect(empty['sources'], isEmpty);

      for (final invalid in [
        {...volumeArgs, 'targetType': 'document'},
        {...volumeArgs, 'targetId': ''},
        {...volumeArgs, 'targetId': 'bad\u0001id'},
        {'targetType': 'series'},
      ]) {
        await expectLater(
          service.call('get_personal_review', invalid),
          throwsA(_error('invalid_arguments')),
        );
      }
      await expectLater(
        service.call('get_personal_review', {
          ...volumeArgs,
          'libraryId': 'other',
        }),
        throwsA(_error('library_mismatch')),
      );
      await expectLater(
        service.call('set_personal_review', volumeArgs),
        throwsA(_error('unknown_tool')),
      );
      expect(library.remote.opens, 0);
      expect(library.opened, isEmpty);

      // Personal data remains readable without a current file record and the
      // namespace survives an application restart.
      await library.reopen();
      expect(
        (await library.service.call('get_library_info', {}))['libraryId'],
        libraryId,
      );
      expect(
        await library.service.call('get_personal_review', volumeArgs),
        volumeResult,
      );
    },
  );

  test(
    'reading statistics export reads local totals and an exact series scope',
    () async {
      final store = library.service.readingStatistics;
      final now = DateTime.now();
      void save(String id, String series, DateTime day, int milliseconds) {
        store.save(
          ReadingTimeSession(
            id: id,
            localDay: readingLocalDay(day),
            target: ReadingActivityTarget(
              documentId: '$id-document',
              publicationId: '$id-publication',
              seriesId: series,
              documentTitle: 'Volume',
              seriesTitle: 'Series',
            ),
            startedAt: day,
            updatedAt: day.add(Duration(milliseconds: milliseconds)),
            elapsedMilliseconds: milliseconds,
          ),
        );
      }

      save('active', 'selected-series', now, 60000);
      save('second', 'different-series', now, 120000);
      save(
        'historical',
        'selected-series',
        DateTime(now.year - 1, 1, 1),
        30000,
      );
      library.db.execute('PRAGMA query_only=ON');
      final service = library.service;
      final info = await service.call('get_library_info', {});
      final all = await service.call('get_reading_statistics', {
        'libraryId': info['libraryId'],
      });
      expect(all['libraryId'], info['libraryId']);
      expect(all['seriesId'], isNull);
      expect(all['unit'], 'milliseconds');
      expect(all['weekStartsOn'], 'monday');
      expect(all['localDay'], readingLocalDay(now));
      expect(all['utcOffsetMinutes'], now.timeZoneOffset.inMinutes);
      for (final key in ['today', 'week', 'month', 'year']) {
        expect(all[key], 180000);
      }
      expect(all['total'], 210000);
      final selected = await service.call('get_reading_statistics', {
        'seriesId': 'selected-series',
      });
      expect(selected['seriesId'], 'selected-series');
      for (final key in ['today', 'week', 'month', 'year']) {
        expect(selected[key], 60000);
      }
      expect(selected['total'], 90000);
      final empty = await service.call('get_reading_statistics', {
        'seriesId': 'no-history',
      });
      expect(empty['total'], 0);
      await expectLater(
        service.call('get_reading_statistics', {'libraryId': 'wrong-library'}),
        throwsA(_error('library_mismatch')),
      );
      await expectLater(
        service.call('get_reading_statistics', {'seriesId': 1}),
        throwsA(_error('invalid_arguments')),
      );
      expect(library.remote.opens, 0);
      expect(library.opened, isEmpty);
    },
  );

  testWidgets(
    'Agent edits refresh the visible list and an open series detail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const seriesId = SeriesId('visible-series');
      library.catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: 'Original series'),
          publication: const Publication(
            id: PublicationId('visible-volume'),
            seriesId: seriesId,
            title: 'Volume 1',
          ),
          document: Document(
            id: const DocumentId('visible-document'),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
      Future<void> rename(String title) async {
        final plan = await library.service.call('preview_library_changes', {
          'changes': [
            {
              'kind': 'series',
              'id': seriesId.value,
              'patch': {'title': title},
            },
          ],
        });
        await library.service.call('apply_library_changes', {
          'planId': plan['planId'],
          'requestId': title,
        });
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(ComicNotesApp(catalog: library.catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      expect(find.text('Original series'), findsWidgets);
      await rename('Updated list');
      expect(find.text('Updated list'), findsWidgets);
      await tester.tap(find.text('Updated list').first);
      await tester.pumpAndSettle();
      expect(find.text('卷册列表'), findsOneWidget);
      await rename('Updated detail');
      expect(seriesDetailTitle('Updated detail'), findsOneWidget);
      expect(find.text('卷册列表'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('interactive agent requests use the existing library window', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final links = StreamController<Uri>.broadcast();
    addTearDown(links.close);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: library.catalog,
        downloadQueue: library.queue,
        agentResourceLinks: links.stream,
      ),
    );
    await tester.pumpAndSettle();
    links.add(Uri.parse('manjian-agent://workflow/downloadQueue'));
    await tester.pumpAndSettle();
    expect(find.text('下载队列'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    links.add(Uri.parse('manjian-agent://workflow/notes'));
    await tester.pumpAndSettle();
    expect(find.text('笔记工作区'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Windows Agent opens file association and note-link settings',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: library.catalog,
          agentResourceLinks: links.stream,
        ),
      );
      await tester.pumpAndSettle();
      links.add(Uri.parse('manjian-agent://workflow/fileAssociations'));
      await tester.pumpAndSettle();
      expect(find.text('漫画文件的默认打开方式'), findsOneWidget);
      expect(find.text('启用笔记回源链接'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  test(
    'native-copy export reports unsupported capability before reading a volume',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final preview = await library.preview(_fsid);
      final commit = await library.service.call('commit_imports', {
        'planId': preview['planId'],
        'requestId': 'native-copy-capability',
      });
      final imported = await library.waitForJob(commit['jobId']);
      final item = (imported['items'] as List).single as Map;
      expect(item['state'], 'registered');
      final export = await library.service.call('export_volume', {
        'documentId': item['documentId'],
        'format': 'nativeCopy',
      });
      final done = await library.waitForJob(export['jobId']);
      expect(done['state'], 'failed');
      expect((done['error'] as Map)['code'], 'native_copy_unsupported');
    },
  );

  if (Platform.environment['MANJIAN_MCP_E2E'] == '1') {
    test('SDK discovers and calls real service tools over HTTP', () async {
      final token = generateUuidV4();
      final server = AgentServer(library.service.call, port: 0);
      await server.start(token);
      addTearDown(server.close);
      var root = Directory.current;
      while (!File(
        '${root.path}/tools/manjian_mcp/fixtures/call-tool.mjs',
      ).existsSync()) {
        if (root.parent.path == root.path) {
          throw StateError('Find repository root');
        }
        root = root.parent;
      }
      Future<Map<String, dynamic>> call(
        String tool,
        Map<String, Object?> args,
      ) async {
        final result = await Process.run(
          'node',
          [
            '${root.path}/tools/manjian_mcp/fixtures/call-tool.mjs',
            tool,
            jsonEncode(args),
          ],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
          environment: {
            'MANJIAN_AGENT_URL': server.endpoint.toString(),
            'MANJIAN_AGENT_TOKEN': token,
          },
        );
        expect(result.exitCode, 0, reason: result.stderr as String);
        final reply =
            jsonDecode(result.stdout as String) as Map<String, dynamic>;
        expect(reply['isError'], isFalse, reason: reply.toString());
        return reply['result'] as Map<String, dynamic>;
      }

      final sources = await call('list_sources', {});
      expect((sources['sources'] as List).single['accountId'], _accountId);
      final preview = await call('preview_imports', {
        ...library.binding,
        'files': [
          {
            'fsid': _fsid,
            'newSeriesTitle': 'MCP Synthetic',
            'volumeNumber': 1,
            'edition': 'Deluxe',
          },
        ],
      });
      final commit = await call('commit_imports', {
        'planId': preview['planId'],
        'requestId': 'sdk',
      });
      final job = await call('get_job', {'jobId': commit['jobId']});
      final item = (job['items'] as List).single as Map;
      expect(item['state'], 'registered');
      final matches = await call('search_library', {'query': 'MCP Synthetic'});
      expect(
        (matches['items'] as List).single['documentId'],
        item['documentId'],
      );
      final series = await call('get_series', {'seriesId': item['seriesId']});
      expect((series['files'] as List).single['edition'], 'Deluxe');
      final metadata = await call('preview_library_changes', {
        'changes': [
          {
            'kind': 'series',
            'id': item['seriesId'],
            'patch': {'author': 'SDK Edit'},
          },
        ],
      });
      await call('apply_library_changes', {
        'planId': metadata['planId'],
        'requestId': 'sdk-edit',
      });
      final inbox = await call('get_local_import_inbox', {});
      final source = File('${inbox['directory']}/本地验收 第 4 卷.cbz');
      await source.writeAsBytes(bytes);
      final staged = await call('get_local_import_inbox', {});
      expect(staged['fileNames'], ['本地验收 第 4 卷.cbz']);

      Future<Map<String, dynamic>> finishedFileJob(
        Map<String, dynamic> pending,
      ) async {
        for (var i = 0; i < 100; i++) {
          final job = await library.service.call('get_job', {
            'jobId': pending['jobId'],
          });
          if (job['state'] != 'running') {
            expect(job['state'], 'finished', reason: job.toString());
            return Map<String, dynamic>.from(job['result'] as Map);
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        fail('File job did not finish');
      }

      final local = await finishedFileJob(
        await call('import_local_files', {
          'fileNames': ['本地验收 第 4 卷.cbz'],
        }),
      );
      final localItem = (local['items'] as List).single as Map;
      expect(localItem['state'], 'registered');
      final localId = localItem['documentId'] as String;
      expect(await source.readAsBytes(), bytes);
      final localEntry = library.catalog.browseDocument(DocumentId(localId))!;
      expect(localEntry.publication.number, 4);
      final namePlan = await call('preview_volume_names', {
        'documentIds': [localId],
        'numberFormat': {'prefix': 'Vol. ', 'suffix': '', 'digits': 2},
      });
      final nameCandidate = (namePlan['items'] as List).single as Map;
      expect(nameCandidate['proposedDisplayName'], 'Vol. 04');
      expect(nameCandidate['fullName'], source.uri.pathSegments.last);
      expect(
        library.catalog.browseDocument(DocumentId(localId))!.publication.title,
        localEntry.publication.title,
      );
      await call('apply_library_changes', {
        'planId': namePlan['planId'],
        'requestId': 'regenerate-volume-title',
      });
      expect(
        library.catalog.browseDocument(DocumentId(localId))!.publication.title,
        'Vol. 04',
      );

      final again = await finishedFileJob(
        await call('import_local_files', {
          'fileNames': ['本地验收 第 4 卷.cbz'],
        }),
      );
      expect((again['items'] as List).single['state'], 'already_registered');
      final json = await finishedFileJob(
        await call('export_volume', {
          'documentId': localId,
          'format': 'editorialJson',
        }),
      );
      final exported =
          jsonDecode(await File(json['path'] as String).readAsString()) as Map;
      expect(exported['documentId'], localId);
      expect(exported['pageCount'], 2);

      final scan = await finishedFileJob(
        await call('scan_volume_chapters', {
          'documentIds': [localId, item['documentId']],
        }),
      );
      expect(
        (scan['items'] as List).first['requiresReview'],
        isTrue,
        reason: scan.toString(),
      );
      expect(
        (scan['items'] as List).last['error']['code'],
        'local_copy_required',
      );

      final seq = await call('list_document_pages', {
        'documentId': localId,
        'limit': 1,
      });
      final firstPage = (seq['items'] as List).single as Map;
      final bookmark = await call('create_annotation', {
        'documentId': localId,
        'pageId': firstPage['pageId'],
        'kind': 'bookmark',
        'title': 'Fixture bookmark',
        'tags': ['旧标签'],
      });
      final bookmarkId = (bookmark['annotation'] as Map)['id'];
      final tags = await call('merge_annotation_tags', {
        'sources': ['旧标签'],
        'target': '新标签',
      });
      expect(tags['changedCount'], 1);
      final counts = await call('list_annotation_tags', {});
      expect((counts['items'] as List).single['name'], '新标签');
      for (final format in ['markdown', 'html']) {
        final output = await finishedFileJob(
          await call('export_annotations', {
            'annotationIds': [bookmarkId],
            'format': format,
            'title': 'Fixture notes',
          }),
        );
        expect(output['annotationCount'], 1);
        final exported = await File(output['path'] as String).readAsString();
        expect(exported, contains('Fixture bookmark'));
        expect(exported, contains('manjian://note'));
      }
      for (final scope in ['notes', 'library']) {
        final output = await finishedFileJob(
          await call('create_backup', {'scope': scope}),
        );
        final manifest =
            jsonDecode(
                  await File(output['manifestPath'] as String).readAsString(),
                )
                as Map;
        expect(manifest['format'], 'manjian-$scope-backup');
      }
      await File(
        '${library.directory.path}/data/covers/fixture-image',
      ).create(recursive: true).then((file) => file.writeAsString('preview'));
      final usageBefore = await call('get_storage_usage', {});
      expect((usageBefore['cacheBytes'] as Map)['covers'], 7);
      expect(
        (await call('clear_cache', {'kind': 'covers'}))['state'],
        'cleared',
      );
      final usageAfter = await call('get_storage_usage', {});
      expect((usageAfter['cacheBytes'] as Map)['covers'], 0);
      expect(usageAfter['importedBytes'], usageBefore['importedBytes']);

      final edited = await call('get_series', {'seriesId': item['seriesId']});
      expect(edited['author'], 'SDK Edit');
      await call('open_resource', {'documentId': item['documentId']});
      expect(
        library.opened.single.queryParameters['document'],
        item['documentId'],
      );
      final document = await library.preparations.open(
        DocumentId(item['documentId'] as String),
      );
      await checkImage(await document.readPage(0));
      await document.close();
      final documentId = DocumentId(item['documentId'] as String);
      final page = library.catalog.pagesForDocument(documentId).first;
      final stamp = DateTime.utc(2026, 11, 6);
      library.annotations.save(
        Annotation(
          id: 'sdk-note',
          documentId: documentId,
          pageId: page.id,
          pageIndex: page.pageIndex,
          kind: AnnotationKind.pageNote,
          body: '',
          title: 'SDK note',
          createdAt: stamp,
          updatedAt: stamp,
        ),
      );
      final info = await call('get_library_info', {});
      final annotations = await call('list_annotations', {
        'libraryId': info['libraryId'],
        'documentId': documentId.value,
      });
      expect(annotations['libraryId'], info['libraryId']);
      final annotation = (annotations['items'] as List).single as Map;
      final sourceLink = NoteSourceLink.parse(annotation['link'] as String);
      expect(sourceLink.documentId, documentId);
      expect(sourceLink.annotationId, const AnnotationId('sdk-note'));
      expect(sourceLink.pageId, page.id);
      final full = await call('get_annotation', {'annotationId': 'sdk-note'});
      final changed = await call('change_annotation', {
        'action': 'edit',
        'annotationId': 'sdk-note',
        'expectedRevision': full['revision'],
        'body': 'Updated through stdio',
      });
      expect((changed['annotation'] as Map)['body'], 'Updated through stdio');
      await call('open_workflow', {
        'workflow': 'renameVolume',
        'documentId': documentId.value,
      });
      expect(library.workflows.single, (
        AgentWorkflow.renameVolume,
        documentId,
      ));
    });
  }

  test(
    'path lookup, fixed plan, registration, preparation, and replay',
    () async {
      final service = library.service;
      final preview = await service.call('preview_imports', {
        ...library.binding,
        'files': [
          {
            'path': '/Comics/One.cbz',
            'newSeriesTitle': 'Work',
            'volumeNumber': 1,
            'edition': 'Deluxe',
          },
        ],
      });
      expect(library.catalog.summaryEntries, isEmpty);
      expect(library.remote.opens, 0);
      expect((preview['items'] as List).single['source']['fsid'], _fsid);
      final args = {'planId': preview['planId'], 'requestId': 'once'};
      final commit = await service.call('commit_imports', args);
      final job = await library.waitForJob(commit['jobId']);
      final result = (job['items'] as List).single as Map;
      final id = DocumentId(result['documentId'] as String);
      expect(result['state'], 'registered');
      expect(result['sync'], 'notConfigured');
      expect(library.catalog.browseDocument(id)?.edition, 'Deluxe');
      expect(
        library.catalog.browseDocument(id)?.publication.type,
        PublicationType.volume,
      );
      expect(library.catalog.browseDocument(id)?.publication.sortOrder, 1);
      final doc = await library.preparations.open(id);
      await checkImage(await doc.readPage(0));
      await doc.close();
      expect(library.catalog.pagesForDocument(id), hasLength(2));
      final replay = await service.call('commit_imports', args);
      expect(replay['jobId'], commit['jobId']);
      expect(library.catalog.summaryEntries, hasLength(1));
      final another = await library.preview(_fsid);
      await expectLater(
        service.call('commit_imports', {...args, 'planId': another['planId']}),
        throwsA(_error('request_id_reused')),
      );
      final secondCommit = await service.call('commit_imports', {
        'planId': another['planId'],
        'requestId': 'new-plan',
      });
      final duplicate = await library.waitForJob(secondCommit['jobId']);
      expect(
        (duplicate['items'] as List).single['state'],
        'already_registered',
      );
      expect((duplicate['items'] as List).single['documentId'], id.value);
      await service.call('open_resource', {'documentId': id.value});
      expect(library.opened.single.queryParameters['open'], 'start');
      expect(library.catalog.browseDocument(id)?.progress, isNull);
    },
  );

  test(
    'classified Baidu import preserves the approved title and type',
    () async {
      library.remote.bytes = remoteArchive(
        count: 2,
        comicInfo:
            '<ComicInfo><Title>文件标题</Title><Number>8</Number>'
            '<Writer>画集作者</Writer><Publisher>资料出版社</Publisher></ComicInfo>',
      );
      final series = Series(id: const SeriesId('existing'), title: '原作系列');
      library.catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('existing-volume'),
            seriesId: series.id,
            title: '第一卷',
          ),
          document: Document(
            id: const DocumentId('existing-document'),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
      final plan = await library.service.call('preview_imports', {
        ...library.binding,
        'defaults': {'seriesId': series.id.value, 'publicationType': 'artbook'},
        'files': [
          {'fsid': _fsid, 'title': '经核对的画集', 'sortOrder': 12},
          {'fsid': _second, 'title': '排序资料', 'volumeNumber': 2},
        ],
      });
      final items = (plan['items'] as List).cast<Map>();
      expect(
        items.first['organization'],
        containsPair('publicationType', 'artbook'),
      );
      expect(items.first['organization'], containsPair('volumeNumber', null));
      expect(items.first['organization'], containsPair('sortOrder', 12));
      expect(items.last['state'], 'blocked');
      expect(items.last['code'], 'invalid_arguments');
      expect(library.catalog.summaryEntries, hasLength(1));
      expect(library.remote.opens, 0);

      await library.reopen();
      final request = {'planId': plan['planId'], 'requestId': 'artbook-import'};
      final committed = await library.service.call('commit_imports', request);
      final job = await library.waitForJob(committed['jobId']);
      final result = (job['items'] as List).first as Map;
      expect(result['state'], 'registered');
      final id = DocumentId(result['documentId'] as String);
      final document = await library.preparations.open(id);
      try {
        await checkImage(await document.readPage(0));
      } finally {
        await document.close();
      }
      final entry = library.catalog.browseDocument(id)!;
      expect(entry.series.id, series.id);
      expect(entry.series.title, '原作系列');
      expect(entry.series.author, isNull);
      expect(entry.publication.title, '经核对的画集');
      expect(entry.publication.type, PublicationType.artbook);
      expect(entry.publication.number, isNull);
      expect(entry.publication.sortOrder, 12);
      expect(entry.editionPublisher, '资料出版社');
      expect(
        (await library.service.call('commit_imports', request))['jobId'],
        committed['jobId'],
      );
      expect(library.catalog.summaryEntries, hasLength(2));

      final repeated = await library.preview(_fsid);
      final existing = await library.service.call('commit_imports', {
        'planId': repeated['planId'],
        'requestId': 'already-artbook',
      });
      final repeatedJob = await library.waitForJob(existing['jobId']);
      final registered = (repeatedJob['items'] as List).single as Map;
      expect(registered['state'], 'already_registered');
      expect(registered['documentId'], id.value);
      expect(
        library.catalog.browseDocument(id)?.publication.type,
        PublicationType.artbook,
      );
    },
  );

  test(
    'explicit CBZ and PDF variants register to one named publication',
    () async {
      library.remote.paths[_second] = '/Comics/Inner/Two.pdf';
      final plan = await library.previewArtbookGroup();
      final previews = (plan['items'] as List).cast<Map>();
      expect(previews.map((item) => item['state']), everyElement('ready'));
      final publicationId = previews.first['organization']['publicationId'];
      expect(publicationId, isA<String>());
      expect(previews.last['organization']['publicationId'], publicationId);
      expect(library.catalog.summaryEntries, isEmpty);
      expect(library.remote.opens, 0);

      await library.reopen();
      final request = {
        'planId': plan['planId'],
        'requestId': 'artbook-variants',
      };
      final committed = await library.service.call('commit_imports', request);
      final job = await library.waitForJob(committed['jobId']);
      final results = (job['items'] as List).cast<Map>();
      expect(results.map((item) => item['state']), everyElement('registered'));
      expect(
        results.map((item) => item['publicationId']),
        everyElement(publicationId),
      );
      expect(results.map((item) => item['documentId']).toSet(), hasLength(2));
      expect(results.map((item) => item['seriesId']).toSet(), hasLength(1));
      expect(results.map((item) => item['resource']['format']), ['cbz', 'pdf']);
      expect(results.map((item) => item['resource']['edition']), ['台版', '日版']);
      final entries = library.catalog.summaryEntries;
      expect(
        entries.map((entry) => entry.publication.type),
        everyElement(PublicationType.artbook),
      );
      expect(
        entries.map((entry) => entry.publication.sortOrder),
        everyElement(7),
      );
      expect(
        entries.map((entry) => entry.publication.number),
        everyElement(isNull),
      );
      expect(
        (await library.service.call('commit_imports', request))['jobId'],
        committed['jobId'],
      );
      expect(library.catalog.summaryEntries, hasLength(2));
    },
  );

  test(
    'publication group preview blocks inconsistent or repeated members',
    () async {
      final inconsistent = await library.previewArtbookGroup(
        second: {'title': '不同画集'},
      );
      final items = (inconsistent['items'] as List).cast<Map>();
      expect(items.map((item) => item['state']), everyElement('blocked'));
      expect(
        items.map((item) => item['code']),
        everyElement('publication_group_conflict'),
      );

      final repeated = await library.previewArtbookGroup(
        second: {'fsid': _fsid},
      );
      expect((repeated['items'] as List).map((item) => item['state']), [
        'blocked',
        'skipped',
      ]);
      expect(library.catalog.summaryEntries, isEmpty);
    },
  );

  test('new registration outside the group blocks untouched members', () async {
    final group = await library.previewArtbookGroup();
    final outside = await library.preview(_second);
    final outsideCommit = await library.service.call('commit_imports', {
      'planId': outside['planId'],
      'requestId': 'outside-group',
    });
    final outsideJob = await library.waitForJob(outsideCommit['jobId']);
    final outsideId = (outsideJob['items'] as List).single['documentId'];

    final commit = await library.service.call('commit_imports', {
      'planId': group['planId'],
      'requestId': 'stale-group',
    });
    final job = await library.waitForJob(commit['jobId']);
    final items = (job['items'] as List).cast<Map>();
    expect(items.map((item) => item['state']), everyElement('failed'));
    expect(
      items.map((item) => item['code']),
      everyElement('publication_group_conflict'),
    );
    expect(library.catalog.summaryEntries.single.document.id.value, outsideId);
    final newPreview = await library.previewArtbookGroup();
    expect(
      (newPreview['items'] as List).map((item) => item['state']),
      everyElement('blocked'),
    );
  });

  test(
    'directory imports keep successful items and reject changed versions',
    () async {
      final preview = await library.service.call('preview_imports', {
        ...library.binding,
        'directory': '/Comics',
        'recursive': true,
        'defaults': {'newSeriesTitle': 'Collected'},
      });
      expect(preview['complete'], isTrue);
      expect(preview['items'], hasLength(2));
      library.remote.revisions[_second] = 'changed';
      final commit = await library.service.call('commit_imports', {
        'planId': preview['planId'],
        'requestId': 'directory',
      });
      final job = await library.waitForJob(commit['jobId']);
      expect((job['items'] as List).map((item) => item['state']), [
        'registered',
        'failed',
      ]);
      expect((job['items'] as List).last['code'], 'version_changed');
      expect(library.catalog.summaryEntries, hasLength(1));
    },
  );

  test(
    'preview refuses wrong account, and cancellation leaves no pending item',
    () async {
      final plan = await library.preview(_fsid);
      library.db.execute('DELETE FROM source_accounts');
      library.saveAccount('different-account');
      await expectLater(
        library.service.call('commit_imports', {
          'planId': plan['planId'],
          'requestId': 'mismatch',
        }),
        throwsA(_error('account_mismatch')),
      );
      library.db.execute('DELETE FROM source_accounts');
      library.saveAccount(_accountId);
      final delayed = Completer<void>();
      library.remote.beforeStat = () => delayed.future;
      final job = await library.service.call('commit_imports', {
        'planId': plan['planId'],
        'requestId': 'cancel',
      });
      await library.service.call('cancel_job', {'jobId': job['jobId']});
      delayed.complete();
      final result = await library.waitForJob(job['jobId']);
      expect((result['items'] as List).single['state'], 'cancelled');
      expect(library.catalog.summaryEntries, isEmpty);
    },
  );

  test(
    'result write failure rolls back registration and retries once',
    () async {
      final plan = await library.preview(_fsid);
      library.db.execute('''CREATE TRIGGER test_result_failure
      BEFORE UPDATE OF state ON agent_import_items WHEN new.state='registered'
      BEGIN SELECT RAISE(ABORT,'test result failure'); END''');
      final committed = await library.service.call('commit_imports', {
        'planId': plan['planId'],
        'requestId': 'result-write-failure',
      });
      final id = committed['jobId'];
      final failed = await library.waitForJob(id);
      expect((failed['items'] as List).single['retryable'], true);
      expect(library.catalog.summaryEntries, isEmpty);
      expect(library.db.select('SELECT id FROM series'), isEmpty);

      library.db.execute('DROP TRIGGER test_result_failure');
      await library.service.call('retry_job', {'jobId': id});
      final success = await library.waitForJob(id);
      expect((success['items'] as List).single['state'], 'registered');
      expect(library.catalog.summaryEntries, hasLength(1));
      await library.service.call('undo_operation', {'operationId': id});
      expect(library.catalog.summaryEntries, isEmpty);
    },
  );

  test(
    'durable job survives reopening and scoped patches protect manual edits',
    () async {
      final plan = await library.preview(_fsid);
      final commitArgs = {'planId': plan['planId'], 'requestId': 'reopen'};
      final committed = await library.service.call(
        'commit_imports',
        commitArgs,
      );
      final job = await library.waitForJob(committed['jobId']);
      final row = (job['items'] as List).single as Map;
      final id = SeriesId(row['seriesId'] as String);
      final document = DocumentId(row['documentId'] as String);
      final opened = await library.preparations.open(document);
      await opened.close();
      await library.reopen();
      final replay = await library.service.call('commit_imports', commitArgs);
      expect(replay['jobId'], committed['jobId']);
      expect(library.catalog.summaryEntries, hasLength(1));

      Future<Map<String, Object?>> preview() =>
          library.service.call('preview_library_changes', {
            'changes': [
              {
                'kind': 'series',
                'id': id.value,
                'patch': {'author': 'New author', 'originalTitle': 'Original'},
              },
              {
                'kind': 'wantToRead',
                'seriesId': id.value,
                'patch': {'included': true},
              },
              {
                'kind': 'bookmark',
                'seriesId': id.value,
                'patch': {
                  'url': 'https://example.org/book?a=1&b=2',
                  'label': 'Reference',
                },
              },
            ],
          });
      final stale = await preview();
      expect(library.catalog.findSeries(id)?.author, isNull);
      expect(library.links.linksFor(id), isEmpty);

      final clear = await library.service.call('preview_library_changes', {
        'changes': [
          {
            'kind': 'series',
            'id': id.value,
            'patch': {'description': null},
          },
        ],
      });
      await library.service.call('apply_library_changes', {
        'planId': clear['planId'],
        'requestId': 'explicit-clear',
      });
      expect(
        library.db.select(
          'SELECT field FROM series_field_locks WHERE series_id=? AND field=?',
          [id.value, 'description'],
        ),
        hasLength(1),
      );
      final original = library.catalog.findSeries(id)!;
      library.catalog.saveSeries(
        Series(id: id, title: original.title, author: 'Human'),
      );
      await expectLater(
        library.service.call('apply_library_changes', {
          'planId': stale['planId'],
          'requestId': 'stale',
        }),
        throwsA(_error('revision_conflict')),
      );

      final fresh = await preview();
      final applied = await library.service.call('apply_library_changes', {
        'planId': fresh['planId'],
        'requestId': 'metadata',
      });
      expect(library.catalog.findSeries(id)?.author, 'New author');
      expect(library.catalog.findSeries(id)?.originalTitle, 'Original');
      expect(library.catalog.wantToReadSeriesIds, contains(id));
      expect(
        library.links.linksFor(id).single.url,
        'https://example.org/book?a=1&b=2',
      );
      await library.service.call('undo_operation', {
        'operationId': applied['operationId'],
      });
      expect(library.catalog.findSeries(id)?.author, 'Human');
      expect(library.catalog.wantToReadSeriesIds, isNot(contains(id)));
      expect(library.links.linksFor(id), isEmpty);

      await expectLater(
        library.service.call('undo_operation', {
          'operationId': committed['jobId'],
        }),
        throwsA(_error('dependent_library_data')),
      );
    },
  );
}

Matcher _error(String code) =>
    isA<AgentToolException>().having((error) => error.code, 'code', code);

class _Library {
  _Library(this.directory, this.remote);
  final Directory directory;
  final _Baidu remote;
  late Database db;
  late SqliteLibraryCatalog catalog;
  late SqliteAnnotationStore annotations;
  late SqliteSourceAccountStore accounts;
  late SourceRegistry registry;
  late RemotePreparationController preparations;
  late DownloadQueue queue;
  late SeriesRelatedLinksStore links;
  late AgentLibraryService service;
  final appearance = AppPreferencesStore();
  final readingPreferences = ReaderPreferencesStore();
  final opened = <Uri>[];
  final workflows = <(AgentWorkflow, DocumentId?)>[];

  static Future<_Library> create(Uint8List bytes) async {
    final root = await Directory.systemTemp.createTemp('manjian-agent-test-');
    addTearDown(() => root.delete(recursive: true));
    final library = _Library(root, _Baidu(bytes))..initialize();
    addTearDown(library.close);
    return library;
  }

  Map<String, Object?> get binding => {
    'sourceId': remote.id.value,
    'accountId': _accountId,
  };

  void initialize() {
    final data = Directory('${directory.path}/data')
      ..createSync(recursive: true);
    db = sqlite3.open('${data.path}/comicnotes.sqlite');
    catalog = SqliteLibraryCatalog(db);
    annotations = SqliteAnnotationStore(db);
    accounts = SqliteSourceAccountStore(db);
    saveAccount(_accountId);
    registry = SourceRegistry([
      const LocalStorageSource(),
      SessionStorageSource(remote, SourceSession()),
    ]);
    final documents = SqliteDocumentStore(db);
    final offline = OfflineCoordinator(
      store: SqliteOfflineStore(db),
      documents: documents,
      replicas: documents,
      registry: registry,
      files: OfflineFiles('${directory.path}/offline'),
      usage: ReplicaUsage(),
      validateImage: checkImage,
    );
    final opener = OpenDocumentUseCase(
      documents: documents,
      replicas: documents,
      sources: registry,
      pageMaps: catalog,
    );
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
      onPreparedMetadata: (id, fingerprint, info) {
        fillComicSourceMetadata(catalog, id, fingerprint, info);
      },
    );
    preparations = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: importer,
      openRaw: opener.execute,
    );
    queue = DownloadQueue(
      store: SqliteDownloadQueueStore(db),
      offline: offline,
      readingActivity: preparations,
      isReading: () => preparations.isReading,
      inspect: preparations.prepareForDownload,
    )..recover();
    links = SeriesRelatedLinksStore(db);
    service = AgentLibraryService(
      catalog: catalog,
      annotations: annotations,
      database: db,
      registry: registry,
      accounts: accounts,
      importer: importer,
      preparations: preparations,
      downloadQueue: queue,
      links: links,
      syncConfigured: () => false,
      openResource: (uri) async => opened.add(uri),
      openWorkflow: (workflow, document) async =>
          workflows.add((workflow, document)),
      browseSources: () => [
        BrowseSourceInfo(
          remote.id,
          'Fixture',
          BaiduLocator.directory('/Comics'),
          'ready',
        ),
      ],
      createMetadataSearcher: _MetadataFixture.new,
      appPreferences: appearance,
      readerPreferences: readingPreferences,
      localStorage: LocalStorageService(
        supportDirectory: data,
        activities: {
          for (final kind in StorageCacheKind.values) kind: DiskCacheActivity(),
        },
      ),
      fileWorkflows: AgentFileWorkflows(
        inbox: Directory('${directory.path}/inbox'),
        output: Directory('${directory.path}/out'),
        attachments: NoteAttachments('${data.path}/note-attachments'),
        libraryBackup: LibraryBackup(data.path),
        localImporter: () => LocalComicImporter(
          catalog: catalog,
          directory: '${data.path}/documents',
        ),
      ),
    );
  }

  void saveAccount(String accountId) {
    final now = DateTime.utc(2026, 11, 5);
    accounts.save(
      SourceAccount(
        id: remote.id,
        provider: 'baidu',
        accountId: accountId,
        authProfileId: 'fixture',
        displayName: 'Fixture',
        credentialRef: 'synthetic-only',
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
  }

  Future<Map<String, Object?>> preview(String fsid) =>
      service.call('preview_imports', {
        ...binding,
        'files': [
          {'fsid': fsid, 'newSeriesTitle': 'Synthetic'},
        ],
      });

  Future<Map<String, Object?>> previewArtbookGroup({
    Map<String, Object?> second = const {},
  }) => service.call('preview_imports', {
    ...binding,
    'defaults': {
      'newSeriesTitle': '分组作品',
      'title': '经核对的同一本画集',
      'publicationType': 'artbook',
      'sortOrder': 7,
    },
    'files': [
      {'fsid': _fsid, 'publicationGroup': 'artbook', 'edition': '台版'},
      {
        'fsid': _second,
        'publicationGroup': 'artbook',
        'edition': '日版',
        ...second,
      },
    ],
  });

  Future<Map<String, Object?>> waitForJob(Object? id) async {
    for (var i = 0; i < 200; i++) {
      final job = await service.call('get_job', {'jobId': id});
      if (job['state'] != 'running') return job;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('Import did not settle');
  }

  Future<void> reopen() async {
    service.personalReviews.dispose();
    service.readingStatistics.dispose();
    preparations.dispose();
    queue.dispose();
    catalog.close();
    initialize();
  }

  Future<void> close() async {
    appearance.dispose();
    readingPreferences.dispose();
    service.personalReviews.dispose();
    service.readingStatistics.dispose();
    preparations.dispose();
    queue.dispose();
    catalog.close();
  }
}

class _MetadataFixture implements OnlineMetadataSearcher {
  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) async => [
    OnlineMetadataCandidate(
      source: source,
      id: 'synthetic-1',
      title: query,
      publisher: '测试出版社',
      volume: '${volume ?? 1}',
      language: 'zh-TW',
    ),
  ];

  @override
  void close() {}
}

class _WebDav extends RemoteFixture {
  _WebDav(super.bytes) : super(id: const SourceId('fixture-dav'));
  static final file = SourceLocator('webdav:/漫画/卷一.cbz');

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => [
    SourceEntry(locator: file, name: '卷一.cbz', kind: SourceEntryKind.file),
  ];

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => SourceStat(
    locator: locator,
    kind: SourceEntryKind.file,
    size: bytes.length,
    name: '卷一.cbz',
    revision: revision,
  );
}

class _Baidu extends RemoteFixture {
  _Baidu(super.bytes);
  final revisions = {_fsid: 'r1', _second: 'r1'};
  final paths = {_fsid: '/Comics/One.cbz', _second: '/Comics/Inner/Two.cbz'};

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final result = await super.stat(locator, cancellation: cancellation);
    cancellation?.throwIfCancelled();
    final fsid = BaiduLocator.fsid(locator);
    final path = paths[fsid]!;
    return SourceStat(
      locator: locator,
      kind: result.kind,
      size: result.size,
      revision: revisions[fsid],
      path: path,
      name: path.split('/').last,
    );
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final directory = BaiduLocator.directoryPath(locator);
    return [
      if (directory == '/Comics')
        SourceEntry(
          locator: BaiduLocator.directory('/Comics/Inner'),
          name: 'Inner',
          kind: SourceEntryKind.directory,
        ),
      for (final file in paths.entries)
        if (file.value.substring(0, file.value.lastIndexOf('/')) == directory)
          SourceEntry(
            locator: BaiduLocator.file(file.key),
            name: file.value.split('/').last,
            path: file.value,
            kind: SourceEntryKind.file,
          ),
    ];
  }
}
