import 'dart:io';

import 'package:comicnotes/features/offline/offline_actions.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart' show OfflineFixture;

void main() {
  late OfflineFixture fixture;
  setUp(() async {
    fixture = OfflineFixture();
    await fixture.init();
  });
  tearDown(() async {
    await fixture.close();
  });

  testWidgets(
    'cancel leaves the owned download and library data intact',
    (tester) async {
      final operation = (await tester.runAsync(fixture.download))!;
      final before = fixture.identity();
      final file = File('${fixture.files.root}/${operation.target}');
      fixture.registry.unregister(fixture.remote.id);
      final requests = <Map<String, dynamic>>[];
      final context = await _mount(tester, accepted: false, requests: requests);

      final removed = await tester.runAsync(
        () => removeDownloadedCopy(
          context,
          fixture.coordinator,
          fixture.entry.document.id,
        ),
      );

      expect(removed, isFalse);
      expect(file.readAsBytesSync(), fixture.remote.bytes);
      expect(
        fixture.store.latest(fixture.entry.document.id)!.phase,
        OfflinePhase.completed,
      );
      expect(fixture.identity(), before);
      expect(requests.single['title'], '移除下载？');
      final actions = (requests.single['actions'] as List).cast<Map>();
      expect(actions.first['cancel'], isTrue);
      expect(actions.last['label'], '仅移除下载');
      expect(actions.last['destructive'], isTrue);
      expect(requests.single['message'], contains('保留漫画条目、阅读进度和笔记'));
      expect(requests.single['message'], contains('最后一个可用副本'));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'confirm removes only the owned download and persists deletion',
    (tester) async {
      final operation = (await tester.runAsync(fixture.download))!;
      final download = File('${fixture.files.root}/${operation.target}');
      final original = File('${fixture.dir.path}/original.cbz');
      final imported = File('${fixture.dir.path}/documents/imported.cbz');
      await tester.runAsync(() async {
        await imported.parent.create(recursive: true);
        await original.writeAsBytes(fixture.remote.bytes);
        await imported.writeAsBytes(fixture.remote.bytes);
      });
      for (final record in [
        ('external-original', original.path, DocumentReplicaKind.local),
        ('app-import', imported.path, DocumentReplicaKind.managedLocal),
      ]) {
        fixture.documents.saveReplica(
          DocumentReplica(
            id: DocumentReplicaId(record.$1),
            documentId: fixture.entry.document.id,
            sourceId: const SourceId('local'),
            locator: SourceLocator(record.$2),
            kind: record.$3,
          ),
        );
      }
      final before = fixture.identity();
      final remoteOpens = fixture.remote.opens;
      final survivingIds = fixture.documents
          .replicasForDocument(fixture.entry.document.id)
          .where((replica) => replica.id != operation.replicaId)
          .map((replica) => replica.id)
          .toSet();
      final context = await _mount(tester);

      expect(
        await tester.runAsync(
          () => removeDownloadedCopy(
            context,
            fixture.coordinator,
            fixture.entry.document.id,
          ),
        ),
        isTrue,
      );

      expect(download.existsSync(), isFalse);
      expect(original.readAsBytesSync(), fixture.remote.bytes);
      expect(imported.readAsBytesSync(), fixture.remote.bytes);
      expect(fixture.remote.opens, remoteOpens);
      fixture.db.dispose();
      fixture.openDb();
      expect(
        fixture.store.latest(fixture.entry.document.id)!.phase,
        OfflinePhase.deleted,
      );
      expect(fixture.identity(), before);
      expect(
        fixture.documents
            .replicasForDocument(fixture.entry.document.id)
            .map((replica) => replica.id)
            .toSet(),
        survivingIds,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'an active reader lease rejects removal without deleting data',
    (tester) async {
      final operation = (await tester.runAsync(fixture.download))!;
      final file = File('${fixture.files.root}/${operation.target}');
      final before = fixture.identity();
      final document = (await tester.runAsync(fixture.open))!;
      final context = await _mount(tester);
      try {
        await tester.runAsync(
          () => expectLater(
            removeDownloadedCopy(
              context,
              fixture.coordinator,
              fixture.entry.document.id,
            ),
            throwsA(
              isA<OfflineException>().having(
                (error) => error.code,
                'code',
                'inUse',
              ),
            ),
          ),
        );
        expect(file.existsSync(), isTrue);
        expect(
          fixture.store.latest(fixture.entry.document.id)!.phase,
          OfflinePhase.completed,
        );
        expect(fixture.identity(), before);
      } finally {
        await tester.runAsync(() async => await document.close());
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'file deletion failure propagates and is not reported as success',
    (tester) async {
      final operation = (await tester.runAsync(fixture.download))!;
      final file = File('${fixture.files.root}/${operation.target}');
      final before = fixture.identity();
      fixture.files.fault = 'deleteFinal';
      final context = await _mount(tester);

      await tester.runAsync(
        () => expectLater(
          removeDownloadedCopy(
            context,
            fixture.coordinator,
            fixture.entry.document.id,
          ),
          throwsA(isA<FileSystemException>()),
        ),
      );

      expect(file.existsSync(), isTrue);
      final status = fixture.store.latest(fixture.entry.document.id)!;
      expect(status.phase, OfflinePhase.deleting);
      expect(status.ownsFinal, isTrue);
      expect(fixture.identity(), before);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<BuildContext> _mount(
  WidgetTester tester, {
  bool accepted = true,
  List<Map<String, dynamic>>? requests,
}) async {
  const channel = MethodChannel('comicnotes/forms');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    expect(call.method, 'alert');
    requests?.add(Map<String, dynamic>.from(call.arguments as Map));
    return accepted ? 1 : 0;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (value) {
          context = value;
          return const Scaffold(body: Text('Download removal'));
        },
      ),
    ),
  );
  return context;
}
