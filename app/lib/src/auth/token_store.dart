import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
    this.storage = const FlutterSecureStorage(),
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
