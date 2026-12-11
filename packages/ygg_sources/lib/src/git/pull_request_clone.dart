/// The pull request fast path: metadata from GitHub, files from a local clone.
library;

import 'package:ygg_core/model.dart';

import '../github/api.dart';
import '../github/change_source.dart';
import '../memo.dart';
import '../object_id.dart';
import '../process_runner.dart';
import 'git_cli.dart';
import 'local_change_source.dart';

/// A git remote that points at a GitHub repository.
final class GitHubRemote {
  const GitHubRemote({
    required this.name,
    required this.host,
    required this.owner,
    required this.repo,
  });

  /// The remote's name in the local repository, e.g. `origin`.
  final String name;

  /// Web host, lower-cased, e.g. `github.com`.
  final String host;
  final String owner;
  final String repo;

  /// Whether this remote is the repository of [pullRequest] (host, owner and
  /// repository compared case-insensitively, as GitHub does).
  bool matches(PullRequestRef pullRequest) =>
      host == pullRequest.host.toLowerCase() &&
      owner.toLowerCase() == pullRequest.owner.toLowerCase() &&
      repo.toLowerCase() == pullRequest.repo.toLowerCase();

  static final _urlForm = RegExp(
    r'^(?:https?|ssh|git|git\+ssh|ssh\+git)://(?:[^@/]*@)?([^/:@]+)(?::\d*)?'
    r'/([^/]+)/([^/]+?)(?:\.git)?/?$',
    caseSensitive: false,
  );
  static final _scpForm = RegExp(
    r'^(?:[^@/:]+@)?([^/:@]+):/?([^/]+)/([^/]+?)(?:\.git)?/?$',
  );

  /// Parses a remote URL of the forms `https://host/o/r(.git)`,
  /// `git@host:o/r(.git)` and `ssh://git@host(:port)/o/r(.git)`. Returns null
  /// for anything else (including local paths). `ssh.github.com` (SSH over
  /// port 443) is reported as `github.com`.
  static GitHubRemote? parseUrl(String url, {String name = ''}) {
    final text = url.trim();
    final match = text.contains('://')
        ? _urlForm.firstMatch(text)
        : _scpForm.firstMatch(text);
    // A one-letter "host" is a Windows drive letter (`C:/src/repo`).
    if (match == null || match.group(1)!.length < 2) return null;
    var host = match.group(1)!.toLowerCase();
    if (host == 'ssh.github.com') host = 'github.com';
    return GitHubRemote(
      name: name,
      host: host,
      owner: match.group(2)!,
      repo: match.group(3)!,
    );
  }

  /// The remote of the repository at [repoPath] to fetch pull requests from:
  /// `upstream` if it parses, else `origin`, else the first other remote that
  /// parses. With [matching], only a remote of that pull request's
  /// repository qualifies. Null when there is none.
  static Future<GitHubRemote?> detect(
    String repoPath, {
    PullRequestRef? matching,
    ProcessRunner runner = runProcess,
    Map<String, String> environment = const {},
  }) async {
    final git = GitCli(repoPath, runner: runner, environment: environment);
    final listed = await git.text(['remote']);
    final names = listed.split('\n').where((n) => n.isNotEmpty).toList();
    names.sort((a, b) => _rank(a).compareTo(_rank(b)));
    for (final name in names) {
      // The URL after `insteadOf` rewriting resolves shorthands such as
      // `gh:o/r`; the configured URL still names the GitHub repository when a
      // rewrite points somewhere else (a mirror or a local path).
      final urls = {
        await git.text(['remote', 'get-url', name]),
        ...(await git.text([
          'config',
          '--get-all',
          'remote.$name.url',
        ])).split('\n'),
      };
      for (final url in urls) {
        final remote = parseUrl(url, name: name);
        if (remote == null) continue;
        if (matching != null && !remote.matches(matching)) continue;
        return remote;
      }
    }
    return null;
  }

  static int _rank(String name) => switch (name) {
    'upstream' => 0,
    'origin' => 1,
    _ => 2,
  };

  @override
  String toString() => '$name ($host/$owner/$repo)';
}

/// The local ref a pull request's head is fetched into.
String pullRequestRef(int number) => 'refs/yggdrasil/pr/$number';

