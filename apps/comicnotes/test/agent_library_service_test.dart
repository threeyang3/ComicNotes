import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/automation/agent_library_service.dart';
import 'package:comicnotes/features/automation/agent_server.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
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

const _accountId = 'synthetic-account';
const _fsid = '9007199254740993';
const _second = '9007199254740995';

void main() {
  late _Library library;
  final bytes = remoteArchive(count: 2);
  setUp(() async => library = await _Library.create(bytes));
  tearDown(() async => library.close());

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
      expect(info['capabilityVersion'], 3);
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
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      expect(find.text('Original series'), findsWidgets);
      await rename('Updated list');
      expect(find.text('Updated list'), findsWidgets);
      await tester.tap(find.text('Updated list').first);
      await tester.pumpAndSettle();
      expect(find.text('卷册与版本'), findsOneWidget);
      await rename('Updated detail');
      expect(find.text('Updated detail'), findsWidgets);
      expect(find.text('卷册与版本'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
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
  final opened = <Uri>[];

  static Future<_Library> create(Uint8List bytes) async {
    final root = await Directory.systemTemp.createTemp('manjian-agent-test-');
    return _Library(root, _Baidu(bytes))..initialize();
  }

  Map<String, Object?> get binding => {
    'sourceId': remote.id.value,
    'accountId': _accountId,
  };

  void initialize() {
    db = sqlite3.open('${directory.path}/library.sqlite');
    catalog = SqliteLibraryCatalog(db);
    annotations = SqliteAnnotationStore(db);
    accounts = SqliteSourceAccountStore(db);
    saveAccount(_accountId);
    registry = SourceRegistry([SessionStorageSource(remote, SourceSession())]);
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
    service.personalReviews.dispose();
    service.readingStatistics.dispose();
    preparations.dispose();
    queue.dispose();
    catalog.close();
    await directory.delete(recursive: true);
  }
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
