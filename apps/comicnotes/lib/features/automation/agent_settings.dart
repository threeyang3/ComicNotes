import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'agent_server.dart';

/// Only the enable flag is persisted with local application settings.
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
      await _enable();
      try {
        await flag.writeAsString('enabled\n', flush: true);
        _configured = true;
      } catch (_) {
        await _server.close();
        rethrow;
      }
    } else {
      if (await flag.exists()) await flag.delete();
      _configured = false;
      await _server.close();
    }
  });

  Future<void> _enable() async {
    if (enabled || _closed) return;
    _token = await _readToken() ?? await _newToken();
    if (_closed) return;
    await _server.start(_token!);
    if (_closed) await _server.close();
  }

  Future<void> revoke() => _run(() async {
    final token = await _newToken();
    _token = token;
    if (enabled) _server.rotateToken(token);
  });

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
    } on SocketException {
      error = '无法监听本机端口。请关闭占用该端口的程序后重试。';
    } catch (_) {
      error = '无法保存自动化设置。请检查本机钥匙串与资料目录后重试。';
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
