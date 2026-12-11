/// Checked access to decoded JSON from the GitHub API.
library;

import 'exceptions.dart';

/// A decoded JSON object with typed, checked field access. Malformed payloads
/// become a [GitHubException] instead of a [TypeError].
extension type const Json(Map<String, Object?> _map) {
  /// Casts [value] to a JSON object; throws [GitHubException] otherwise.
  static Json of(Object? value, String what) {
    if (value is Map<String, Object?>) return Json(value);
    throw GitHubException(
      message: 'Unexpected response from GitHub: $what is not an object',
    );
  }

  /// Casts [value] to a list of JSON objects.
  static List<Json> list(Object? value, String what) {
    if (value is! List<Object?>) {
      throw GitHubException(
        message: 'Unexpected response from GitHub: $what is not a list',
      );
    }
    return [for (final item in value) Json.of(item, '$what item')];
  }

  Object? operator [](String key) => _map[key];

  T _typed<T>(String key) {
    final value = _map[key];
    if (value is T) return value;
    throw GitHubException(
      message:
          'Unexpected response from GitHub: field "$key" is '
          '${value == null ? 'missing' : 'not a $T'}',
    );
  }

  String string(String key) => _typed<String>(key);
  String? optString(String key) => _typed<String?>(key);
  int integer(String key) => _typed<int>(key);
  int? optInt(String key) => _typed<int?>(key);
  bool flag(String key, {bool orElse = false}) => _typed<bool?>(key) ?? orElse;
  Json object(String key) => Json.of(_map[key], '"$key"');
  Json? optObject(String key) =>
      _map[key] == null ? null : Json.of(_map[key], '"$key"');

  DateTime dateTime(String key) {
    final text = string(key);
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      throw GitHubException(
        message: 'Unexpected response from GitHub: "$key" is not a date',
      );
    }
    return parsed;
  }
}
