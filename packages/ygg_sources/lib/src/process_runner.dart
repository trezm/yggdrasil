/// Injectable process execution, so that `git` and `gh` callers are testable.
library;

import 'dart:io';

/// The outcome of a finished process. Output is kept as raw bytes because file
/// contents must not be decoded with a guessed encoding.
final class RunResult {
  const RunResult({
    required this.exitCode,
    this.stdout = const [],
    this.stderr = const [],
  });

  final int exitCode;
  final List<int> stdout;
  final List<int> stderr;
}

/// Runs [executable] with [arguments] to completion.
///
/// Throws [ProcessException] when the executable cannot be started (for
/// example because it is not installed).
typedef ProcessRunner =
    Future<RunResult> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
    });

/// The default [ProcessRunner], backed by [Process.run].
Future<RunResult> runProcess(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final result = await Process.run(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  return RunResult(
    exitCode: result.exitCode,
    stdout: result.stdout as List<int>,
    stderr: result.stderr as List<int>,
  );
}
