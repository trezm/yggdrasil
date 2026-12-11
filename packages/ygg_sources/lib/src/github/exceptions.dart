/// Typed errors of the GitHub REST API.
library;

/// A failed GitHub API request.
///
/// [toString] is meant to be shown to the user. It never contains the access
/// token: request URLs and response bodies of the REST API do not carry it.
class GitHubException implements Exception {
  GitHubException({
    required this.message,
    this.statusCode,
    this.method,
    this.path,
    this.errors = const [],
    this.documentationUrl,
  });

  /// HTTP status, or null when no response was received (network failure).
  final int? statusCode;

  /// GitHub's `message` field, or a description of the failure.
  final String message;

  /// Human-readable entries of GitHub's `errors` array.
  final List<String> errors;

  final String? documentationUrl;

  /// HTTP method and path (without host or query) of the failed request.
  final String? method;
  final String? path;

  String get _kind => 'GitHub request failed';

  @override
  String toString() {
    final buffer = StringBuffer(_kind);
    if (statusCode != null) buffer.write(' (HTTP $statusCode)');
    buffer.write(': $message');
    if (errors.isNotEmpty) buffer.write(' — ${errors.join('; ')}');
    if (method != null && path != null) buffer.write(' [$method $path]');
    return buffer.toString();
  }
}

/// HTTP 401: the token is missing, invalid, expired or revoked.
class GitHubAuthException extends GitHubException {
  GitHubAuthException({
    required super.message,
    super.statusCode = 401,
    super.method,
    super.path,
    super.errors,
    super.documentationUrl,
  });

  @override
  String get _kind => 'GitHub authentication failed';
}

/// HTTP 404. GitHub also answers 404 (not 403) for private resources the
/// token cannot see.
class GitHubNotFoundException extends GitHubException {
  GitHubNotFoundException({
    required super.message,
    super.statusCode = 404,
    super.method,
    super.path,
    super.errors,
    super.documentationUrl,
  });

  @override
  String get _kind => 'Not found on GitHub (or no access)';
}

/// HTTP 403/429 caused by a primary or secondary rate limit.
class GitHubRateLimitException extends GitHubException {
  GitHubRateLimitException({
    required super.message,
    required super.statusCode,
    this.resetAt,
    super.method,
    super.path,
    super.errors,
    super.documentationUrl,
  });

  /// When the request may be retried: from `retry-after` if present, else
  /// from `x-ratelimit-reset`. Null when GitHub sent neither.
  final DateTime? resetAt;

  @override
  String get _kind => 'GitHub rate limit exceeded';

  @override
  String toString() {
    final base = super.toString();
    if (resetAt == null) return base;
    return '$base; retry after ${resetAt!.toLocal().toIso8601String()}';
  }
}

/// HTTP 422: GitHub rejected the request content (for example a review
/// comment on a line that is not part of the diff).
class GitHubValidationException extends GitHubException {
  GitHubValidationException({
    required super.message,
    super.statusCode = 422,
    super.method,
    super.path,
    super.errors,
    super.documentationUrl,
  });

  @override
  String get _kind => 'GitHub rejected the request';
}
