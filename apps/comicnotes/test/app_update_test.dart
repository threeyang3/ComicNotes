import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes/features/updates/app_update.dart';
import 'package:comicnotes/features/updates/app_update_panel.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _repo = 'https://github.com/threeyang3/ComicNotes';
const _latest = '$_repo/releases/latest/download/release-manifest.json';
const _tag = '$_repo/releases/download/v1.0.6';
const _pkg = 'Manjian-1.0.6+65-macOS-universal.pkg';
const _data = [123, 55, 101, 205, 88];
final _hash = sha256.convert(_data).toString();

class _Headers extends Fake implements HttpHeaders {
  _Headers([this.locationHeader]);
  final String? locationHeader;

  @override
  String? value(String name) => locationHeader;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(List<int> bytes, {this.locationHeader, Stream<List<int>>? stream})
    : contentLength = stream == null ? bytes.length : -1,
      super(stream ?? Stream.value(bytes));
  final String? locationHeader;
  @override
  HttpHeaders get headers => _Headers(locationHeader);
  @override
  int get statusCode => isRedirect ? 302 : 200;
  @override
  final int contentLength;
  @override
  bool get isRedirect => locationHeader != null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);
  final HttpClientResponse response;
  @override
  final HttpHeaders headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    return response;
  }
}

class _Client extends Fake implements HttpClient {
  _Client(this.handle, this.onClose);
  final _Response Function(Uri) handle;
  final void Function() onClose;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(handle(url));
  @override
  void close({bool force = false}) => onClose();
}

class _ReleaseSite {
  final Map<String, dynamic> artifact = {
    'name': _pkg,
    'size': _data.length,
    'sha256': _hash,
    'bundleId': 'com.example.comicnotes',
    'applicationId': 'com.manjian.preview.android',
    'versionCode': 2065,
  };
  late final Map<String, dynamic> manifest = {
    'format': 1,
    'version': '1.0.6',
    'build': '65',
    'tag': 'v1.0.6',
    'repository': _repo,
    'artifacts': {'macosUpdate': artifact},
  };
  String? sums;
  String? location = '$_tag/release-manifest.json';
  final List<String> calls = [];
  Stream<List<int>>? stream;
  int closes = 0;
  List<int> data = _data;
  void Function()? onClose;

  _Response respond(Uri uri) {
    calls.add(uri.toString());
    final json = utf8.encode(jsonEncode(manifest));
    final sha = sha256.convert(json).toString();
    if (uri.toString() == _latest && location != null) {
      return _Response([], locationHeader: location);
    }
    if (uri.path.endsWith('/release-manifest.json')) return _Response(json);
    if (uri.path.endsWith('/SHA256SUMS.txt')) {
      return _Response(
        utf8.encode(
          sums ?? '$sha  release-manifest.json\n$_hash  ${artifact['name']}\n',
        ),
      );
    }
    if (uri.host == 'github.com') {
      return _Response(
        [],
        locationHeader:
            'https://release-assets.githubusercontent.com/asset?expires=test',
      );
    }
    return _Response(data, stream: stream);
  }

  OfficialUpdates service({
    String version = '1.0.5',
    String build = '64',
    String platform = 'macos',
    Directory? cache,
  }) => OfficialUpdates(
    client: () => _Client(respond, () {
      closes++;
      onClose?.call();
    }),
    currentVersion: version,
    currentBuild: build,
    platform: platform,
    cacheDirectory: () async => cache ?? (throw StateError('No test cache')),
  );
}

Directory _cache() {
  final folder = Directory.systemTemp.createTempSync('manjian-update-test-');
  addTearDown(() => folder.deleteSync(recursive: true));
  return folder;
}

class _PhoneUpdates extends OfficialUpdates {
  _PhoneUpdates(this.release) : super(platform: 'ios');
  final AppRelease release;
  @override
  Future<AppRelease> check() async => release;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const install = MethodChannel('comicnotes/update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'stable release uses only canonical URLs and never downloads on check',
    () async {
      final site = _ReleaseSite();
      final release = (await site.service().check())!;
      expect(site.calls, [
        _latest,
        '$_tag/release-manifest.json',
        '$_tag/SHA256SUMS.txt',
      ]);
      expect(site.closes, 1);
      expect(release.package?.name, _pkg);
      expect(release.package?.sha256, _hash);
      expect(release.webPage, '$_repo/releases/tag/v1.0.6');
      expect(release.isNewerThan('1.0.6', 64), isTrue);
      expect(release.isNewerThan('1.0.10', 63), isFalse);
      expect(release.isNewerThan('1.0.3', 66), isFalse);
      expect(release.isNewerThan('1.0.6', 65), isFalse);
    },
  );

