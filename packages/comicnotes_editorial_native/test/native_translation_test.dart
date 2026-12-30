import 'dart:async';

import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/translation/test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late NativeTranslation native;
  setUp(() => native = NativeTranslation(channel: channel));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Map<String, Object?> response(MethodCall call, [List<Object?>? items]) {
    final args = call.arguments as Map;
    return {
      'version': 1,
      'engine': 'apple-translation',
      'sourceLanguage': args['sourceLanguage'],
      'targetLanguage': args['targetLanguage'],
      if (args.containsKey('requestId')) 'requestId': args['requestId'],
      if (items != null) 'items': items,
    };
  }

  test(
    'construction does no work and a missing plugin is unsupported',
    () async {
      expect(native.busy, isFalse);
      final availability = await native.availability();
      expect(availability.status, NativeTranslationStatus.unsupported);
      expect(availability.available, isFalse);
      final previous = AppLocale.current;
      addTearDown(() => AppLocale.current = previous);
      AppLocale.current = AppLanguage.zh;
      final chinese = availability.message;
      AppLocale.current = AppLanguage.ja;
      expect(availability.message, isNot(chinese));
      expect(availability.message, matches(RegExp('[ぁ-んァ-ヴ]')));
    },
  );

  test('availability does not prepare supported language resources', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return {...response(call), 'status': 'supported', 'message': '请先准备语言资源。'};
    });
    final availability = await native.availability();
    expect(availability.available, isTrue);
    expect(availability.ready, isFalse);
    expect(methods, ['availability']);
    expect(native.busy, isFalse);
  });

  test(
    'availability uses status codes and follows interface language changes',
    () async {
      final previous = AppLocale.current;
      addTearDown(() => AppLocale.current = previous);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          ...response(call),
          'status': 'unsupported',
          'reason': 'system_version',
        },
      );
      final version = await native.availability();
      AppLocale.current = AppLanguage.ja;
      expect(version.message, contains('実機'));
      for (final android in [false, true]) {
        for (final status in NativeTranslationStatus.values) {
          final availability = NativeTranslationAvailability.onDevice(
            status: status,
            android: android,
          );
          final ja = availability.message;
          expect(ja, matches(RegExp('[ぁ-んァ-ヴ]')));
          AppLocale.current = AppLanguage.zh;
          expect(availability.message, isNot(ja));
          AppLocale.current = AppLanguage.ja;
        }
      }
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          ...response(call),
          'status': 'installed',
          'message': 'Do not display this',
        },
      );
      expect((await native.availability()).message, contains('端末'));
    },
  );

  test('explicit preparation checks request and language identity', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'prepare');
      expect((call.arguments as Map)['requestId'], 'prepare-1');
      return {...response(call), 'targetLanguage': 'en'};
    });
    await expectLater(
      native.prepare(requestId: 'prepare-1'),
      throwsFormatException,
    );
    expect(native.busy, isFalse);
  });

  test('out-of-order translations are matched by ID', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'translate');
      expect((call.arguments as Map)['items'], [
        {'id': 'one', 'text': 'ありがとう'},
        {'id': 'two', 'text': 'はい'},
      ]);
      return response(call, [
        {'id': 'two', 'text': '好'},
        {'id': 'one', 'text': '谢谢'},
      ]);
    });
    final result = await native.translate(items: {'one': 'ありがとう', 'two': 'はい'});
    expect(result, {'one': '谢谢', 'two': '好'});
    expect(() => result['one'] = 'changed', throwsUnsupportedError);
    expect(native.busy, isFalse);
  });

  for (final invalid in <String, List<Object?>>{
    'missing': [
      {'id': 'one', 'text': '谢谢'},
    ],
    'duplicate': [
      {'id': 'one', 'text': '谢谢'},
      {'id': 'one', 'text': '好'},
    ],
    'unknown': [
      {'id': 'one', 'text': '谢谢'},
      {'id': 'three', 'text': '好'},
    ],
    'empty': [
      {'id': 'one', 'text': '谢谢'},
      {'id': 'two', 'text': '   '},
    ],
  }.entries) {
    test('${invalid.key} result IDs/text are rejected', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => response(call, invalid.value),
      );
      await expectLater(
        native.translate(items: {'one': 'ありがとう', 'two': 'はい'}),
        throwsFormatException,
      );
    });
  }

  test('a response from a different request is rejected', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        ...response(call, [
          {'id': 'one', 'text': '谢谢'},
        ]),
        'requestId': 'old-request',
      },
    );
    await expectLater(
      native.translate(items: {'one': 'ありがとう'}),
      throwsFormatException,
    );
  });

  test('late platform success cannot undo cancellation', () async {
    final pending = Completer<Object?>();
    final entered = Completer<MethodCall>();
    var cancelled = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') {
        cancelled = true;
        expect((call.arguments as Map)['requestId'], 'cancel-me');
        return null;
      }
      entered.complete(call);
      return pending.future;
    });
    final future = native.translate(
      items: {'one': 'ありがとう'},
      requestId: 'cancel-me',
    );
    final observed = expectLater(
      future,
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    final call = await entered.future;
    await native.cancel();
    pending.complete(
      response(call, [
        {'id': 'one', 'text': '谢谢'},
      ]),
    );
    await observed;
    expect(cancelled, isTrue);
    expect(native.busy, isFalse);
  });

  test('one bridge cannot run overlapping native operations', () async {
    final pending = Completer<Object?>();
    final entered = Completer<MethodCall>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      entered.complete(call);
      return pending.future;
    });
    final first = native.translate(items: {'one': 'ありがとう'});
    final call = await entered.future;
    await expectLater(
      native.prepare(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'busy')),
    );
    pending.complete(
      response(call, [
        {'id': 'one', 'text': '谢谢'},
      ]),
    );
    await first;
  });

  test('bounded timeout asks the native host to cancel', () async {
    native = NativeTranslation(
      channel: channel,
      requestTimeout: const Duration(milliseconds: 10),
    );
    final pending = Completer<Object?>();
    final cancelled = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') {
        cancelled.complete();
        return null;
      }
      return pending.future;
    });
    await expectLater(
      native.translate(items: {'one': 'ありがとう'}),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'timeout'),
      ),
    );
    await cancelled.future;
    pending.complete(null);
    expect(native.busy, isFalse);
  });

  test(
    'invalid or excessive text never crosses the platform channel',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return null;
      });
      for (final items in <Map<String, String>>[
        {},
        {'one': ''},
        {'': 'ありがとう'},
        {'one': 'あ' * (NativeTranslation.maximumItemLength + 1)},
        {for (var i = 0; i < 129; i++) '$i': 'あ'},
        {for (var i = 0; i < 5; i++) '$i': 'あ' * 8192},
      ]) {
        await expectLater(
          native.translate(items: items),
          throwsFormatException,
        );
      }
      await expectLater(
        native.availability(sourceLanguage: 'invalid language'),
        throwsFormatException,
      );
      expect(calls, 0);
    },
  );
}
