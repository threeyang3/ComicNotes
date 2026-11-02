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
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 210,
                child: StatefulBuilder(
                  builder: (context, refresh) => NotePopup<String>(
                    label: '内容类型',
                    value: selected,
                    options: const {'all': '全部类型', 'region': '区域摘录'},
                    onSelected: (value) => refresh(() => selected = value),
                  ),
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
          const MethodCall('action', {'id': '1'}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(selected, 'region');
      final options =
          ((updates.last['items'] as List).single as Map)['options'] as List;
      expect((options[1] as Map)['checked'], isTrue);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('action', {'id': '99'}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(selected, 'region');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
