/// Reads the token of a logged-in GitHub CLI.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../process_runner.dart';

/// Safe to report without exposing process output or credentials.
enum GhCliFailure implements Exception { unavailable, accessDenied, timedOut }

/// Access to the GitHub CLI (`gh`).
class GhCli {
  GhCli({
    ProcessRunner runner = runProcess,
    this.executable = 'gh',
    List<String>? fallbackExecutables,
  }) : _runner = runner,
       _fallbackExecutables =
           fallbackExecutables ??
           (Platform.isMacOS && executable == 'gh' ? _macPaths : const []);

  // Finder launches generally have a system-only PATH. These paths match
  // the executable allowances in the macOS runner's sandbox.
  static const _macPaths = [
    '/opt/homebrew/bin/gh',
    '/usr/local/bin/gh',
    '/opt/local/bin/gh',
  ];

  final ProcessRunner _runner;
  final List<String> _fallbackExecutables;

  /// The `gh` executable to run.
  final String executable;

  /// The token `gh` is logged in with for [host], from
  /// `gh auth token --hostname <host>`. Null when `gh` is not installed, not
  /// logged in to that host, or fails for any other reason.
  Future<String?> token({String host = 'github.com'}) async {
    try {
      return await readToken(host: host);
    } on GhCliFailure {
      return null;
    }
  }

  /// As [token], but distinguishes a missing login (null) from a CLI
  /// that could not be run ([GhCliFailure]).
  Future<String?> readToken({String host = 'github.com'}) async {
    var failure = GhCliFailure.unavailable;
    for (final path in [executable, ..._fallbackExecutables]) {
      final RunResult result;
      try {
        result = await _runner(
          path,
          ['auth', 'token', '--hostname', host],
          environment: const {'GH_PROMPT_DISABLED': '1', 'NO_COLOR': '1'},
        ).timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw GhCliFailure.timedOut;
      } on ProcessException catch (e) {
        if (e.errorCode == 1 || e.errorCode == 13) {
          failure = GhCliFailure.accessDenied;
        }
        continue;
      }
      // Once gh starts, respect that installation's account selection.
      // Never try another binary on a sign-in failure.
      if (result.exitCode != 0) return null;
      final token = utf8.decode(result.stdout, allowMalformed: true).trim();
      return token.isEmpty || token.contains(RegExp(r'\s')) ? null : token;
    }
    throw failure;
  }
}
