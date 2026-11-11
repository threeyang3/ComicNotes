import 'dart:io';

import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes/features/companions/companion_storage.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late File comic;
  late CompanionTarget target;
  const storage = DefaultCompanionStorage();
  CancellationToken token() => CancellationController().token;
  ManjianCompanion snapshot(
    String name, [
    Iterable<String> parents = const [],
  ]) => ManjianCompanion.create(
    identity: CompanionIdentity(
      format: 'cbz',
      fingerprint: 'a' * 64,
      pageCount: 1,
      pageMapDigest: 'b' * 64,
      fileSha256: 'c' * 64,
    ),
    documentHint: 'book',
    content: EditorialContent(metadata: {EditorialField.writer: name}),
    parents: parents,
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-companion-test-');
    comic = await File('${root.path}/第1卷.cbz').writeAsBytes([1, 2, 3, 4]);
    target = CompanionTarget(
      source: const LocalStorageSource(),
      locator: SourceLocator(comic.path),
      label: '临时测试漫画',
    );
    addTearDown(() => root.delete(recursive: true));
  });

  test(
    'first write and immutable update leave the comic and old snapshot intact',
    () async {
      final location = await storage.locate(target, token());
      final first = snapshot('作者');
      await storage.create(
        location,
        '${location.name}$companionSuffix',
        first.encode(),
        token(),
      );
      final second = snapshot('新作者', [first.revision]);
      await storage.create(
        location,
        companionRevisionName(location.name, second.revision),
        second.encode(),
        token(),
      );
      expect(await comic.readAsBytes(), [1, 2, 3, 4]);
      expect(
        await File('${comic.path}$companionSuffix').readAsString(),
        first.encode(),
      );
      final bundle = await storage.read(location, token());
      expect(bundle.records, hasLength(2));
      expect(bundle.heads.single.revision, second.revision);
    },
    skip: Platform.isWindows,
  );

  test(
    'retry of identical output is idempotent; different existing JSON is never overwritten',
    () async {
      final location = await storage.locate(target, token());
      final first = snapshot('作者');
      final name = '${location.name}$companionSuffix';
      await storage.create(location, name, first.encode(), token());
      await storage.create(location, name, first.encode(), token());
      await expectLater(
        storage.create(location, name, snapshot('冲突').encode(), token()),
        throwsStateError,
      );
      expect(
        await File('${comic.path}$companionSuffix').readAsString(),
        first.encode(),
      );
    },
    skip: Platform.isWindows,
  );

  test('symlink companion cannot redirect a write', () async {
    final victim = await File(
      '${root.path}/unrelated.txt',
    ).writeAsString('keep');
    await Link('${comic.path}$companionSuffix').create(victim.path);
    final location = await storage.locate(target, token());
    await expectLater(
      storage.create(
        location,
        '${location.name}$companionSuffix',
        snapshot('作者').encode(),
        token(),
      ),
      throwsStateError,
    );
    expect(await victim.readAsString(), 'keep');
  }, skip: Platform.isWindows);

  test(
    'partial staging names and other extensions are not companion revisions',
    () async {
      await File('${comic.path}.manjian.json.partial').writeAsString('{');
      await File('${root.path}/第1卷.epub.manjian.json').writeAsString('{');
      final location = await storage.locate(target, token());
      expect((await storage.read(location, token())).records, isEmpty);
    },
  );

  test(
    'corrupt or future sidecars block publication instead of disappearing',
    () async {
      await File('${comic.path}$companionSuffix').writeAsString('{');
      final location = await storage.locate(target, token());
      await expectLater(storage.read(location, token()), throwsFormatException);
      expect(await File('${comic.path}$companionSuffix').readAsString(), '{');
    },
  );
}
