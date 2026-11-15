import 'dart:async';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'live updates preserve the open session; close and failure release it',
    () async {
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final visible = Completer<void>();
      final closed = Completer<String?>();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'show') {
          visible.complete();
          return closed.future;
        }
        if (call.method == 'close')
          closed.complete(call.arguments['result'] as String?);
        if (call.method == 'directory') return '/selected';
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final actions = <String>[];
      final panel = CNNativePanel(
        title: 'Panel',
        items: [],
        onAction: (id, value) async {
          actions.add('$id=$value');
        },
      );
      final result = panel.show();
      await visible.future;
      await panel.update([
        {'label': 'Updated'},
      ]);
      expect(calls.where((c) => c.method == 'show').length, 1);
      expect(calls.first.arguments, isNot(contains('glassBackground')));
      expect(calls.first.arguments, isNot(contains('dismissOnOutsideClick')));
      const codec = StandardMethodCodec();
      final dispatched = Completer<void>();
      // Inject a real platform-to-Dart method call, as the AppKit target does.
      // ignore: deprecated_member_use
      messenger.handlePlatformMessage(
        'comicnotes/panel',
        codec.encodeMethodCall(
          const MethodCall('action', {'id': 'brightness', 'value': .6}),
        ),
        (_) => dispatched.complete(),
      );
      await dispatched.future;
      expect(actions, ['brightness=0.6']);
      expect(await panel.directory('Select'), '/selected');
      await panel.close('read');
      expect(await result, 'read');
      final count = calls.length;
      await panel.update([]);
      expect(calls.length, count);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'failed'),
      );
      await expectLater(panel.show(), throwsA(isA<PlatformException>()));
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await panel.show(), isNull);
    },
  );

  test(
    'outside dismissal is opt-in and releases modal activity on close',
    () async {
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'show');
        expect(call.arguments['dismissOnOutsideClick'], isTrue);
        expect(CNModalActivity.active.value, isTrue);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final panel = CNNativePanel(
        title: '导航',
        items: [],
        onAction: (_, _) async {},
        dismissOnOutsideClick: true,
      );
      expect(await panel.show(), isNull);
      expect(CNModalActivity.active.value, isFalse);
    },
  );
}