  test(
    'no upgrade on current DMG-only build, manual links on iOS and older DMGs',
    () async {
      final site = _ReleaseSite();
      site.manifest['artifacts'] = {
        'macos': {'name': 'original.dmg'},
      };
      expect(await site.service(version: '1.0.6', build: '65').check(), isNull);
      for (final platform in ['ios', 'macos']) {
        final release = (await site.service(platform: platform).check())!;
        expect(release.package, isNull);
      }
    },
  );

  test(
    'a Mac-only release leaves the other installed platforms alone',
    () async {
      final site = _ReleaseSite();
      site.manifest['platforms'] = ['macos'];
      site.manifest['artifacts'] = {
        'macos': {'name': 'original.dmg'},
        'macosUpdate': site.artifact,
      };
      for (final platform in ['ios', 'windows', 'android']) {
        expect(await site.service(platform: platform).check(), isNull);
      }
      expect((await site.service().check())!.package!.name, _pkg);
    },
  );

  for (final (platform, suffix) in [
    ('android', 'android-arm64.apk'),
    ('windows', 'windows-x64-setup.exe'),
  ]) {
    test('$platform selects its release package', () async {
      final site = _ReleaseSite();
      site.artifact['name'] = 'Manjian-1.0.6+65-$suffix';
      site.manifest['artifacts'] = {platform: site.artifact};
      final release = (await site.service(platform: platform).check())!;
      expect(release.package!.name, endsWith(suffix));
      if (platform == 'android') {
        site.artifact['versionCode'] = 65;
        await expectLater(
          site.service(platform: platform).check(),
          throwsFormatException,
        );
      }
    });
  }

  test('rejects foreign, unsafe and ambiguous redirects before forwarding', () async {
    for (final target in [
      'https://github.com/other/repo/releases/download/v1.0.6/release-manifest.json',
      'http://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/release-manifest.json',
      'https://user@release-assets.githubusercontent.com/other',
      'https://release-assets.githubusercontent.com.invalid/package',
      'https://objects.githubusercontent.com:8080/package',
      'https://github.com/threeyang3/ComicNotes/releases/download/vbeta/release-manifest.json',
    ]) {
      final site = _ReleaseSite()..location = target;
      await expectLater(site.service().check(), throwsFormatException);
      expect(site.calls, [_latest]);
    }
  });

  test(
    'rejects mismatched repository, tag, identity, sizes, names and sums',
    () async {
      for (final alter in <void Function(_ReleaseSite)>[
        (s) => s.manifest['repository'] = 'https://example.com/fork',
        (s) => s.manifest['tag'] = 'v1.2.3',
        (s) => s.manifest['version'] = '1.0.6-beta',
        (s) => s.artifact['name'] = '../$_pkg',
        (s) => s.artifact['bundleId'] = 'another.app',
        (s) => s.artifact['sha256'] = '0' * 64,
        (s) => s.artifact['size'] = 1 << 30,
        (s) => s.sums = '$_hash  release-manifest.json\n$_hash  $_pkg',
        (s) => s.sums = '$_hash  $_pkg\n$_hash  $_pkg',
      ]) {
        final site = _ReleaseSite();
        alter(site);
        await expectLater(site.service().check(), throwsFormatException);
        expect(site.closes, 1);
      }
    },
  );

  test(
    'download is streamed, verified, removable, and rechecked on install',
    () async {
      final cache = _cache();
      final site = _ReleaseSite();
      final service = site.service(cache: cache);
      final release = (await service.check())!;
      final receipts = <int>[];
      site.stream = Stream.fromIterable([
        _data.sublist(0, 1),
        _data.sublist(1),
      ]);
      final update = await service.download(release, receipts.add);
      expect(receipts, [1, 5]);
      expect(site.calls[3], '$_tag/Manjian-1.0.6%2B65-macOS-universal.pkg');
      expect(p.basename(update.file.path), _pkg);
      expect(p.basename(update.file.parent.parent.path), 'manjian-updates');
      expect(update.file.readAsBytesSync(), _data);
      update.file.writeAsBytesSync(_data.reversed.toList());
      await expectLater(update.install(), throwsFormatException);
      await update.discard();
      expect(update.file.existsSync(), isFalse);
    },
  );

  test(
    'truncated, corrupt and oversized packages never survive an attempt',
    () async {
      final cache = _cache();
      for (final bytes in [
        [0],
        [1, 2, 3, 4, 5],
        [..._data, 0],
      ]) {
        final site = _ReleaseSite()..data = bytes;
        final service = site.service(cache: cache);
        final release = (await service.check())!;
        await expectLater(
          service.download(release, (_) {}),
          throwsFormatException,
        );
        expect(cache.listSync(recursive: true).whereType<File>(), isEmpty);
      }
    },
  );

