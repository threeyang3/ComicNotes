import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/app_version.dart';

const _repo = 'https://github.com/threeyang3/ComicNotes';
const _releases = '$_repo/releases';
const _manifest = 'release-manifest.json';
const _metadataLimit = 1024 * 1024;
const _packageLimit = 512 * 1024 * 1024;
const _timeout = Duration(seconds: 30);
final _stable = RegExp(
  r'^(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})$',
);
final _build = RegExp(r'^[1-9]\d{0,8}$');
final _digest = RegExp(r'^[0-9a-f]{64}$');

void _require(bool condition) {
  if (!condition) throw const FormatException('Invalid Manjian update');
}

Uri _asset(String version, String name) =>
    Uri.parse('$_releases/download/v$version/${Uri.encodeComponent(name)}');

typedef UpdatePackage = ({String name, int size, String sha256});

class AppRelease {
  const AppRelease._(this.version, this.build, this.package);

  final String version;
  final int build;
  final UpdatePackage? package;
  String get webPage => '$_releases/tag/v$version';

  bool isNewerThan(String installedVersion, int installedBuild) {
    _require(_stable.hasMatch(installedVersion) && installedBuild > 0);
    if (build <= installedBuild) return false;
    final here = installedVersion.split('.');
    final there = version.split('.');
    for (var i = 0; i < 3; i++) {
      final order = int.parse(there[i]).compareTo(int.parse(here[i]));
      if (order != 0) return order > 0;
    }
    return true;
  }
}

/// The release manifest describes artifacts. It never supplies executable URLs,
/// names, arguments or destination paths. Checksums are pinned to the same tag.
class OfficialUpdates {
  OfficialUpdates({
    HttpClient Function()? client,
    this.cacheDirectory = getTemporaryDirectory,
    String? platform,
    this.currentVersion = manjianVersion,
    this.currentBuild = manjianBuildNumber,
  }) : _newClient = client ?? HttpClient.new,
       platform = platform ?? Platform.operatingSystem;

  final String platform;
  final String currentVersion, currentBuild;
  final HttpClient Function() _newClient;
  final Future<Directory> Function() cacheDirectory;
  HttpClient? _client;

  void cancel() {
    _client?.close(force: true);
    _client = null;
  }

  Future<T> _run<T>(Future<T> Function(HttpClient) body) async {
    if (_client != null) throw StateError('Update already running');
    final client = _client = _newClient();
    try {
      client.connectionTimeout = const Duration(seconds: 15);
      return await body(client);
    } finally {
      if (_client == client) cancel();
    }
  }

  static bool _githubRedirect(Uri target, Uri original) {
    if (target.scheme != 'https' ||
        target.port != 443 ||
        target.userInfo.isNotEmpty ||
        target.hasFragment) {
      return false;
    }
    if (target.host == 'github.com') {
      if (original.toString() != '$_releases/latest/download/$_manifest') {
        return false;
      }
      final path = target.pathSegments;
      return path.length == 6 &&
          path.take(4).join('/') == 'threeyang3/ComicNotes/releases/download' &&
          path[4].startsWith('v') &&
          _stable.hasMatch(path[4].substring(1)) &&
          path.last == _manifest &&
          !target.hasQuery;
    }
    return const {
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
      'github-releases.githubusercontent.com',
    }.contains(target.host);
  }

  Stream<List<int>> _get(HttpClient client, Uri original, int limit) async* {
    var target = original;
    for (var hop = 0; hop < 5; hop++) {
      final request = await client.getUrl(target).timeout(_timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(_timeout);
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.listen(null).cancel();
        if (location == null) throw const FormatException();
        target = target.resolve(location);
        _require(_githubRedirect(target, original));
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Release HTTP ${response.statusCode}');
      }
      _require(response.contentLength <= limit);
      var read = 0;
      await for (final bytes in response.timeout(_timeout)) {
        read += bytes.length;
        _require(read <= limit);
        yield bytes;
      }
      return;
    }
    throw const FormatException('Excess release redirects');
  }

  Future<List<int>> _metadata(HttpClient client, Uri url) async {
    final data = BytesBuilder(copy: false);
    await for (final bytes in _get(client, url, _metadataLimit)) {
      data.add(bytes);
    }
    return data.takeBytes();
  }

