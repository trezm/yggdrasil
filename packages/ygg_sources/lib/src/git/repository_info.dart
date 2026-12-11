/// Read-only facts about a local repository, for choosing what to review.
library;

import 'dart:convert';

import '../process_runner.dart';
import 'git_cli.dart';

/// The work tree, branches and a suggested base of a local repository.
final class GitRepositoryInfo {
  const GitRepositoryInfo({
    required this.root,
    required this.branches,
    this.currentBranch,
    this.defaultBase,
  });

  /// Top-level directory of the work tree (`git rev-parse --show-toplevel`).
  final String root;

  /// The checked-out branch; null when HEAD is detached.
  final String? currentBranch;

  /// Best guess for the revision to compare against: `origin/<name>` when
  /// `refs/remotes/origin/HEAD` points to an existing branch, else the first
  /// existing local branch of `main`, `master`, `develop` that is not the
  /// current branch, else null.
  final String? defaultBase;

  /// Local branch names: the current branch first, then the others by most
  /// recent commit first.
  final List<String> branches;

  static const _baseCandidates = ['main', 'master', 'develop'];

  /// Inspects the repository containing [path]. Returns null when [path] is
  /// not inside a git work tree (including bare repositories and paths that
  /// do not exist). Changes nothing.
  static Future<GitRepositoryInfo?> inspect(
    String path, {
    ProcessRunner runner = runProcess,
    Map<String, String> environment = const {},
  }) async {
    final RunResult top;
    try {
      top = await GitCli(
        path,
        runner: runner,
        environment: environment,
      ).run(['rev-parse', '--show-toplevel'], allowedExitCodes: const {0, 128});
    } on GitException {
      // git could not be started in [path] (missing directory or no git).
      return null;
    }
    if (top.exitCode != 0) return null;
    final root = _firstLine(top.stdout);
    if (root.isEmpty) return null;

    final git = GitCli(root, runner: runner, environment: environment);
    final head = await git.run(
      ['symbolic-ref', '--quiet', 'HEAD'],
      allowedExitCodes: const {0, 1},
    );
    final headRef = head.exitCode == 0 ? _firstLine(head.stdout) : '';
    final current = headRef.startsWith('refs/heads/')
        ? headRef.substring('refs/heads/'.length)
        : null;

    final listed = await git.text([
      'for-each-ref',
      '--sort=-committerdate',
      '--format=%(refname)',
      'refs/heads/',
    ]);
    final others = [
      for (final ref in listed.split('\n'))
        if (ref.startsWith('refs/heads/') &&
            ref.substring('refs/heads/'.length) != current)
          ref.substring('refs/heads/'.length),
    ];
    // An unborn current branch (no commits yet) is not listed by
    // for-each-ref but is still the current branch.
    final branches = [?current, ...others];

    return GitRepositoryInfo(
      root: root,
      currentBranch: current,
      branches: branches,
      defaultBase:
          await _originHead(git) ??
          _baseCandidates
              .where((name) => name != current && others.contains(name))
              .firstOrNull,
    );
  }

  static Future<String?> _originHead(GitCli git) async {
    final result = await git.run(
      ['symbolic-ref', '--quiet', 'refs/remotes/origin/HEAD'],
      allowedExitCodes: const {0, 1, 128},
    );
    if (result.exitCode != 0) return null;
    final target = _firstLine(result.stdout);
    if (!target.startsWith('refs/remotes/origin/')) return null;
    final exists = await git.run(
      ['rev-parse', '--verify', '--quiet', '$target^{commit}'],
      allowedExitCodes: const {0, 1},
    );
    return exists.exitCode == 0
        ? target.substring('refs/remotes/'.length)
        : null;
  }

  static String _firstLine(List<int> bytes) =>
      const LineSplitter().convert(utf8.decode(bytes)).firstOrNull ?? '';
}
