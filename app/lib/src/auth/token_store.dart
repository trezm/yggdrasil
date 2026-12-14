import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ygg_sources/ygg_sources.dart';

/// Store a rotating pair in a single keyring item so a partial write cannot
/// mix two generations. Plain tokens from earlier releases still work.
String encodeCredentials(DeviceCredentials credentials, String clientId) {
  if (credentials.refreshToken == null) return credentials.accessToken;
  return jsonEncode({
    'clientId': clientId,
    'accessToken': credentials.accessToken,
    'refreshToken': credentials.refreshToken,
    'expiresAt': credentials.expiresAt?.toUtc().toIso8601String(),
  });
}

DeviceCredentials? decodeCredentials(String value, String clientId) {
  if (!value.startsWith('{')) return DeviceCredentials(value);
  try {
    if (jsonDecode(value) case {
      'clientId': final String id,
      'accessToken': final String token,
      'refreshToken': final String refresh,
      'expiresAt': final String? expiry,
    } when id == clientId && id.isNotEmpty) {
      return DeviceCredentials(
        token,
        refreshToken: refresh,
        expiresAt: expiry == null ? null : DateTime.parse(expiry),
      );
    }
  } on FormatException {
    // A damaged record must never be sent as an API token.
  }
  return null;
}

/// The platform keyring cannot be used (no secret service, locked, denied).
class TokenStoreUnavailableException implements Exception {
  const TokenStoreUnavailableException();

  @override
  String toString() => 'The system keyring is not available.';
}

/// Where the GitHub token is kept between runs.
abstract interface class TokenStore {
  /// The stored token, or null. Throws [TokenStoreUnavailableException].
  Future<String?> read();

  /// Throws [TokenStoreUnavailableException].
  Future<void> write(String token);

  /// Throws [TokenStoreUnavailableException].
  Future<void> delete();
}

/// The OS keychain / keyring via `flutter_secure_storage`.
final class SecureTokenStore implements TokenStore {
  const SecureTokenStore({
    // Locally signed macOS builds have no provisioning profile for
    // Keychain Sharing. Use the login Keychain for this app's own item.
    this.storage = const FlutterSecureStorage(
      mOptions: MacOsOptions(
        accountName: 'dev.yggdrasil.yggdrasil',
        usesDataProtectionKeychain: false,
      ),
    ),
    this.key = 'yggdrasil.github.com.token',
  });

  final FlutterSecureStorage storage;
  final String key;

  @override
  Future<String?> read() => _guard(() => storage.read(key: key));

  @override
  Future<void> write(String token) =>
      _guard(() => storage.write(key: key, value: token));

  @override
  Future<void> delete() => _guard(() => storage.delete(key: key));

  /// Platform errors may echo the arguments of the failed call (the token),
  /// so they are replaced rather than wrapped.
  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on Object {
      throw const TokenStoreUnavailableException();
    }
  }
}

/// Keeps the token in memory only. For tests.
final class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.token]);

  String? token;

  /// When true, every call throws [TokenStoreUnavailableException].
  bool unavailable = false;

  @override
  Future<String?> read() async {
    if (unavailable) throw const TokenStoreUnavailableException();
    return token;
  }

  @override
  Future<void> write(String token) async {
    if (unavailable) throw const TokenStoreUnavailableException();
    this.token = token;
  }

  @override
  Future<void> delete() async {
    if (unavailable) throw const TokenStoreUnavailableException();
    token = null;
  }
}
