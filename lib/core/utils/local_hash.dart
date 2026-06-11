import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

class LocalHash {
  LocalHash._();

  static const _uuid = Uuid();

  static String createSalt() => _uuid.v4();

  static String hashSecret(String secret, String salt) {
    final bytes = utf8.encode('$salt::$secret');
    return sha256.convert(bytes).toString();
  }

  static bool matches({
    required String secret,
    required String salt,
    required String hash,
  }) {
    return hashSecret(secret, salt) == hash;
  }
}
