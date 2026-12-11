/// Change sets computed from a local git repository.
library;

import 'dart:convert';

import 'package:ygg_core/diff.dart';
import 'package:ygg_core/model.dart';

import '../memo.dart';
import '../process_runner.dart';
import '../text_content.dart';
import 'git_cli.dart';

/// Diffs and file contents at fixed commits of a local repository.
final class GitTreeReader {
  GitTreeReader(this.git);

  final GitCli git;

  /// `git diff -M --unified=3 <base> <head>`, parsed.
  Future<List<FileChange>> diff(String base, String head) async {
    final output = await git.text([
      'diff',
      '-M',
      '--unified=3',
      // GitHub's hunks decide which lines accept review comments, so the
      // user's `diff.algorithm` / `diff.indentHeuristic` must not apply.
      '--diff-algorithm=myers',
      '--indent-heuristic',
      '--inter-hunk-context=0',
      '--no-color',
      '--no-ext-diff',
      '--no-textconv',
      '--no-relative',
      '--src-prefix=a/',
      '--dst-prefix=b/',
      '--ignore-submodules=none',
      base,
      head,
      '--',
    ]);
    return parseGitDiff(output);
  }

  /// The text of [path] at commit [sha]; null when no file exists there, it
  /// is not a regular file or symlink, is binary, or is larger than 2 MB.
  Future<String?> read(String sha, String path) async {
    // `ls-tree -l` gives existence, type and size in one call, without
    // treating a missing path as an error the way `cat-file` does.
    final listing = utf8.decode(
      await git.bytes(['ls-tree', '-l', '-z', '--full-tree', sha, '--', path]),
      allowMalformed: true,
    );
    for (final entry in listing.split('\x00')) {
      final tab = entry.indexOf('\t');
      if (tab < 0 || entry.substring(tab + 1) != path) continue;
      final fields = entry.substring(0, tab).split(RegExp(r'\s+'));
      if (fields.length != 4 || fields[1] != 'blob') return null;
      final size = int.tryParse(fields[3]);
      if (size == null || size > maxTextFileBytes) return null;
      return decodeTextContent(
        await git.bytes(['cat-file', 'blob', fields[2]]),
      );
    }
    return null;
  }
}

/// A [ChangeSource] for two revisions of a local repository, diffed like a
/// pull request: from their merge base to [head].
class LocalGitChangeSource implements ChangeSource {
  LocalGitChangeSource(
    String repoPath, {
    required this.base,
    required this.head,
    ProcessRunner runner = runProcess,
    Map<String, String> environment = const {},
  }) : _git = GitCli(repoPath, runner: runner, environment: environment);

  /// The revision the change is compared against (e.g. `main`).
  final String base;

  /// The revision being reviewed (e.g. `feature/x` or `HEAD`).
  final String head;

  final GitCli _git;
  late final _tree = GitTreeReader(_git);

  late final _commits = AsyncMemo(() async {
    final baseSha = await _git.resolveCommit(base);
    final headSha = await _git.resolveCommit(head);
    final result = await _git.run(
      ['merge-base', baseSha, headSha],
      allowedExitCodes: const {0, 1},
    );
    if (result.exitCode != 0) {
      throw GitException(
        '"$base" and "$head" have no common ancestor',
        command: ['merge-base', baseSha, headSha],
        exitCode: result.exitCode,
      );
    }
    return (mergeBase: utf8.decode(result.stdout).trim(), head: headSha);
  });

  late final _info = AsyncMemo(() async {
    final commits = await _commits();
    final count = int.parse(
      await _git.text([
        'rev-list',
        '--count',
        '${commits.mergeBase}..${commits.head}',
      ]),
    );
    final headCommit = await _git.text([
      'show',
      '-s',
      '--format=%s%x00%an',
      commits.head,
    ]);
    final [subject, author] = headCommit.split('\x00');
    return ChangeSetInfo(
      title: count == 1 ? subject : '$base ← $head',
      author: author.isEmpty ? null : author,
      baseLabel: base,
      headLabel: head,
      baseSha: commits.mergeBase,
      headSha: commits.head,
    );
  });

  /// [ChangeSetInfo.baseSha] is the merge base of [base] and [head]. The
  /// title is the head commit's subject when the range holds one commit,
  /// else `base ← head` (GitHub's order); the author is the head commit's
  /// author.
  @override
  Future<ChangeSetInfo> info() => _info();

  @override
  Future<List<FileChange>> files() async {
    final commits = await _commits();
    return _tree.diff(commits.mergeBase, commits.head);
  }

  @override
  Future<String?> read(String path, DiffSide side) async {
    final commits = await _commits();
    return _tree.read(
      side == DiffSide.base ? commits.mergeBase : commits.head,
      path,
    );
  }
}
