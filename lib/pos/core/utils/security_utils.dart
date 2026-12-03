import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

class SecurityUtils {
  static final Random _random = Random.secure();

  static String generateSalt([int length = 16]) {
    final bytes = List<int>.generate(length, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// Hashes a password or PIN with a random salt using SHA-256.
  /// Stored format: "salt:hash" — plain-text credentials are never stored.
  static String hashSecret(String secret) {
    final salt = generateSalt();
    final digest = _computeDigest(secret, salt);
    return '$salt:$digest';
  }

  static bool verifySecret(String secret, String storedHash) {
    final parts = storedHash.split(':');
    if (parts.length != 2) return false;
    final salt = parts[0];
    final expected = parts[1];
    final actual = _computeDigest(secret, salt);
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String _computeDigest(String secret, String salt) {
    final bytes = utf8.encode('$salt::$secret');
    return sha256.convert(bytes).toString();
  }

  /// Generates a 6-digit numeric OTP for local offline registration/login flows.
  static String generateOtp() {
    final code = 100000 + _random.nextInt(900000);
    return code.toString();
  }
}
