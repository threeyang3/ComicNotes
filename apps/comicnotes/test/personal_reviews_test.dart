import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_card.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final volume = ReviewTarget.publication(const PublicationId('volume-1'));
  final series = ReviewTarget.series(const SeriesId('series-1'));
  final source = ReviewSourceIdentity(
    provider: ReviewSourceProvider.bangumi,
    accountScope: '1234',
    entityType: 'subject',
    entityId: '5678',
  );
  final time = DateTime.utc(2026, 11, 9, 8);

  PersonalReviewStore createStore(bool memory) {
    final database = memory ? null : sqlite3.openInMemory();
    if (database != null) {
      migrateComicNotesDatabase(database);
      addTearDown(database.dispose);
    }
    final store = PersonalReviewStore(database, now: () => time);
    addTearDown(store.dispose);
    return store;
  }

  for (final memory in [true, false]) {
    test('volume and series opinions remain independent ($memory)', () {
      final store = createStore(memory);
      final first = store.save(
        volume,
        rating: 8.25,
        comment: '第一卷很有趣。',
        expectedRevision: 0,
      );
      store.save(series, rating: 7, comment: '整体看还有余地。', expectedRevision: 0);
      expect(first.revision, 1);
      expect(store.get(volume)!.rating, 8.25);
      expect(store.get(series)!.rating, 7);
      store.save(volume, rating: 0, comment: '', expectedRevision: 1);
      expect(store.get(volume)!.rating, 0);
      expect(store.get(series)!.rating, 7);
      expect(
        () =>
            store.save(volume, rating: 9, comment: '过期编辑', expectedRevision: 1),
        throwsA(isA<ReviewConflictException>()),
      );
      expect(store.get(volume)!.rating, 0);
    });

    test(
      'observations cannot overwrite or resurrect a cleared opinion ($memory)',
      () {
        final store = createStore(memory);
        store.save(series, rating: 8, comment: '本地短评', expectedRevision: 0);
        store.linkSource(series, source);
        store.recordSourceSnapshot(
          series,
          ReviewSourceSnapshot(
            source: source,
            sourceRevision: 'a',
            acquiredAt: time,
            rating: 9,
            comment: '平台短评',
          ),
        );
        expect(store.get(series)!.comment, '本地短评');
        final adopted = store.adoptSource(
          series,
          source,
          expectedRevision: 1,
          expectedSourceRevision: 'a',
        );
        expect(adopted.rating, 9);
        expect(adopted.adoptedFrom, source);
        final cleared = store.clear(series, expectedRevision: 2);
        expect(cleared.deleted, isTrue);
        store.recordSourceSnapshot(
          series,
          ReviewSourceSnapshot(
            source: source,
            sourceRevision: 'b',
            acquiredAt: time.add(const Duration(minutes: 1)),
            rating: 10,
            comment: '来源后续修改',
          ),
        );
        expect(store.get(series)!.deleted, isTrue);
        expect(store.get(series)!.revision, 3);
        expect(
          () => store.adoptSource(
            series,
            source,
            expectedRevision: 2,
            expectedSourceRevision: 'b',
          ),
          throwsA(isA<ReviewConflictException>()),
        );
        expect(
          () => store.adoptSource(
            series,
            source,
            expectedRevision: 3,
            expectedSourceRevision: 'a',
          ),
          throwsA(isA<ReviewConflictException>()),
        );
        expect(store.get(series)!.deleted, isTrue);
      },
    );
  }

  test(
    'source binding prevents cross-volume and cross-account substitution',
    () {
      final store = createStore(false);
      final otherAccount = ReviewSourceIdentity(
        provider: ReviewSourceProvider.bangumi,
        accountScope: '9999',
        entityType: 'subject',
        entityId: source.entityId,
      );
      final otherSubject = ReviewSourceIdentity(
        provider: ReviewSourceProvider.bangumi,
        accountScope: source.accountScope,
        entityType: 'subject',
        entityId: '8888',
      );
      store.linkSource(series, source);
      expect(
        () => store.linkSource(volume, source),
        throwsA(isA<ReviewConflictException>()),
      );
      expect(
        () => store.linkSource(series, otherSubject),
        throwsA(isA<ReviewConflictException>()),
      );
      expect(
        () => store.recordSourceSnapshot(
          series,
          ReviewSourceSnapshot(
            source: otherAccount,
            sourceRevision: 'a',
            acquiredAt: time,
            rating: 9,
          ),
        ),
        throwsA(isA<ReviewConflictException>()),
      );
      store.linkSource(volume, otherAccount);
      store.recordSourceSnapshot(
        volume,
        ReviewSourceSnapshot(
          source: otherAccount,
          sourceRevision: 'a',
          acquiredAt: time,
          rating: 6,
        ),
      );
      expect(store.sourceSnapshot(series, otherAccount), isNull);
      expect(store.sourceSnapshot(volume, otherAccount)!.rating, 6);
      store.unlinkSource(series, source);
      store.linkSource(series, otherSubject);
      expect(store.linkedSources(series), [otherSubject]);
    },
  );

  test(
    'partial snapshots preserve missing fields and explicit empties survive export',
    () {
      final store = createStore(false);
      store.save(series, rating: 8.75, comment: '保留短评', expectedRevision: 0);
      store.linkSource(series, source);
      store.recordSourceSnapshot(
        series,
        ReviewSourceSnapshot(
          source: source,
          sourceRevision: 'empty-rating',
          acquiredAt: time,
          rating: null,
          hasComment: false,
        ),
      );
      final adopted = store.adoptSource(
        series,
        source,
        expectedRevision: 1,
        expectedSourceRevision: 'empty-rating',
      );
      expect(adopted.rating, isNull);
      expect(adopted.comment, '保留短评');
      final bundle = jsonDecode(
        jsonEncode(store.exportReview(series, libraryId: 'library-a')),
      );
      expect(bundle['protocol'], 'manjian-personal-review/v1');
      expect(bundle['libraryId'], 'library-a');
      expect(bundle['review'].containsKey('rating'), isTrue);
      expect(bundle['review']['rating'], isNull);
      expect(bundle['review']['revision'], 2);
      expect(bundle['sources'][0]['identity']['accountScope'], '1234');
      expect(bundle['mediaCoreCollection']['personal']['comment'], '保留短评');
      expect(
        bundle['mediaCoreCollection']['personal'].containsKey('rating'),
        isFalse,
      );
      expect(
        bundle['mediaCoreCollection']['extensions']['manjian']['ratingExplicitlyEmpty'],
        isTrue,
      );
      store.clear(series, expectedRevision: 2);
      final deleted = store.exportReview(series, libraryId: 'library-a');
      expect((deleted['review'] as Map)['deletedAt'], isNotNull);
      expect(deleted.containsKey('mediaCoreCollection'), isFalse);
    },
  );

  test(
    'restart retains opinions, source identity and deliberate deletion',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'personal-reviews-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/reviews.sqlite';
      var db = sqlite3.open(path);
      migrateComicNotesDatabase(db);
      var store = PersonalReviewStore(db, now: () => time);
      try {
        store.save(volume, rating: 7.125, comment: '单本评价', expectedRevision: 0);
        store.save(series, rating: 6, comment: '系列评价', expectedRevision: 0);
        store.linkSource(series, source);
        store.recordSourceSnapshot(
          series,
          ReviewSourceSnapshot(
            source: source,
            sourceRevision: 'v1',
            acquiredAt: time,
            rating: 9,
            comment: '只保存来源副本',
          ),
        );
        store.clear(series, expectedRevision: 1);
      } finally {
        store.dispose();
        db.dispose();
      }
      db = sqlite3.open(path);
      store = PersonalReviewStore(db);
      try {
        migrateComicNotesDatabase(db);
        expect(store.get(volume)!.rating, 7.125);
        expect(store.get(series)!.deleted, isTrue);
        expect(store.sourceSnapshot(series, source)!.comment, '只保存来源副本');
        store.unlinkSource(series, source);
        expect(store.get(series)!.deleted, isTrue);
        expect(store.sourceSnapshot(series, source), isNull);
      } finally {
        store.dispose();
        db.dispose();
      }
    },
  );

  test('invalid scores and unobserved source fields are rejected', () {
    final store = createStore(true);
    for (final score in [-1.0, 10.01, double.nan, double.infinity]) {
      expect(
        () =>
            store.save(volume, rating: score, comment: '', expectedRevision: 0),
        throwsFormatException,
      );
    }
    store.linkSource(series, source);
    store.recordSourceSnapshot(
      series,
      ReviewSourceSnapshot(
        source: source,
        sourceRevision: 'unknown',
        acquiredAt: time,
        hasRating: false,
        hasComment: false,
      ),
    );
    expect(
      () => store.adoptSource(
        series,
        source,
        expectedRevision: 0,
        expectedSourceRevision: 'unknown',
      ),
      throwsFormatException,
    );
    expect(store.get(series), isNull);
  });

  testWidgets('writes decimal rating and short review and can clear them', (
    tester,
  ) async {
    final store = createStore(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersonalReviewCard(store: store, target: volume, title: '第一卷'),
        ),
      ),
    );
    await tester.tap(find.text('写评价'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '11');
    await tester.tap(find.text('保存评价'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 0–10 之间的数值。'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), '8.25');
    await tester.enterText(find.byType(TextFormField).at(1), '第一卷的结尾很好。');
    await tester.tap(find.text('保存评价'));
    await tester.pumpAndSettle();
    expect(store.get(volume)!.rating, 8.25);
    expect(find.text('8.25 / 10'), findsOneWidget);
    expect(find.text('第一卷的结尾很好。'), findsOneWidget);
    await tester.tap(find.text('编辑我的评价'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除评价'));
    await tester.pumpAndSettle();
    expect(store.get(volume)!.deleted, isTrue);
    expect(find.text('写评价'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'macOS review sheet keeps invalid drafts, decimals and clearing',
    (tester) async {
      final store = createStore(true);
      const channel = MethodChannel('comicnotes/forms');
      final messenger = tester.binding.defaultBinaryMessenger;
      final requests = <Map<dynamic, dynamic>>[];
      final responses = <Map<String, Object?>?>[
        {'rating': '11', 'comment': '保留的草稿'},
        {'rating': '8.25', 'comment': '第一卷的结尾很好。'},
        {'rating': '7.5', 'comment': '含有\u0000空字符'},
        null,
        {'_secondary': true},
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'show');
        requests.add(call.arguments as Map);
        return responses.removeAt(0);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PersonalReviewCard(
              store: store,
              target: volume,
              title: '第一卷',
            ),
          ),
        ),
      );

      await tester.tap(find.text('写评价'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.first['title'], '评价《第一卷》');
      expect(requests.first['submit'], '保存评价');
      expect(requests.last['message'], '请输入 0–10 之间的数值。');
      final fields = requests.last['fields'] as List;
      expect(fields.first['value'], '11');
      expect(fields.last['value'], '保留的草稿');
      expect(fields.last['maxLength'], 10000);
      expect(fields.last['multiline'], isTrue);
      expect(store.get(volume)?.rating, 8.25);
      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(find.text('编辑我的评价'));
      await tester.pumpAndSettle();
      expect(requests.last['message'], '短评最多 10000 字，不能包含空字符。');
      expect(store.get(volume)?.comment, '第一卷的结尾很好。');

      await tester.tap(find.text('编辑我的评价'));
      await tester.pumpAndSettle();
      expect(requests.last['secondaryAction'], '清除评价');
      expect((requests.last['fields'] as List).first['value'], '8.25');
      expect(store.get(volume)?.deleted, isTrue);
      expect(responses, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'source fetch needs explicit adoption and stale drafts are preserved',
    (tester) async {
      final store = createStore(true);
      store.save(series, rating: 7, comment: '本地保留', expectedRevision: 0);
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PersonalReviewCard(
                store: store,
                target: series,
                title: '作品',
                compact: true,
                loadBangumi: () async {
                  reads++;
                  return ReviewSourceSnapshot(
                    source: source,
                    sourceRevision: 'v1',
                    acquiredAt: time,
                    rating: 9,
                    comment: '平台短评',
                  );
                },
              ),
            ),
          ),
        ),
      );
      expect(find.text('读取 Bangumi 我的评价'), findsNothing);
      await tester.tap(find.byTooltip('来源评价'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('读取 Bangumi 我的评价'));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(store.get(series)!.comment, '本地保留');
      expect(find.textContaining('平台短评'), findsOneWidget);
      await tester.tap(find.text('采纳为我的评价'));
      await tester.pumpAndSettle();
      expect(store.get(series)!.comment, '本地保留');
      await tester.tap(find.text('确认采纳'));
      await tester.pumpAndSettle();
      expect(store.get(series)!.comment, '平台短评');
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑我的评价').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(1), '尚未保存的草稿');
      store.save(series, rating: 8, comment: '另一处已保存', expectedRevision: 2);
      await tester.tap(find.text('保存评价'));
      await tester.pumpAndSettle();
      expect(find.text('评价已在别处修改，请重新打开后再保存。'), findsOneWidget);
      expect(find.text('尚未保存的草稿'), findsOneWidget);
      expect(store.get(series)!.comment, '另一处已保存');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unlink invalidates an in-flight refresh and keeps the local review',
    (tester) async {
      final store = createStore(true);
      store.save(series, rating: 8, comment: '保留我的评价', expectedRevision: 0);
      store.linkSource(series, source);
      store.recordSourceSnapshot(
        series,
        ReviewSourceSnapshot(
          source: source,
          sourceRevision: 'before-refresh',
          acquiredAt: time,
          rating: 7,
          comment: '旧的来源副本',
        ),
      );
      final pending = Completer<ReviewSourceSnapshot?>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PersonalReviewCard(
                store: store,
                target: series,
                title: '作品',
                loadBangumi: () => pending.future,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('读取 Bangumi 我的评价'));
      await tester.pump();
      expect(find.text('读取中…'), findsOneWidget);
      await tester.tap(find.byTooltip('解除评价来源关联'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('解除关联'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.linkedSources(series), isEmpty);
      pending.complete(
        ReviewSourceSnapshot(
          source: source,
          sourceRevision: 'late-response',
          acquiredAt: time.add(const Duration(minutes: 1)),
          rating: 9,
          comment: '过期请求返回的副本',
        ),
      );
      await tester.pumpAndSettle();
      expect(store.linkedSources(series), isEmpty);
      expect(store.sourceSnapshot(series, source), isNull);
      expect(store.get(series)!.rating, 8);
      expect(store.get(series)!.comment, '保留我的评价');
      expect(find.text('读取中…'), findsNothing);
      expect(find.textContaining('过期请求返回的副本'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('narrow editor keeps save reachable above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final store = createStore(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PersonalReviewCard(
              store: store,
              target: series,
              title: '系列',
              compact: true,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('写评价'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '只写短评。');
    await tester.ensureVisible(find.text('保存评价'));
    await tester.tap(find.text('保存评价'));
    await tester.pumpAndSettle();
    expect(store.get(series)!.rating, isNull);
    expect(store.get(series)!.comment, '只写短评。');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