  test('cancelling the client removes the partial download', () async {
    final cache = _cache();
    final site = _ReleaseSite();
    final service = site.service(cache: cache);
    final release = (await service.check())!;
    final stream = StreamController<List<int>>();
    site.stream = stream.stream;
    site.onClose = () {
      stream.addError(const SocketException('cancelled'));
      unawaited(stream.close());
    };
    final pending = service.download(release, (_) => service.cancel());
    stream.add([1]);
    await expectLater(pending, throwsA(isA<SocketException>()));
    expect(cache.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test(
    'only old update packages are pruned from the scoped installer cache',
    () async {
      final cache = _cache();
      final root = Directory(p.join(cache.path, 'manjian-updates'))
        ..createSync();
      final older = root.createTempSync('install-');
      final recent = root.createTempSync('install-');
      final expired = File(p.join(older.path, _pkg))..writeAsBytesSync(_data);
      expired.setLastModifiedSync(
        DateTime.now().subtract(const Duration(days: 4)),
      );
      final unrelated = File(p.join(older.path, 'keep.txt'))
        ..writeAsStringSync('user file');
      final inUse = File(p.join(recent.path, _pkg))..writeAsBytesSync(_data);
      final service = _ReleaseSite().service(cache: cache);
      final update = await service.download((await service.check())!, (_) {});
      await update.discard();
      expect(expired.existsSync(), isFalse);
      expect(unrelated.readAsStringSync(), 'user file');
      expect(inUse.readAsBytesSync(), _data);
    },
  );

  for (final platform in ['macos', 'android']) {
    test(
      '$platform requires separate download and install confirmations',
      () async {
        final cache = _cache();
        final site = _ReleaseSite();
        if (platform == 'android') {
          site.artifact['name'] = 'Manjian-1.0.6+65-android-arm64.apk';
          site.manifest['artifacts'] = {'android': site.artifact};
        }
        const panel = MethodChannel('comicnotes/panel');
        final closed = Completer<void>();
        final actions = StreamController<List<Map>>();
        final states = StreamIterator(actions.stream);
        final installs = <MethodCall>[];
        messenger.setMockMethodCallHandler(install, (call) async {
          installs.add(call);
          if (platform == 'android' && installs.length == 1) {
            throw PlatformException(code: 'permission');
          }
          return null;
        });
        messenger.setMockMethodCallHandler(panel, (call) async {
          final args = call.arguments as Map;
          actions.add((args['items'] as List).cast<Map>());
          if (call.method == 'show') {
            expect(args['parentSettings'], true);
            await closed.future;
          }
          return null;
        });
        addTearDown(() async {
          if (!closed.isCompleted) closed.complete();
          await states.cancel();
          await actions.close();
          messenger.setMockMethodCallHandler(install, null);
          messenger.setMockMethodCallHandler(panel, null);
        });
        Future<void> waitFor(String text) async {
          while (await states.moveNext()) {
            if (states.current.toString().contains(text)) return;
          }
          fail('Never displayed $text');
        }

        Future<void> click(String id) async {
          final sent = Completer<void>();
          // ignore: deprecated_member_use
          messenger.handlePlatformMessage(
            panel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('action', {'id': id}),
            ),
            (_) => sent.complete(),
          );
          await sent.future;
        }

        final result = showNativeAppUpdateDialog(
          service: site.service(cache: cache, platform: platform),
        );
        await waitFor('下载更新');
        expect(site.calls, hasLength(3));
        await click('download');
        await waitFor(platform == 'android' ? '安装更新' : '退出并安装');
        await click('download');
        expect(installs, isEmpty);
        await click('install');
        if (platform == 'android') {
          await waitFor('允许漫笺安装应用');
          await click('install');
        }
        await waitFor('已打开安装程序');
        expect(site.calls, hasLength(5));
        expect(installs, hasLength(platform == 'android' ? 2 : 1));
        expect(installs.last.method, 'install');
        final args = installs.last.arguments as Map;
        expect(args['version'], '1.0.6');
        expect(args['build'], 65);
        expect(args['sha256'], _hash);
        closed.complete();
        await result;
        expect(File(args['path'] as String).readAsBytesSync(), _data);
      },
    );
  }

  testWidgets('the About section exposes updates on a phone', (tester) async {
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: reader,
            phone: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用').first);
    await tester.pumpAndSettle();
    final action = find.text('软件更新');
    await tester.ensureVisible(action);
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Flutter update route shows iOS signing instructions', (
    tester,
  ) async {
    final release = await tester.runAsync(
      () => _ReleaseSite().service(platform: 'ios').check(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showAppUpdateDialog(context, service: _PhoneUpdates(release!)),
            child: const Text('update'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('下载 IPA'), findsOneWidget);
    expect(find.text('下载更新'), findsNothing);
    expect(find.text('前往发布页'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
  });
}
