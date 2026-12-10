import 'dart:io';
import 'dart:math';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Safe, actionable errors; never include a token or a native Keychain error.
class AgentCredentialException implements Exception {
  const AgentCredentialException(this.message);
  final String message;
}

/// The file contains only a random item identifier. Secrets stay in Keychain.
/// Existing installations keep reading the legacy key until explicit rotation.
class AgentCredentialStore {
  AgentCredentialStore({
    required this.reference,
    required this.legacyKey,
    required Future<String?> Function(String) readSecret,
    required Future<void> Function(String, String) writeSecret,
  }) : _readSecret = readSecret,
       _writeSecret = writeSecret;

  static const referenceFileName = 'agent-credential-ref';
  static const _requiresAuthorization = 'v1:reauthorize\n';
  static final _referencePattern = RegExp(r'^v1:[0-9a-f]{32}$');
  final File reference;
  final String legacyKey;
  final Future<String?> Function(String) _readSecret;
  final Future<void> Function(String, String) _writeSecret;

  static String canonicalReference(String value) {
    final text = value.trim();
    if (text != _requiresAuthorization.trim() &&
        !_referencePattern.hasMatch(text)) {
      throw AgentCredentialException(tr('本机 Agent 凭据引用无效，请重新授权。'));
    }
    return '$text\n';
  }

  static Future<String?> _readReference(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      // Do not mistake an unreadable parent for an absent legacy reference.
      await for (final entry in file.parent.list(followLinks: false)) {
        if (entry.path == file.path) {
          throw AgentCredentialException(tr('无法读取本机 Agent 凭据引用。'));
        }
      }
      return null;
    }
    if (type != FileSystemEntityType.file || await file.length() > 128) {
      throw AgentCredentialException(tr('本机 Agent 凭据引用无效，请重新授权。'));
    }
    try {
      return canonicalReference(await file.readAsString());
    } on FormatException {
      throw AgentCredentialException(tr('本机 Agent 凭据引用无效，请重新授权。'));
    }
  }

  Future<String?> readToken() async {
    final saved = await _readReference(reference);
    if (saved == _requiresAuthorization) {
      throw AgentCredentialException(tr('请重新授权本机 Agent，并更新客户端配置。'));
    }
    final key = saved == null
        ? legacyKey
        : '$legacyKey/credential/${saved.trim().substring(3)}';
    final token = await _readSecret(key);
    if ((saved != null && token == null) || token == '') {
      // Never fall back to an older credential after a new reference exists.
      throw AgentCredentialException(tr('本机 Agent 凭据不可用，请重新授权并更新客户端配置。'));
    }
    return token;
  }

  /// Use a new primary key: updating the denied legacy item would fail again.
  /// Publish the non-secret reference only after successful write and readback.
  Future<void> saveToken(String token) async {
    if (token.isEmpty) throw AgentCredentialException(tr('Agent 凭据不能为空。'));
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final key = '$legacyKey/credential/$id';
    await _writeSecret(key, token);
    if (await _readSecret(key) != token) {
      throw AgentCredentialException(tr('新 Agent 凭据无法读回，尚未切换，请检查钥匙串后重试。'));
    }
    await _publishReference(reference, 'v1:$id\n');
    // No deletion or ACL changes: a denied item may belong to an older build.
    // Only the selected reference is used by this application from now on.
  }

  static Future<void> _publishReference(File file, String value) async {
    final stage = await file.parent.createTemp('.manjian-agent-reference-');
    try {
      final pending = File('${stage.path}/reference');
      await pending.writeAsString(canonicalReference(value), flush: true);
      await pending.rename(file.path);
    } finally {
      try {
        await stage.delete(recursive: true);
      } on FileSystemException {
        // An empty/private staging directory must not undo a committed switch.
      }
    }
  }

  /// A same-Mac library restore must not roll back a revoked Agent credential.
  /// Like Keychain itself, its active reference is device state, not a snapshot.
  static Future<void> preserveOnRestore(File previous, File restored) async {
    String? value;
    try {
      value = await _readReference(previous);
    } on AgentCredentialException {
      value = _requiresAuthorization;
    } on FileSystemException {
      value = _requiresAuthorization;
    }
    // A damaged optional Agent setting must not block library recovery, nor
    // silently revive the legacy token. Leave an explicit reauthorization state.
    if (value != null) await _publishReference(restored, value);
  }
}
