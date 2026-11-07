import 'package:comicnotes/features/accounts/quark_pin_verifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('matches an independent PBKDF2-HMAC-SHA256 vector', () async {
    const verifier =
        'pbkdf2-sha256-v1:00112233445566778899aabbccddeeff:'
        '88d27175ce6451a86ad2123d1536cdde7b279756bb8cbb2da1d983a99dc9107c';
    expect(
      await matchesQuarkPinVerifier(verifier, 'fixture-nickname', '001234'),
      isTrue,
    );
    expect(
      await matchesQuarkPinVerifier(verifier, 'fixture-nickname', '001235'),
      isFalse,
    );
  });
}
