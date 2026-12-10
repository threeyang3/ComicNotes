import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import 'agent_credential_store.dart';
import 'agent_server.dart';

/// The enable flag is separate from the selected Keychain credential reference.
class AgentSettings extends ChangeNotifier {
  AgentSettings({
    required AgentToolHandler handle,
    required this.flag,
    required Future<String?> Function() readToken,
    required Future<void> Function(String) saveToken,
    int port = AgentServer.defaultPort,
  }) : _readToken = readToken,
       _saveToken = saveToken {
    _server = AgentServer(handle, port: port, onAuthenticated: notifyListeners);
  }

  final File flag;
  late final AgentServer _server;
  final Future<String?> Function() _readToken;
  final Future<void> Function(String) _saveToken;
  String? _token;
  bool _closed = false;
  bool _configured = false;
  bool busy = false;
  String? error;

  Uri? get endpoint => _server.endpoint;
  bool get configured => _configured;
  bool get enabled => _server.listening;
  DateTime? get lastAuthenticatedAt => _server.lastAuthenticatedAt;

  Future<void> restore() => _run(() async {
    _configured = await flag.exists();
    if (_configured) await _enable();
  });

  Future<void> setEnabled(bool value) => _run(() async {
    if (value) {
      await _enable(createIfMissing: true);
      if (!_closed) await _persistEnabled();
    } else {
      // Stop accepting requests even if persisting the user's choice fails.
      await _server.close();
      _token = null;
      try {
        if (await flag.exists()) await flag.delete();
        _configured = false;
      } on FileSystemException {
        error = tr('本次接入已停止，但关闭设置未能保存；下次启动可能再次启用。请检查资料目录后重试。');
      }
    }
  });

  Future<void> _enable({bool createIfMissing = false}) async {
    if (enabled || _closed) return;
    final saved = await _readToken();
    if (_closed) return;
    if (saved == null && !createIfMissing) {
      // A restored enable flag is not permission to silently replace a missing
      // credential. Only an explicit enable or reauthorization may create one.
      throw AgentCredentialException(
        tr('未找到本机 Agent 凭据。请重新授权并复制新配置；书库和网盘账号不受影响。'),
      );
    }
    _token = saved ?? await _newToken();
    if (_closed) return;
    await _server.start(_token!);
    if (_closed) await _server.close();
  }

  Future<void> revoke() => _run(() async {
    final token = await _newToken();
    if (_closed) return;
    _token = token;
    if (enabled) _server.rotateToken(token);
  });

  /// Explicit user action; do not read, overwrite, or delete the denied item.
  Future<void> reauthorize() => _run(() async {
    final token = await _newToken();
    if (_closed) return;
    _token = token;
    if (enabled) {
      _server.rotateToken(token);
    } else {
      await _server.start(token);
    }
    if (_closed) {
      await _server.close();
      return;
    }
    await _persistEnabled();
  });

  Future<void> _persistEnabled() async {
    try {
      final stage = await flag.parent.createTemp('.manjian-agent-enabled-');
      try {
        final pending = File('${stage.path}/enabled');
        await pending.writeAsString('enabled\n', flush: true);
        await pending.rename(flag.path);
        _configured = true;
      } finally {
        try {
          await stage.delete(recursive: true);
        } on FileSystemException {
          // Flag publication succeeded independently of staging cleanup.
        }
      }
    } catch (_) {
      await _server.close();
      _token = null;
      rethrow;
    }
  }

  Future<String> _newToken() async {
    final random = Random.secure();
    final token = base64UrlEncode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    await _saveToken(token);
    return token;
  }

  String codexConfiguration({
    required String adapterPath,
    String nodeCommand = 'node',
  }) {
    final token = _token;
    final address = endpoint;
    if (token == null || address == null) throw StateError('Agent is disabled');
    return '''
[mcp_servers.manjian]
command = ${jsonEncode(nodeCommand)}
args = [${jsonEncode(adapterPath)}]
tool_timeout_sec = 180

[mcp_servers.manjian.env]
MANJIAN_AGENT_URL = ${jsonEncode(address.toString())}
MANJIAN_AGENT_TOKEN = ${jsonEncode(token)}
''';
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy || _closed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await work();
    } on AgentCredentialException catch (failure) {
      error = failure.message;
    } on AccountException catch (failure) {
      error = switch (failure.problem) {
        AccountProblem.locked => tr('无法访问 Agent 凭据。请先解锁钥匙串后重试；升级后仍不可用时，可重新授权。'),
        AccountProblem.denied => tr(
          '此版本未获准访问原 Agent 凭据。请重新授权并复制新配置；书库和网盘账号不受影响。',
        ),
        _ => tr('无法读写 Agent 凭据。请检查钥匙串后重试，原有数据未删除。'),
      };
    } on SocketException {
      error = tr('无法监听本机端口。请关闭占用该端口的程序后重试。');
    } catch (_) {
      error = tr('无法保存自动化设置。请检查本机钥匙串与资料目录后重试。');
    } finally {
      busy = false;
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_server.close());
    super.dispose();
  }
}
