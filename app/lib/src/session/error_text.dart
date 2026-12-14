import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ygg_sources/ygg_sources.dart';

import 'analysis_loader.dart';
import 'github_host.dart';

/// What the user can do about an error.
enum ErrorRemedy {
  /// Trying again may help (network, rate limit, transient git failure).
  retry,

  /// The GitHub token is missing or was rejected.
  signIn,

  /// The input (folder, revision, pull request) is wrong.
  changeInput,
}

/// An error in plain words, with what to do about it.
final class ErrorText {
  const ErrorText(
    this.message, {
    this.details = const [],
    required this.remedy,
  });

  /// One or two sentences for the user.
  final String message;

  /// Verbatim details from the server or tool (e.g. GitHub's `errors`).
  final List<String> details;
  final ErrorRemedy remedy;
}

/// Describes [error] for the user. Never includes a stack trace; [secret]
/// (a token) is removed from every message as a last line of defence.
ErrorText describeError(Object error, {String? secret}) {
  final text = _describe(error);
  // Real tokens are long; scrubbing a short string would mangle the text.
  if (secret == null || secret.length < 8) return text;
  String scrub(String s) => s.replaceAll(secret, '***');
  return ErrorText(
    scrub(text.message),
    details: [for (final d in text.details) scrub(d)],
    remedy: text.remedy,
  );
}

ErrorText _describe(Object error) => switch (error) {
  SignInRequiredException() => ErrorText('$error', remedy: ErrorRemedy.signIn),
  UnsupportedHostException() => ErrorText(
    '$error',
    remedy: ErrorRemedy.changeInput,
  ),
  GitHubAuthException() => const ErrorText(
    'GitHub rejected the sign-in (the token is invalid, expired or was '
    'revoked). Sign in again.',
    remedy: ErrorRemedy.signIn,
  ),
  GitHubNotFoundException() => const ErrorText(
    'Not found on GitHub. Check the pull request, or make sure your account '
    'has access to the repository.',
    remedy: ErrorRemedy.changeInput,
  ),
  GitHubRateLimitException(:final resetAt) => ErrorText(
    resetAt == null
        ? 'GitHub’s rate limit was exceeded. Try again later.'
        : 'GitHub’s rate limit was exceeded. Try again after '
              '${_clock(resetAt.toLocal())}.',
    remedy: ErrorRemedy.retry,
  ),
  GitHubValidationException(:final message, :final errors) => ErrorText(
    'GitHub rejected the request: $message',
    details: errors,
    remedy: ErrorRemedy.changeInput,
  ),
  GitHubException(:final statusCode, :final message, :final errors) =>
    ErrorText(
      statusCode == null
          ? 'Could not reach GitHub. Check your connection and try again. '
                '($message)'
          : 'GitHub answered with an error (HTTP $statusCode): $message',
      details: errors,
      remedy: ErrorRemedy.retry,
    ),
  PullRequestHeadMismatchException() => ErrorText(
    '$error',
    remedy: ErrorRemedy.retry,
  ),
  GitException(:final message, :final stderr) => ErrorText(
    'git failed: $message',
    details: [if (stderr != null && stderr.isNotEmpty) stderr],
    remedy: ErrorRemedy.changeInput,
  ),
  EntireException() => ErrorText('$error', remedy: ErrorRemedy.retry),
  DeviceFlowException() => ErrorText('$error', remedy: ErrorRemedy.retry),
  SocketException(:final message) ||
  http.ClientException(:final message) => ErrorText(
    'Could not reach the server. Check your connection and try again. '
    '($message)',
    remedy: ErrorRemedy.retry,
  ),
  AnalysisCrashedException() => ErrorText('$error', remedy: ErrorRemedy.retry),
  FileSystemException(:final message, :final path) => ErrorText(
    path == null ? message : '$message: $path',
    remedy: ErrorRemedy.retry,
  ),
  _ => ErrorText('Something went wrong: $error', remedy: ErrorRemedy.retry),
};

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
