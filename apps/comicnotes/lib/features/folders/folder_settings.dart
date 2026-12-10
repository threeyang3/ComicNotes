import 'dart:convert';

import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:path/path.dart' as p;

import '../../platform/local_file_access.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// A directory identity, not its display name. Remote locators remain opaque;
/// ancestry comes from successful source listings, never string prefix guesses.
class FolderLocation {
  FolderLocation._({
    required this.provider,
    required this.accountId,
    required this.sourceScope,
    required this.locator,
    required this.ancestors,
    required this.displayPath,
  });

  factory FolderLocation.local(String path) {
    if (!p.isAbsolute(path)) throw ArgumentError(tr('本地文件夹必须使用绝对路径'));
    final normalized = p.normalize(path);
    final ancestors = <String>[];
    var parent = p.dirname(normalized);
    while (parent != normalized && !ancestors.contains(parent)) {
      ancestors.add(parent);
      final next = p.dirname(parent);
      if (next == parent) break;
      parent = next;
    }
    return FolderLocation._(
      provider: 'local',
      accountId: '',
      sourceScope: '',
      locator: normalized,
      ancestors: ancestors.reversed.toList(growable: false),
      displayPath: LocalFileAccess.displayLocation(normalized),
    );
  }

  factory FolderLocation.remote({
    required String provider,
    required String accountId,
    required String locator,
    required Iterable<String> ancestorLocators,
    required String displayPath,
    String sourceScope = '',
  }) {
    if (provider.isEmpty ||
        provider == 'local' ||
        accountId.isEmpty ||
        locator.isEmpty) {
      throw ArgumentError(tr('网盘文件夹需要来源、账号和目录标识'));
    }
    return FolderLocation._(
      provider: provider,
      accountId: accountId,
      sourceScope: sourceScope,
      locator: locator,
      ancestors: ancestorLocators
          .where((value) => value.isNotEmpty && value != locator)
          .toSet()
          .toList(growable: false),
      displayPath: displayPath,
    );
  }

  final String provider, accountId, locator, displayPath;

  /// WebDAV endpoint identity distinguishes identical usernames on servers.
  final String sourceScope;

  /// Root first, immediate parent last. Does not include this directory.
  final List<String> ancestors;

  String get key => _key(locator);
  String _key(String location) => jsonEncode([
    provider,
    accountId,
    if (sourceScope.isNotEmpty) sourceScope,
    location,
  ]);
  Iterable<String> get nearestKeys sync* {
    yield key;
    for (final parent in ancestors.reversed) {
      yield _key(parent);
    }
  }

  Map<String, Object> toJson() => {
    'provider': provider,
    'accountId': accountId,
    if (sourceScope.isNotEmpty) 'sourceScope': sourceScope,
    'locator': locator,
    'ancestors': ancestors,
    'displayPath': displayPath,
  };

  static FolderLocation? tryFromJson(Object? json) {
    if (json case {
      'provider': final String provider,
      'accountId': final String account,
      'locator': final String locator,
      'ancestors': final List<Object?> ancestors,
      'displayPath': final String display,
    }) {
      if (!ancestors.every((value) => value is String)) return null;
      try {
        return provider == 'local'
            ? FolderLocation.local(locator)
            : FolderLocation.remote(
                provider: provider,
                accountId: account,
                locator: locator,
                ancestorLocators: ancestors.cast<String>(),
                displayPath: display,
                sourceScope: json['sourceScope'] is String
                    ? json['sourceScope']! as String
                    : '',
              );
      } on ArgumentError {
        return null;
      }
    }
    return null;
  }

  static FolderLocation? forLocalFile(String? value) {
    if (value == null || value.isEmpty) return null;
    var path = value;
    if (path.startsWith('file:///')) {
      final uri = Uri.tryParse(path);
      if (uri == null ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.host.isNotEmpty) {
        return null;
      }
      try {
        path = uri.toFilePath();
      } on UnsupportedError {
        return null;
      }
    }
    return p.isAbsolute(path) ? FolderLocation.local(p.dirname(path)) : null;
  }
}

enum FolderCoverPolicy {
  original('原始封面'),
  leftHalf('封面左半页'),
  rightHalf('封面右半页');

  const FolderCoverPolicy(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Null fields inherit independently from the nearest configured ancestor.
/// A saved series preference or manually selected cover always takes priority.
class FolderSettings {
  const FolderSettings({this.reading, this.cover});

  final ReaderPreferences? reading;
  final FolderCoverPolicy? cover;
  bool get isEmpty => reading == null && cover == null;

  Map<String, Object> toJson() => {
    if (reading case final value?) 'reading': value.toJson(),
    if (cover case final value?) 'cover': value.name,
  };

  static FolderSettings? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final reading = json['reading'];
    if (reading != null && reading is! Map<String, dynamic>) return null;
    try {
      return FolderSettings(
        reading: reading == null ? null : ReaderPreferences.fromJson(reading),
        cover: FolderCoverPolicy.values
            .where((value) => value.name == json['cover'])
            .firstOrNull,
      );
    } on TypeError {
      return null;
    }
  }
}
