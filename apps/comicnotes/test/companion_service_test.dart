import 'dart:convert';

import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

import 'companion_fixture.dart';
import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CompanionFixture f;
  CancellationToken token() => CancellationController().token;
  setUp(() async {
    f = await CompanionFixture.create();
    addTearDown(f.close);
  });

  test(
    'companion target offers the original file of a managed volume',
    () async {
      final original = await f.file.copy('${f.root.path}/从此导入.cbz');
      final entry = f.fixture.catalog.browseDocument(editorialBook)!;
      f.fixture.catalog.add(
        LibraryEntry(
          series: entry.series,
          publication: entry.publication,
          document: entry.document,
          originLocations: [
            original.path,
            'relative.cbz',
            '/__manjian_android_saf__/picked/temporary.cbz',
          ],
        ),
      );

      final targets = f.env.targets(f.session);
      expect(
        targets
            .where((target) => target.origin)
            .map((target) => target.locator.value),
        [original.path],
      );
      expect(
        targets.map((target) => target.locator.value),
        contains(f.file.path),
      );
    },
  );

  Future<void> saveEditorial() async {
    f.session.setField(EditorialField.japaneseIsbn, '9780306406157');
    f.session.replaceChapters([
      EditorialChapter.manual(
        title: '第二话',
        pageIndex: 1,
        pageId: f.session.document.pageAt(1).id.value,
        resource: f.session.document.pageAt(1).sourceName,
      ),
    ]);
    await f.session.save();
  }

  test(
    'external remote copy links to the same ID, page map, notes and progress',
    () async {
      await saveEditorial();
      final pages = f.fixture.catalog.pagesForDocument(editorialBook);
      final now = DateTime.now().toUtc();
      final notes = SqliteAnnotationStore(f.fixture.database);
      notes.saveFromSync(
        AnnotationSyncState(
          Annotation(
            id: const AnnotationId('private-note'),
            documentId: editorialBook,
            pageId: pages.last.id,
            pageIndex: 1,
            kind: AnnotationKind.bookmark,
            body: 'my private note',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        expected: null,
        expectedConflict: null,
      );
      f.fixture.catalog.updateProgress(
        DocumentProgress(
          documentId: editorialBook,
          pageId: pages.last.id,
          pageIndex: 1,
          updatedAt: now,
        ),
      );
      final noteBefore = jsonEncode(
        notes.noteForSync(const AnnotationId('private-note'))!.toJson(),
      );
      final revision = f.session.state.revision;
      await f.env.link(f.session, f.remoteTarget, token());
      expect(f.fixture.catalog.entries, hasLength(1));
      expect(f.env.documents.replicasForDocument(editorialBook), hasLength(2));
      expect(
        f.fixture.catalog.findRemote(f.remote.id, f.remoteLocator)!.document.id,
        editorialBook,
      );
      expect(
        f.fixture.catalog.pagesForDocument(editorialBook).map((p) => p.id),
        pages.map((p) => p.id),
      );
      expect(
        f.fixture.catalog.editorialState(editorialBook).revision,
        revision,
      );
      expect(
        jsonEncode(
          notes.noteForSync(const AnnotationId('private-note'))!.toJson(),
        ),
        noteBefore,
      );
      expect(
        f.fixture.database
            .select('SELECT page_index FROM reading_progress')
            .single['page_index'],
        1,
      );

      await f.env.publish(f.session, f.remoteTarget, token());
      final payloads = f.storage.files[f.remoteTarget.key]!.values;
      expect(payloads.single, isNot(contains('my private note')));
      await f.session.document.close();
      await f.file.delete();
      final remoteRead = await f.env.read(f.session, f.remoteTarget, token());
      expect(
        remoteRead.bundle.heads.single.content.chapters.single.title,
        '第二话',
      );
      expect(
        f.fixture.catalog.editorialState(editorialBook).revision,
        revision,
      );
      final reader = await OpenDocumentUseCase(
        documents: f.env.documents,
        replicas: f.env.documents,
        pageMaps: f.fixture.catalog,
        sources: f.env.registry,
      ).execute(editorialBook, includeSidecar: false);
      try {
        expect(reader.id, editorialBook);
        expect(reader.pageAt(1).id, pages.last.id);
        expect(await reader.readPage(1), [5, 6, 7, 8]);
      } finally {
        await reader.close();
      }
    },
  );

  test('same name with different archive content is not a replica', () async {
    f.remote.addFile(f.remoteLocator, [1, 2, 3, 4, 5]);
    await expectLater(
      f.env.link(f.session, f.remoteTarget, token()),
      throwsA(anything),
    );
    expect(f.env.documents.replicasForDocument(editorialBook), hasLength(1));
  });

  test(
    'lost upload response resumes by reading existing exact revision',
    () async {
      await saveEditorial();
      f.storage.loseAcknowledgement = true;
      await expectLater(
        f.env.publish(f.session, f.remoteTarget, token()),
        throwsStateError,
      );
      final pending = f.env.journal.latest(editorialBook, f.remoteTarget)!;
      expect(pending.state, 'failed');
      expect(f.storage.creates, 1);
      await f.env.retry(f.session, f.remoteTarget, pending, token());
      expect(f.storage.creates, 1);
      expect(
        f.env.journal.latest(editorialBook, f.remoteTarget)!.state,
        'verified',
      );
    },
  );

  test(
    'concurrent publishing preserves both branches without choosing by time',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.remoteTarget, token());
      f.session.setField(EditorialField.japanesePublisher, '本机修订');
      await f.session.save();
      f.storage.beforeCreate = (location, payload) async {
        final own = ManjianCompanion.decode(payload);
        final other = ManjianCompanion.create(
          identity: own.identity,
          documentHint: own.documentHint,
          parents: own.parents,
          content: own.content.copyWith(
            metadata: {
              ...own.content.metadata,
              EditorialField.japanesePublisher: '另一设备',
            },
          ),
        );
        f.storage.files[location.target.key]![companionRevisionName(
          location.name,
          other.revision,
        )] = other
            .encode();
        f.storage.beforeCreate = null;
      };
      await f.env.publish(f.session, f.remoteTarget, token());
      final result = await f.env.read(f.session, f.remoteTarget, token());
      expect(result.bundle.heads, hasLength(2));
      expect(
        f.env.journal.latest(editorialBook, f.remoteTarget)!.state,
        'conflict',
      );
      await expectLater(
        f.env.publish(f.session, f.remoteTarget, token()),
        throwsStateError,
      );
      await f.env.publish(
        f.session,
        f.remoteTarget,
        token(),
        resolutionHeads: result.bundle.headIds,
      );
      expect(
        (await f.env.read(f.session, f.remoteTarget, token())).bundle.heads,
        hasLength(1),
      );
      expect(f.storage.files[f.remoteTarget.key]!.length, 4);
    },
  );

  test(
    'dirty editor cannot publish and a stale retry cannot overwrite new edits',
    () async {
      f.session.setField(EditorialField.publisher, '草稿');
      await expectLater(
        f.env.publish(f.session, f.localTarget, token()),
        throwsStateError,
      );
      expect(f.storage.creates, 0);
      await f.session.save();
      f.storage.loseAcknowledgement = true;
      await expectLater(
        f.env.publish(f.session, f.localTarget, token()),
        throwsStateError,
      );
      final old = f.env.journal.latest(editorialBook, f.localTarget)!;
      f.session.setField(EditorialField.publisher, '新版本');
      await f.session.save();
      await expectLater(
        f.env.retry(f.session, f.localTarget, old, token()),
        throwsStateError,
      );
      expect(f.storage.creates, 1);
    },
  );

  test(
    'sidecar adoption is a single undoable draft and respects selected fields',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.localTarget, token());
      final payload = f.storage.files[f.localTarget.key]!.values.single;
      f.session.setField(EditorialField.japaneseIsbn, null);
      await f.session.save();
      final read = await f.env.readDetached(f.session, payload, token());
      final revision = f.session.state.revision;
      await f.env.adopt(
        f.session,
        read,
        read.bundle.heads.single,
        {EditorialField.japaneseIsbn},
        false,
        token(),
      );
      expect(
        f.session.displayedFields[EditorialField.japaneseIsbn],
        '9780306406157',
      );
      expect(
        f.fixture.catalog.editorialState(editorialBook).revision,
        revision,
      );
      f.session.history.undo();
      expect(f.session.displayedFields[EditorialField.japaneseIsbn], isNull);
    },
  );

  test(
    'changed review or cancelled operation makes no content writes',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.localTarget, token());
      final read = await f.env.read(f.session, f.localTarget, token());
      f.session.setField(EditorialField.writer, '审核期间手改');
      await expectLater(
        f.env.adopt(
          f.session,
          read,
          read.bundle.heads.single,
          {EditorialField.japaneseIsbn},
          true,
          token(),
        ),
        throwsStateError,
      );
      final cancellation = CancellationController()..cancel();
      await expectLater(
        f.env.link(f.session, f.remoteTarget, cancellation.token),
        throwsA(anything),
      );
      expect(f.env.documents.replicasForDocument(editorialBook), hasLength(1));
    },
  );

  test(
    'stored proof can link a new remote location after the local file disappears',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.localTarget, token());
      expect(
        f.fixture.database.select(
          'SELECT * FROM document_companion_identities',
        ),
        hasLength(1),
      );
      await f.session.document.close();
      await f.file.delete();
      await f.env.link(f.session, f.remoteTarget, token());
      expect(
        f.fixture.catalog.findRemote(f.remote.id, f.remoteLocator)!.document.id,
        editorialBook,
      );
      expect(f.fixture.catalog.entries, hasLength(1));
    },
  );

  test(
    'a changed saved revision during publication is not reported as up to date',
    () async {
      await saveEditorial();
      f.storage.beforeCreate = (_, _) async {
        f.session.setField(
          EditorialField.publisher,
          'new save while publishing',
        );
        await f.session.save();
      };
      await expectLater(
        f.env.publish(f.session, f.remoteTarget, token()),
        throwsStateError,
      );
      expect(f.storage.files[f.remoteTarget.key], hasLength(1));
      expect(
        f.env.journal.latest(editorialBook, f.remoteTarget)!.state,
        'failed',
      );
      expect(
        f.session.displayedFields[EditorialField.publisher],
        'new save while publishing',
      );
    },
  );

  test(
    'source replacement cancels a pending write before the upload boundary',
    () async {
      await saveEditorial();
      f.storage.beforeCreate = (_, _) async {
        f.env.registry.unregister(f.remote.id);
      };
      await expectLater(
        f.env.publish(f.session, f.remoteTarget, token()),
        throwsA(anything),
      );
      expect(f.storage.creates, 0);
      expect(
        f.env.journal.latest(editorialBook, f.remoteTarget)!.state,
        'failed',
      );
    },
  );

  test(
    'the revision limit blocks a new file before making the set unreadable',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.localTarget, token());
      var previous = ManjianCompanion.decode(
        f.storage.files[f.localTarget.key]!.values.single,
      );
      for (var i = 1; i < companionMaxRevisions; i++) {
        previous = ManjianCompanion.create(
          identity: previous.identity,
          documentHint: previous.documentHint,
          parents: [previous.revision],
          content: previous.content.copyWith(
            metadata: {
              ...previous.content.metadata,
              EditorialField.publisher: 'revision-$i',
            },
          ),
        );
        f.storage.files[f.localTarget.key]![companionRevisionName(
          'original.cbz',
          previous.revision,
        )] = previous
            .encode();
      }
      f.session.setField(EditorialField.publisher, 'newest');
      await f.session.save();
      final before = f.storage.creates;
      await expectLater(
        f.env.publish(f.session, f.localTarget, token()),
        throwsStateError,
      );
      expect(f.storage.creates, before);
      expect(
        f.storage.files[f.localTarget.key],
        hasLength(companionMaxRevisions),
      );
    },
  );

  test(
    'removed book makes its targets unavailable without recreating identity',
    () async {
      f.fixture.catalog.mergeLibraryDeletions([editorialBook]);
      expect(f.env.targets(f.session), isEmpty);
      await expectLater(
        f.env.link(f.session, f.remoteTarget, token()),
        throwsStateError,
      );
      expect(f.fixture.catalog.entries, isEmpty);
    },
  );

  test(
    'a newer single remote head must be reviewed, not adopted as an implicit parent',
    () async {
      await saveEditorial();
      await f.env.publish(f.session, f.localTarget, token());
      final first = ManjianCompanion.decode(
        f.storage.files[f.localTarget.key]!.values.single,
      );
      final remoteChange = ManjianCompanion.create(
        identity: first.identity,
        documentHint: first.documentHint,
        parents: [first.revision],
        content: first.content.copyWith(
          metadata: {
            ...first.content.metadata,
            EditorialField.publisher: 'remote edit',
          },
        ),
      );
      f.storage.files[f.localTarget.key]![companionRevisionName(
        'original.cbz',
        remoteChange.revision,
      )] = remoteChange
          .encode();
      f.session.setField(EditorialField.publisher, 'local edit');
      await f.session.save();
      await expectLater(
        f.env.publish(f.session, f.localTarget, token()),
        throwsStateError,
      );
      expect(f.storage.creates, 1);
      final read = await f.env.read(f.session, f.localTarget, token());
      await f.env.publish(
        f.session,
        f.localTarget,
        token(),
        resolutionHeads: read.bundle.headIds,
      );
      expect(
        (await f.env.read(
          f.session,
          f.localTarget,
          token(),
        )).bundle.heads.single.content.metadata[EditorialField.publisher],
        'local edit',
      );
    },
  );
}
