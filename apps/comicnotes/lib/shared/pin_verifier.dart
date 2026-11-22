import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

const _iterations = 600000;
const _version = 'pbkdf2-sha256-v1';
final _format = RegExp(r'^pbkdf2-sha256-v1:[0-9a-f]{32}:[0-9a-f]{64}$');

bool isPinVerifier(Object? value) => value is String && _format.hasMatch(value);

Future<String> createPinVerifier(String domain, String secret) async {
  final random = Random.secure();
  final salt = List.generate(16, (_) => random.nextInt(256));
  final digest = await compute(_derive, (domain, secret, salt));
  return '$_version:${_hex(salt)}:$digest';
}

Future<bool> matchesPinVerifier(
  String verifier,
  String domain,
  String secret,
) async {
  if (!isPinVerifier(verifier)) return false;
  final parts = verifier.split(':');
  final salt = [
    for (var i = 0; i < parts[1].length; i += 2)
      int.parse(parts[1].substring(i, i + 2), radix: 16),
  ];
  final digest = await compute(_derive, (domain, secret, salt));
  var difference = 0;
  for (var i = 0; i < digest.length; i++) {
    difference |= digest.codeUnitAt(i) ^ parts[2].codeUnitAt(i);
  }
  return difference == 0;
}

// PBKDF2-HMAC-SHA256, a single 32-byte output block with a 16-byte salt.
String _derive((String, String, List<int>) input) {
  final (domain, secret, salt) = input;
  final prf = Hmac(sha256, utf8.encode(jsonEncode([domain, secret])));
  var block = prf.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = List<int>.of(block);
  for (var round = 1; round < _iterations; round++) {
    block = prf.convert(block).bytes;
    for (var i = 0; i < result.length; i++) {
      result[i] ^= block[i];
    }
  }
  return _hex(result);
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
