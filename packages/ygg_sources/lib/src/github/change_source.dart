/// A pull request read entirely through the GitHub REST API.
library;

import 'package:ygg_core/diff.dart';
import 'package:ygg_core/model.dart';

import '../memo.dart';
import '../object_id.dart';
import '../text_content.dart';
import 'api.dart';
import 'exceptions.dart';
import 'json.dart';

/// The `/repos/{owner}/{repo}` prefix of [ref], percent-encoded.
String repoApiPath(PullRequestRef ref) =>
    encodePath(['repos', ref.owner, ref.repo]);

/// Throws [ArgumentError] when [ref] lives on another host than [api].
void checkSameHost(GitHubApi api, PullRequestRef ref) {
  if (api.host != ref.host.toLowerCase()) {
    throw ArgumentError.value(
      ref,
      'pullRequest',
      'is on ${ref.host}, but the API client is for ${api.host}',
    );
  }
}

/// A [ChangeSource] for a GitHub pull request, using only the REST API.
///
/// The diff is taken from `pulls/{n}/files`; file contents come from the
/// contents API of the base repository at the merge base and at the head
/// commit (commits of fork heads are reachable there by SHA).
class GitHubChangeSource implements ChangeSource {
  /// Throws [ArgumentError] when [pullRequest] is not on [api]'s host.
  GitHubChangeSource(this.api, this.pullRequest) {
    checkSameHost(api, pullRequest);
  }

  final GitHubApi api;
  final PullRequestRef pullRequest;

  late final _info = AsyncMemo(_loadInfo);

  String get _repo => repoApiPath(pullRequest);

  /// Pull request metadata. [ChangeSetInfo.baseSha] is the merge base of the
  /// base branch and the head, as computed by the compare API.
  ///
  /// The result is cached; a failed attempt is not.
  @override
  Future<ChangeSetInfo> info() => _info();

  Future<ChangeSetInfo> _loadInfo() async {
    final pr = Json.of(
      await api.getJson('$_repo/pulls/${pullRequest.number}'),
      'pull request',
    );
    final base = pr.object('base');
    final head = pr.object('head');
    final baseTip = base.string('sha');
    final headSha = head.string('sha');
    final compare = Json.of(
      await api.getJson(
        '$_repo/compare/${Uri.encodeComponent(baseTip)}...'
        '${Uri.encodeComponent(headSha)}',
        // Only `merge_base_commit` is needed; keep the commit list small.
        query: {'per_page': '1'},
      ),
      'comparison',
    );
    final mergeBase = compare.object('merge_base_commit').string('sha');
    // These SHAs end up as git arguments in ClonedPullRequestSource; an
    // untrusted host must not be able to smuggle options or rev expressions.
    for (final (name, sha) in [
      ('base.sha', baseTip),
      ('head.sha', headSha),
      ('merge_base_commit.sha', mergeBase),
    ]) {
      if (!isObjectId(sha)) {
        throw GitHubException(
          message: 'Unexpected response from GitHub: $name is not a commit id',
        );
      }
    }
    final headLabel = head.optString('label');
    return ChangeSetInfo(
      title: pr.string('title'),
      description: pr.optString('body') ?? '',
      author: pr.optObject('user')?.optString('login'),
      baseLabel: base.string('ref'),
      headLabel: headLabel == null || headLabel.isEmpty
          ? head.string('ref')
          : headLabel,
      baseSha: mergeBase,
      headSha: headSha,
      url: pr.optString('html_url'),
      pullRequest: pullRequest,
      isDraft: pr.flag('draft'),
      state: pr.flag('merged') ? 'merged' : pr.string('state'),
    );
  }

  /// The changed files with hunks parsed from GitHub's `patch` field.
  ///
  /// GitHub omits `patch` for binary files, but also for empty files, pure
  /// renames, mode-only changes and diffs too large to render, and the
  /// payload carries no field that tells these apart. Such files therefore
  /// get no hunks and [FileChange.isBinary] stays false; binary content is
  /// detected by [read], which returns null for it.
  @override
  Future<List<FileChange>> files() async {
    final items = await api.getPaginated(
      '$_repo/pulls/${pullRequest.number}/files',
    );
    return [
      for (final file in Json.list(items, 'pull request files'))
        ?_fileChange(file),
    ];
  }

  static FileChange? _fileChange(Json file) {
    final status = switch (file.string('status')) {
      'added' => FileStatus.added,
      'removed' => FileStatus.removed,
      'modified' || 'changed' => FileStatus.modified,
      'renamed' => FileStatus.renamed,
      'copied' => FileStatus.copied,
      'unchanged' => null,
      final other => throw GitHubException(
        message: 'Unknown file status "$other" from GitHub',
      ),
    };
    if (status == null) return null;
    final patch = file.optString('patch');
    final previous = file.optString('previous_filename');
    return FileChange(
      path: file.string('filename'),
      previousPath: status == FileStatus.renamed || status == FileStatus.copied
          ? previous
          : null,
      status: status,
      hunks: patch == null || patch.isEmpty ? const [] : parsePatch(patch),
      additions: file.optInt('additions') ?? 0,
      deletions: file.optInt('deletions') ?? 0,
    );
  }

  /// The text of [path] at the merge base ([DiffSide.base]) or the head
  /// commit, read from the base repository. Null when the file does not exist
  /// there, is binary, or is larger than 2 MB.
  @override
  Future<String?> read(String path, DiffSide side) async {
    final info = await this.info();
    final sha = side == DiffSide.base ? info.baseSha : info.headSha;
    try {
      final bytes = await api.getRaw(
        '$_repo/contents${encodePath(path.split('/'))}',
        query: {'ref': sha},
        maxBytes: maxTextFileBytes,
      );
      return bytes == null ? null : decodeTextContent(bytes);
    } on GitHubNotFoundException {
      return null;
    }
  }
}
