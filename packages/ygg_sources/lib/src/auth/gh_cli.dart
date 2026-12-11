/// Reads the token of a logged-in GitHub CLI.
library;

import 'dart:convert';
import 'dart:io';

import '../process_runner.dart';

/// Access to the GitHub CLI (`gh`).
class GhCli {
  GhCli({ProcessRunner runner = runProcess, this.executable = 'gh'})
    : _runner = runner;

  final ProcessRunner _runner;

  /// The `gh` executable to run.
  final String executable;

  /// The token `gh` is logged in with for [host], from
  /// `gh auth token --hostname <host>`. Null when `gh` is not installed, not
  /// logged in to that host, or fails for any other reason.
  Future<String?> token({String host = 'github.com'}) async {
    final RunResult result;
    try {
      result = await _runner(
        executable,
        ['auth', 'token', '--hostname', host],
        environment: const {'GH_PROMPT_DISABLED': '1', 'NO_COLOR': '1'},
      );
    } on ProcessException {
      return null;
    }
    if (result.exitCode != 0) return null;
    final token = utf8.decode(result.stdout, allowMalformed: true).trim();
    return token.isEmpty || token.contains(RegExp(r'\s')) ? null : token;
  }
}
