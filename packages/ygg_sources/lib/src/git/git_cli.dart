/// Running `git` with machine-stable output.
library;

import 'dart:convert';
import 'dart:io';

import '../process_runner.dart';

/// A failed `git` invocation, or a repository in an unexpected state.
class GitException implements Exception {
  GitException(
    this.message, {
    List<String>? command,
    String? stderr,
    this.exitCode,
  }) : command = command == null
           ? null
           : [for (final a in command) redactUrlCredentials(a)],
       stderr = stderr == null ? null : redactUrlCredentials(stderr.trim());

  final String message;

  /// The git arguments (without the configuration overrides added by
  /// [GitCli]), with any credentials embedded in URLs removed.
  final List<String>? command;

  /// The process's standard error, with credentials in URLs removed.
  final String? stderr;

  final int? exitCode;

  @override
  String toString() {
    final buffer = StringBuffer(message);
    if (command != null) buffer.write(' (git ${command!.join(' ')})');
    if (stderr != null && stderr!.isNotEmpty) buffer.write(': $stderr');
    return buffer.toString();
  }
}

/// Replaces `user:password@` / `token@` in URLs inside [text] by `***@`.
String redactUrlCredentials(String text) =>
    text.replaceAll(RegExp(r'(?<=://)[^/@\s]+@'), '***@');

/// Runs `git` in one repository.
///
/// Every invocation disables pagers, colour, external diff drivers, textconv
/// filters and user configuration that changes the diff format, and passes
/// `core.quotepath=off`, so that output does not depend on the user's git
/// configuration. Paths given to git are taken literally (no globbing).
class GitCli {
  GitCli(
    this.repoPath, {
    ProcessRunner runner = runProcess,
    this.executable = 'git',
    Map<String, String> environment = const {},
  }) : _runner = runner,
       _environment = {..._stableEnvironment, ...environment};

  /// The repository's working directory (or a directory inside it).
  final String repoPath;
  final String executable;
  final ProcessRunner _runner;
  final Map<String, String> _environment;

  static const _stableEnvironment = {
    'GIT_PAGER': 'cat',
    'GIT_TERMINAL_PROMPT': '0',
    'GIT_LITERAL_PATHSPECS': '1',
    'GIT_NO_REPLACE_OBJECTS': '1',
  };

  static final _stableConfig = [
    '--no-pager',
    for (final setting in [
      'core.quotepath=off',
      'color.ui=never',
      'diff.noprefix=false',
      'diff.mnemonicPrefix=false',
      'diff.suppressBlankEmpty=false',
      'diff.relative=false',
      'log.showSignature=false',
    ]) ...['-c', setting],
  ];

  /// Runs `git <arguments>` and returns its result when the exit code is in
  /// [allowedExitCodes]; throws [GitException] otherwise or when git cannot
  /// be started.
  Future<RunResult> run(
    List<String> arguments, {
    Set<int> allowedExitCodes = const {0},
  }) async {
    final RunResult result;
    try {
      result = await _runner(
        executable,
        [..._stableConfig, ...arguments],
        workingDirectory: repoPath,
        environment: _environment,
      );
    } on ProcessException catch (e) {
      throw GitException('Could not run git: ${e.message}', command: arguments);
    }
    if (!allowedExitCodes.contains(result.exitCode)) {
      throw GitException(
        'git failed with exit code ${result.exitCode}',
        command: arguments,
        stderr: utf8.decode(result.stderr, allowMalformed: true),
        exitCode: result.exitCode,
      );
    }
    return result;
  }

  /// Runs git and returns standard output as raw bytes.
  Future<List<int>> bytes(List<String> arguments) async =>
      (await run(arguments)).stdout;

  /// Runs git and returns standard output decoded as UTF-8 (malformed bytes
  /// are replaced), without the final newline.
  Future<String> text(List<String> arguments) async {
    final out = utf8.decode(await bytes(arguments), allowMalformed: true);
    return out.endsWith('\n') ? out.substring(0, out.length - 1) : out;
  }

  /// The full SHA of the commit [rev] names. Throws [GitException] when it
  /// does not name a commit.
  Future<String> resolveCommit(String rev) async {
    if (rev.isEmpty || rev.startsWith('-')) {
      throw GitException('Not a valid revision: "$rev"');
    }
    final result = await run(
      ['rev-parse', '--verify', '--quiet', '$rev^{commit}'],
      allowedExitCodes: const {0, 1},
    );
    if (result.exitCode != 0) {
      throw GitException(
        'Not a commit: "$rev"',
        command: ['rev-parse', '--verify', '$rev^{commit}'],
        exitCode: result.exitCode,
      );
    }
    return utf8.decode(result.stdout).trim();
  }

  /// Whether the object database contains the commit [sha].
  Future<bool> hasCommit(String sha) async {
    final result = await run(
      ['cat-file', '-e', '$sha^{commit}'],
      allowedExitCodes: const {0, 1, 128},
    );
    return result.exitCode == 0;
  }
}