/// Fetches `pull/<number>/head` from [remote] into `refs/yggdrasil/pr/<n>`
/// and makes sure the commit [baseSha] is present, fetching it by SHA if
/// necessary. Returns the SHA of the fetched head.
///
/// Throws [ArgumentError] when [baseSha] is not a full hexadecimal object id,
/// [number] is not positive, or the remote name could be read as an option.
Future<String> fetchPullRequest(
  String repoPath,
  GitHubRemote remote,
  int number,
  String baseSha, {
  ProcessRunner runner = runProcess,
  Map<String, String> environment = const {},
}) async {
  if (!isObjectId(baseSha)) {
    throw ArgumentError.value(baseSha, 'baseSha', 'is not a full object id');
  }
  if (number < 1) {
    throw ArgumentError.value(number, 'number', 'must be positive');
  }
  if (remote.name.isEmpty || remote.name.startsWith('-')) {
    throw ArgumentError.value(remote.name, 'remote', 'is not a remote name');
  }
  final git = GitCli(repoPath, runner: runner, environment: environment);
  final target = pullRequestRef(number);
  await git.run([
    'fetch',
    '--quiet',
    '--no-tags',
    '--no-recurse-submodules',
    '--no-write-fetch-head',
    remote.name,
    '+refs/pull/$number/head:$target',
  ]);
  if (!await git.hasCommit(baseSha)) {
    await git.run([
      'fetch',
      '--quiet',
      '--no-tags',
      '--no-recurse-submodules',
      '--no-write-fetch-head',
      remote.name,
      baseSha,
    ]);
    if (!await git.hasCommit(baseSha)) {
      throw GitException(
        'Commit $baseSha is not available from remote "${remote.name}"',
      );
    }
  }
  return git.resolveCommit(target);
}

/// The pull request head in the local clone is not the commit GitHub reports
/// (usually because the pull request was pushed to in between).
class PullRequestHeadMismatchException extends GitException {
  PullRequestHeadMismatchException({
    required this.expected,
    required this.actual,
    required String remote,
  }) : super(
         'The pull request head fetched from "$remote" is $actual, but GitHub '
         'reports $expected. The pull request was probably updated; reload '
         'it.',
       );

  /// The head SHA reported by the GitHub API.
  final String expected;

  /// The head SHA that was fetched.
  final String actual;
}

/// A pull request whose metadata comes from the GitHub API (as in
/// [GitHubChangeSource], including the merge base) while [files] and [read]
/// use a local clone at exactly the API's merge base and head commits.
class ClonedPullRequestSource implements ChangeSource {
  /// When [remote] is null it is detected among the clone's remotes as the
  /// one pointing at [pullRequest]'s repository.
  ///
  /// The metadata is fetched once; if the pull request is pushed to after
  /// that, [files] and [read] throw [PullRequestHeadMismatchException] and a
  /// new source must be created.
  ClonedPullRequestSource(
    GitHubApi api,
    this.pullRequest,
    this.repoPath, {
    this.remote,
    ProcessRunner runner = runProcess,
    Map<String, String> environment = const {},
  }) : _github = GitHubChangeSource(api, pullRequest),
       _runner = runner,
       _environment = environment,
       _tree = GitTreeReader(
         GitCli(repoPath, runner: runner, environment: environment),
       );

  final PullRequestRef pullRequest;
  final String repoPath;
  final GitHubRemote? remote;

  final GitHubChangeSource _github;
  final ProcessRunner _runner;
  final Map<String, String> _environment;
  final GitTreeReader _tree;

  late final _prepared = AsyncMemo(() async {
    final info = await _github.info();
    final source =
        remote ??
        await GitHubRemote.detect(
          repoPath,
          matching: pullRequest,
          runner: _runner,
          environment: _environment,
        );
    if (source == null) {
      throw GitException(
        'No remote of $repoPath points to '
        '${pullRequest.host}/${pullRequest.slug}',
      );
    }
    final head = await fetchPullRequest(
      repoPath,
      source,
      pullRequest.number,
      info.baseSha,
      runner: _runner,
      environment: _environment,
    );
    if (head != info.headSha) {
      throw PullRequestHeadMismatchException(
        expected: info.headSha,
        actual: head,
        remote: source.name,
      );
    }
    return info;
  });

  @override
  Future<ChangeSetInfo> info() => _github.info();

  /// Fetches the pull request (once) and diffs merge base → head locally.
  @override
  Future<List<FileChange>> files() async {
    final info = await _prepared();
    return _tree.diff(info.baseSha, info.headSha);
  }

  @override
  Future<String?> read(String path, DiffSide side) async {
    final info = await _prepared();
    return _tree.read(
      side == DiffSide.base ? info.baseSha : info.headSha,
      path,
    );
  }
}
