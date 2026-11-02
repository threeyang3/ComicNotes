import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/notes/note_source_links.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'source links preserve encoded stable identities without library paths',
    () {
      const original = NoteSourceLink(
        documentId: DocumentId('文档 /?&'),
        annotationId: AnnotationId('笔记 #+'),
        pageId: PageId('页 =2'),
      );
      final restored = NoteSourceLink.parse(original.uri.toString());
      expect(restored.documentId, original.documentId);
      expect(restored.annotationId, original.annotationId);
      expect(restored.pageId, original.pageId);
      expect(original.uri.queryParameters.keys.toSet(), {
        'v',
        'document',
        'annotation',
        'page',
      });
    },
  );
  test(
    'malformed external links cannot request a file path or another scheme',
    () {
      for (final value in [
        'file:///etc/passwd',
        'https://note?v=1&document=d&annotation=n&page=p',
        'manjian://note?v=2&document=d&annotation=n&page=p',
        'manjian://note?v=1&document=d&document=x&annotation=n&page=p',
        'manjian://note?v=1&document=d&annotation=n&page=',
        'manjian://note?v=1&document=d&annotation=n&page=p&path=/tmp/file',
        'manjian://note?v=1&document=d&annotation=n&page=p#other',
      ]) {
        expect(() => NoteSourceLink.parse(value), throwsFormatException);
      }
    },
  );
  test(
    'receiver installs before ready and receives cold then warm URLs',
    () async {
      const channel = MethodChannel('comicnotes/source-links');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final received = <String>[];
      final nativeCalls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls.add(call.method);
        return call.method == 'ready' ? 'cold-url' : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final receiver = NoteSourceLinks(
        onOpen: (url) async => received.add(url),
      );
      await receiver.start();
      await messenger.handlePlatformMessage(
        'comicnotes/source-links',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('open', 'warm-url'),
        ),
        (_) {},
      );
      expect(received, ['cold-url', 'warm-url']);
      receiver.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(nativeCalls, ['ready', 'pause']);
    },
  );
}