  Future<AppRelease?> check() => _run((client) async {
    final raw = await _metadata(
      client,
      Uri.parse('$_releases/latest/download/$_manifest'),
    );
    final input = jsonDecode(utf8.decode(raw));
    if (input is! Map || input['format'] != 1 || input['repository'] != _repo) {
      throw const FormatException();
    }
    final version = input['version'];
    final buildText = input['build'].toString();
    if (version is! String ||
        !_stable.hasMatch(version) ||
        input['tag'] != 'v$version' ||
        !_build.hasMatch(buildText)) {
      throw const FormatException();
    }
    final build = int.parse(buildText);
    final rawSums = await _metadata(client, _asset(version, 'SHA256SUMS.txt'));
    final sums = <String, String>{};
    for (final line in const LineSplitter().convert(utf8.decode(rawSums))) {
      if (line.isEmpty) continue;
      final fields = line.split('  ');
      _require(
        fields.length == 2 &&
            _digest.hasMatch(fields.first) &&
            !sums.containsKey(fields.last),
      );
      sums[fields.last] = fields.first;
    }
    _require(sums[_manifest] == sha256.convert(raw).toString());
    final release = AppRelease._(version, build, null);
    if (!release.isNewerThan(currentVersion, int.parse(currentBuild))) {
      return null;
    }

    final artifacts = input['artifacts'];
    if (artifacts is! Map) throw const FormatException();
    // A platform-only release never advertises an update on other devices.
    if (input['platforms'] case final List platforms) {
      _require(
        platforms.isNotEmpty &&
            platforms.every(
              (value) =>
                  const {
                    'macos',
                    'ios',
                    'android',
                    'windows',
                  }.contains(value) &&
                  artifacts.containsKey(value),
            ),
      );
      if (!platforms.contains(platform)) return null;
    }
    final spec = switch (platform) {
      'macos' when artifacts.containsKey('macosUpdate') => (
        'macosUpdate',
        'macOS-universal.pkg',
      ),
      'windows' => ('windows', 'windows-x64-setup.exe'),
      'android' => ('android', 'android-arm64.apk'),
      // Older releases offer a DMG only. iOS requires the user's own signing.
      _ => null,
    };
    if (spec == null) return release;
    final record = artifacts[spec.$1];
    final name = 'Manjian-$version+$build-${spec.$2}';
    final hash = sums[name];
    if (record is! Map ||
        record['name'] != name ||
        hash == null ||
        record['sha256'] != hash) {
      throw const FormatException();
    }
    final size = record['size'];
    if (size is! int || size <= 0 || size > _packageLimit) {
      throw const FormatException();
    }
    if (platform == 'macos') {
      _require(record['bundleId'] == 'com.example.comicnotes');
    }
    if (platform == 'android') {
      _require(
        record['applicationId'] == 'com.manjian.preview.android' &&
            record['versionCode'] == 2000 + build,
      );
    }
    return AppRelease._(version, build, (name: name, size: size, sha256: hash));
  });

  Future<UpdateFile> download(
    AppRelease release,
    void Function(int) progress,
  ) => _run((client) async {
    final asset = release.package!;
    final cache = await cacheDirectory();
    final root = Directory(p.join(cache.path, 'manjian-updates'));
    await root.create(recursive: true);
    _require(
      await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.directory,
    );
    await _cleanOldPackages(root);
    final directory = await root.createTemp('install-');
    final file = File(p.join(directory.path, asset.name));
    final update = UpdateFile._(release, file, platform);
    try {
      await file.create(exclusive: true);
      final sink = await file.open(mode: FileMode.write);
      try {
        var count = 0;
        final data = _get(
          client,
          _asset(release.version, asset.name),
          asset.size,
        );
        await for (final chunk in data) {
          await sink.writeFrom(chunk);
          count += chunk.length;
          progress(count);
        }
      } finally {
        await sink.close();
      }
      await update._verify();
      return update;
    } catch (_) {
      await update.discard();
      rethrow;
    }
  });

  // Keep recently handed-off files while the OS installer is active. Only
  // prune old installer files in our own per-download cache directories.
  Future<void> _cleanOldPackages(Directory root) async {
    final cutoff = DateTime.now().subtract(const Duration(days: 2));
    final attempt = RegExp(r'^install-[a-zA-Z0-9_-]{6,128}$');
    final package = RegExp(
      r'^Manjian-\d+\.\d+\.\d+\+\d+-(macOS-universal\.pkg|windows-x64-setup\.exe|android-arm64\.apk)$',
    );
    try {
      await for (final directory in root.list(followLinks: false)) {
        if (directory is! Directory ||
            !attempt.hasMatch(p.basename(directory.path))) {
          continue;
        }
        var emptied = false;
        await for (final entry in directory.list(followLinks: false)) {
          if (entry is File &&
              package.hasMatch(p.basename(entry.path)) &&
              (await entry.lastModified()).isBefore(cutoff)) {
            await entry.delete();
            emptied = true;
          }
        }
        if (emptied && await directory.list().isEmpty) {
          await directory.delete();
        }
      }
    } on FileSystemException {
      // An in-use cache entry must not prevent a new update.
    }
  }
}

class UpdateFile {
  UpdateFile._(this.release, this.file, this._platform);

  final AppRelease release;
  final File file;
  final String _platform;
  bool _handedOff = false;

  Future<void> _verify() async {
    final spec = release.package!;
    _require(
      await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file,
    );
    _require(
      await file.length() == spec.size &&
          (await sha256.bind(file.openRead()).single).toString() == spec.sha256,
    );
  }

  Future<void> discard() async {
    // The system installer can still be reading this file.
    if (_handedOff) return;
    try {
      if (await file.exists()) await file.delete();
      await file.parent.delete();
    } on FileSystemException {
      // Per-attempt directory in the OS cache, never the app data directory.
    }
  }

  Future<void> install() async {
    if (_handedOff || (_platform == 'windows' && !Platform.isWindows)) {
      throw PlatformException(code: 'unsupported');
    }
    await _verify();
    if (_platform == 'windows') {
      await Process.start(
        file.absolute.path,
        const [],
        workingDirectory: file.parent.absolute.path,
        mode: ProcessStartMode.detached,
      );
      _handedOff = true;
      // Inno Setup checks the running app mutex. Request normal application
      // shutdown so Flutter can flush pending changes and veto the exit.
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
      return;
    }
    await const MethodChannel(
      'comicnotes/update',
    ).invokeMethod<void>('install', {
      'path': file.absolute.path,
      'sha256': release.package!.sha256,
      'version': release.version,
      'build': release.build,
    });
    _handedOff = true;
  }
}
