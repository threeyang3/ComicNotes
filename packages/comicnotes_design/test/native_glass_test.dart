import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('native menu retains labels, selection and disabled states', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    CNNativeGlass.available = true;
    addTearDown(() {
      CNNativeGlass.available = false;
      debugDefaultTargetPlatformOverride = null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CNGlass(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  tooltip: '排序',
                  onSelected: (value) => selected = value,
                  icon: const Icon(CupertinoIcons.sort_down),
                  itemBuilder: (_) => [
                    CNCheckedMenuItem(
                      value: 'title',
                      checked: true,
                      child: const Text('书名'),
                    ),
                    const PopupMenuItem(
                      value: 'off',
                      enabled: false,
                      child: Text('不可用'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final view = tester.widget<AppKitView>(find.byType(AppKitView));
    final params = view.creationParams! as Map;
    final options = (params['items'] as List).single['options'] as List;
    expect(options[0]['label'], '书名');
    expect(options[0]['checked'], true);
    expect(options[1]['enabled'], false);
    // Exercise the native-to-Dart action, not just menu serialization.
    view.onPlatformViewCreated!(123);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'comicnotes/native-glass/123',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('action', {'id': options[0]['id']}),
      ),
      (reply) {
        if (reply != null) const StandardMethodCodec().decodeEnvelope(reply);
      },
    );
    await tester.pump();
    expect(selected, 'title');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
