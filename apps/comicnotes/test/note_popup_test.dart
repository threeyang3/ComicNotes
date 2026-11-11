import 'package:comicnotes/features/notes/note_controls.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'native popup spans the field and applies its selected identity',
    (tester) async {
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      const channel = MethodChannel('comicnotes/native-glass/490');
      final updates = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'update') updates.add(call.arguments as Map);
        return null;
      });
      addTearDown(() {
        CNNativeGlass.available = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      var selected = 'all';
      var options = const {'all': '全部类型', 'region': '区域摘录'};
      late StateSetter refreshPopup;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 210,
                child: StatefulBuilder(
                  builder: (context, refresh) {
                    refreshPopup = refresh;
                    return NotePopup<String>(
                      label: '内容类型',
                      value: selected,
                      options: options,
                      onSelected: (value) => refresh(() => selected = value),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      final item =
          ((view.creationParams as Map)['items'] as List).single as Map;
      expect(item['presentation'], 'popup');
      expect(tester.getSize(find.byType(AppKitView)).width, 210);
      expect(tester.getSize(find.byType(AppKitView)).height, 34);
      view.onPlatformViewCreated!(490);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('menuOpened', {'id': 'popup'}),
        ),
        (_) {},
      );
      expect(CNModalActivity.active.value, isTrue);
      refreshPopup(() {
        options = const {'region': '区域摘录', 'all': '全部类型'};
      });
      await tester.pump();
      expect(updates, isEmpty);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('action', {'id': '1'}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(selected, 'region');
      expect(CNModalActivity.active.value, isTrue);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('menuClosed', {'id': 'popup', 'selected': true}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(CNModalActivity.active.value, isFalse);
      final nativeOptions =
          ((updates.last['items'] as List).single as Map)['options'] as List;
      expect((nativeOptions[0] as Map)['checked'], isTrue);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('action', {'id': '99'}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(selected, 'region');
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('menuOpened', {'id': 'popup'}),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('menuClosed', {'id': 'popup'}),
        ),
        (_) {},
      );
      expect(CNModalActivity.active.value, isFalse);
      expect(selected, 'region');
      Future<void> send(String method, Map<String, Object?> args) =>
          messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, args),
            ),
            (_) {},
          );
      await send('menuOpened', {'id': 'popup', 'session': 1});
      await send('menuOpened', {'id': 'popup', 'session': 2});
      await send('menuClosed', {'id': 'popup', 'session': 1});
      final activeAfterOldClose = CNModalActivity.active.value;
      await send('action', {'id': '1', 'menuId': 'popup', 'session': 1});
      final afterOldAction = selected;
      await send('action', {'id': '1', 'menuId': 'popup', 'session': 2});
      await send('menuClosed', {'id': 'popup', 'session': 2, 'selected': true});
      await tester.pump();
      expect(activeAfterOldClose, isTrue);
      expect(afterOldAction, 'region');
      expect(selected, 'all');
      expect(CNModalActivity.active.value, isFalse);

      // Closing a detail/filter surface while a native popup is tracking
      // must release modal activity even if AppKit's close arrives later.
      await send('menuOpened', {'id': 'popup', 'session': 3});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(CNModalActivity.active.value, isFalse);
    },
  );
}
