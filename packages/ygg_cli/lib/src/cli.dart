/// Running `ygg` with injectable I/O, so the whole command is testable.
library;

import 'package:http/http.dart' as http;
import 'package:ygg_core/ygg_core.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

import 'json_renderer.dart';
import 'options.dart';
import 'stats.dart';
import 'text_renderer.dart';

/// An expected failure, reported to the user as one line on stderr.
final class CliFailure implements Exception {
  const CliFailure(this.message);

  /// One line, without the `ygg: ` prefix.
  final String message;

  @override
  String toString() => message;
}

/// The `ygg` command with its environment.
final class YggCli {
  /// [environment] is consulted for `NO_COLOR` and the token variables
  /// ([tokenVariables]); [runner] runs `git` and `gh`; [httpClient] creates the
  /// client for the GitHub API (closed after use); [analyzer] creates the
  /// syntax analyzer (a [TreeSitterAnalyzer] by default, disposed after use).
  YggCli({
    required this.out,
    required this.err,
    required this.workingDirectory,
    this.stdoutIsTerminal = false,
    this.environment = const {},
    this.runner = runProcess,
    http.Client Function()? httpClient,
    SyntaxAnalyzer Function()? analyzer,
  }) : _httpClient = httpClient ?? http.Client.new,
       _analyzer = analyzer ?? TreeSitterAnalyzer.new;

  /// Standard output.
  final StringSink out;

  /// Standard error.
  final StringSink err;

  /// The directory used when `--repo` is not given.
  final String workingDirectory;

  /// Whether [out] is a terminal (colours are only used then).
  final bool stdoutIsTerminal;

  /// The process environment (see the constructor).
  final Map<String, String> environment;

  /// Runs `git` and `gh`.
  final ProcessRunner runner;
  final http.Client Function() _httpClient;
  final SyntaxAnalyzer Function() _analyzer;

  /// Runs `ygg` with [arguments] and returns the exit code: 0 on success,
  /// [exitUsage] for a malformed command line, [exitFailure] for expected
  /// failures. Unexpected errors propagate.
  Future<int> run(List<String> arguments) async {
    final Command command;
    try {
      command = parseCommand(arguments);
    } on UsageError catch (e) {
      err
        ..writeln('ygg: ${e.message}')
        ..writeln()
        ..writeln(usage());
      return exitUsage;
    }
    switch (command) {
      case HelpCommand():
        out.writeln(usage());
        return 0;
      case TreeCommand(:final options):
        try {
          await _tree(options);
          return 0;
        } on CliFailure catch (e) {
          err.writeln('ygg: ${e.message}');
        } on GitException catch (e) {
          err.writeln('ygg: ${_gitMessage(e)}');
        } on EntireException catch (e) {
          err.writeln('ygg: $e');
        } on GitHubException catch (e) {
          err.writeln('ygg: $e');
        }
        return exitFailure;
    }
  }

  Future<void> _tree(TreeOptions options) async {
    final client = options.target is! LocalTarget ? _httpClient() : null;
    final analyzer = _analyzer();
    try {
      final source = await _source(options, client);
      final watch = Stopwatch()..start();
      final timer = StageTimer(() => watch.elapsed);
      final analysis = await analyzeChangeSet(
        source: source,
        analyzer: analyzer,
        onProgress: timer.onProgress,
      );
      final timings = timer.finish();
      final counts = options.stats ? AnalysisCounts.of(analysis) : null;
      if (options.json) {
        out.write(renderJson(analysis, counts: counts, timings: timings));
      } else {
        final noColor = environment['NO_COLOR']?.isNotEmpty ?? false;
        out.write(
          TextRenderer(
            color: stdoutIsTerminal && !noColor && !options.noColor,
            edges: options.edges,
            counts: counts,
            timings: timings,
          ).render(analysis),
        );
      }
    } finally {
      client?.close();
      if (analyzer is TreeSitterAnalyzer) analyzer.dispose();
    }
  }

  Future<ChangeSource> _source(TreeOptions options, http.Client? client) async {
    switch (options.target) {
      case EntireTarget(:final change):
        return EntireChangeSource(
          client!,
          change,
          cli: EntireCli(runner: runner),
        );
      case LocalTarget(:final base, :final head):
        final repo = await _repository(options.repo ?? workingDirectory);
        final baseRev = base ?? repo.defaultBase;
        if (baseRev == null) {
          throw const CliFailure(
            'No <base> given and no default branch to compare against '
            '(origin/HEAD, main, master or develop). Name the base revision.',
          );
        }
        return LocalGitChangeSource(
          repo.root,
          base: baseRev,
          head: head,
          runner: runner,
        );
      case PullRequestTarget(:final pullRequest):
        final token = await _token(pullRequest.host);
        final api = GitHubApi(
          client: client!,
          token: token,
          host: pullRequest.host,
          userAgent: 'yggdrasil-cli',
        );
        final repoPath = options.repo;
        if (repoPath == null) return GitHubChangeSource(api, pullRequest);
        final repo = await _repository(repoPath);
        return ClonedPullRequestSource(
          api,
          pullRequest,
          repo.root,
          runner: runner,
        );
    }
  }

  Future<GitRepositoryInfo> _repository(String path) async {
    final repo = await GitRepositoryInfo.inspect(path, runner: runner);
    if (repo == null) throw CliFailure('Not a git repository: $path');
    return repo;
  }

  /// The token for [host], following gh's rule so that a token is never sent
  /// to a host it was not meant for: [tokenVariables] for [host] in order,
  /// else `gh auth token --hostname <host>`.
  Future<String> _token(String host) async {
    final names = tokenVariables(host);
    for (final name in names) {
      final value = environment[name]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    final token = await GhCli(runner: runner).token(host: host);
    if (token != null) return token;
    throw CliFailure(
      'No GitHub token for $host: set ${names.join(' or ')}, or log in '
      'with `gh auth login --hostname $host`.',
    );
  }

  static String _gitMessage(GitException e) {
    final stderr = e.stderr;
    return stderr == null || stderr.isEmpty
        ? e.message
        : '${e.message}: $stderr';
  }
}

/// The environment variables that may hold the token for [host], as gh reads
/// them: `GH_TOKEN` and `GITHUB_TOKEN` only for github.com and GitHub
/// Enterprise Cloud (`*.ghe.com`); `GH_ENTERPRISE_TOKEN` and
/// `GITHUB_ENTERPRISE_TOKEN` for every other host.
List<String> tokenVariables(String host) {
  final h = host.toLowerCase();
  return h == 'github.com' || h.endsWith('.ghe.com')
      ? const ['GH_TOKEN', 'GITHUB_TOKEN']
      : const ['GH_ENTERPRISE_TOKEN', 'GITHUB_ENTERPRISE_TOKEN'];
}
