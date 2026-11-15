import 'package:comicnotes/features/library/library_card_hover.dart';
import 'package:comicnotes/features/library/volume_card_actions.dart';
import 'package:comicnotes/features/notes/note_image_clipboard.dart';
import 'package:comicnotes/features/settings/file_associations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const iPad = TargetPlatformVariant({TargetPlatform.iOS});

  testWidgets(
    'iPad reveals library actions and cover-only titles without hovering',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                LibraryCardHover(
                  builder: (_, visible) => Text(visible ? '操作可见' : '操作隐藏'),
                ),
                const SizedBox(
                  width: 180,
                  child: CNPosterCard(title: '触控标题', revealTitleOnCover: true),
                ),
                VolumeCardActions(
                  details: IconButton(
                    key: const ValueKey('volume-info'),
                    onPressed: () {},
                    icon: const Icon(Icons.info),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('操作可见'), findsOneWidget);
      expect(find.text('触控标题'), findsOneWidget);
      final actions = tester.widget<Flex>(
        find.byKey(const ValueKey('volume-card-actions')),
      );
      expect((actions.children.single as SizedBox).width, 44);
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );

  testWidgets(
    'iPad file help never calls the Mac default-association channel',
    (tester) async {
      var nativeCalls = 0;
      const channel = MethodChannel('comicnotes/file-access');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        _,
      ) async {
        nativeCalls++;
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showFileAssociations(context),
                child: const Text('文件打开方式'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('文件打开方式'));
      await tester.pumpAndSettle();
      expect(find.text('在 iPad 上打开漫画'), findsOneWidget);
      expect(find.text('设为默认'), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(nativeCalls, 0);
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );

  testWidgets(
    'iPad clipboard sends image bytes, never paths or read requests',
    (tester) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('comicnotes/image-clipboard');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(NoteImageClipboard.supported, isTrue);
      const clipboard = NoteImageClipboard();
      await expectLater(clipboard.copy(Uint8List(0)), throwsArgumentError);
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      await clipboard.copy(bytes);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'writeImage');
      expect((calls.single.arguments as Map)['png'], bytes);
      // PNG decoding/dimension validation belongs to the native host and is not
      // claimed by this mocked channel test.
    },
    variant: iPad,
  );
}
