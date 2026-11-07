import 'dart:convert';
import 'dart:math';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

const _iterations = 600000;
const _version = 'pbkdf2-sha256-v1';

Future<String> createQuarkPinVerifier(String nickname, String pin) async {
  final random = Random.secure();
  final salt = List.generate(16, (_) => random.nextInt(256));
  final digest = await compute(_derive, (nickname, pin, salt));
  return '$_version:${_hex(salt)}:$digest';
}

Future<bool> matchesQuarkPinVerifier(
  String verifier,
  String nickname,
  String pin,
) async {
  if (!isPortableQuarkPinVerifier(verifier)) return false;
  final parts = verifier.split(':');
  final salt = [
    for (var i = 0; i < parts[1].length; i += 2)
      int.parse(parts[1].substring(i, i + 2), radix: 16),
  ];
  final digest = await compute(_derive, (nickname, pin, salt));
  var difference = 0;
  for (var i = 0; i < digest.length; i++) {
    difference |= digest.codeUnitAt(i) ^ parts[2].codeUnitAt(i);
  }
  return difference == 0;
}

// PBKDF2-HMAC-SHA256, a single 32-byte output block with a 16-byte salt.
String _derive((String, String, List<int>) input) {
  final (nickname, pin, salt) = input;
  final prf = Hmac(sha256, utf8.encode(jsonEncode([nickname, pin])));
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
