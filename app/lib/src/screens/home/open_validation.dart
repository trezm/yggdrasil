/// Checks of the home screen's "open" forms. Pure apart from the injected
/// git calls, so they are unit-tested.
library;

import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../../session/github_host.dart';
import '../../session/review_spec.dart';

/// The outcome of checking the pull request form.
final class PullRequestFormCheck {
  const PullRequestFormCheck({this.spec, this.inputError, this.cloneError});

  /// Set when everything is valid.
  final PullRequestSpec? spec;
  final String? inputError;
  final String? cloneError;
}

/// Validates the pull request [input] and the optional [clonePath]: the
/// input must parse and name a github.com pull request, and the folder must
/// be a clone of that repository.
Future<PullRequestFormCheck> checkPullRequestForm({
  required String input,
  required String clonePath,
  required Future<GitHubRemote?> Function(String path, PullRequestRef ref)
  detectRemote,
}) async {
  final ref = PullRequestRef.tryParse(input);
  if (ref == null) {
    return PullRequestFormCheck(
      inputError: input.trim().isEmpty
          ? 'Enter a pull request.'
          : 'Not a pull request. Use a URL like '
                'https://github.com/owner/repo/pull/123 or owner/repo#123.',
    );
  }
  if (unsupportedHostMessage(ref.host) case final message?) {
    return PullRequestFormCheck(inputError: message);
  }
  final path = clonePath.trim();
  if (path.isEmpty) return PullRequestFormCheck(spec: PullRequestSpec(ref));
  final GitHubRemote? remote;
  try {
    remote = await detectRemote(path, ref);
  } on GitException {
    return const PullRequestFormCheck(
      cloneError: 'This folder is not a git repository.',
    );
  }
  if (remote == null) {
    return PullRequestFormCheck(
      cloneError:
          'This folder is not a clone of ${ref.slug}: none of its remotes '
          'points to ${ref.host}/${ref.slug}. Pick another folder or leave '
          'it empty to read the files through the API.',
    );
  }
  return PullRequestFormCheck(spec: PullRequestSpec(ref, clonePath: path));
}

/// Validates a local range: both revisions must name commits.
Future<({LocalRangeSpec? spec, String? baseError, String? headError})>
checkLocalForm({
  required GitRepositoryInfo repository,
  required String base,
  required String head,
  required Future<bool> Function(String repo, String rev) revisionExists,
}) async {
  final b = base.trim();
  final h = head.trim();
  String? check(String rev, String what) =>
      rev.isEmpty ? 'Enter the $what revision.' : null;
  var baseError = check(b, 'base');
  var headError = check(h, 'head');
  if (baseError == null && !await revisionExists(repository.root, b)) {
    baseError = 'No commit named “$b” in this repository.';
  }
  if (headError == null && !await revisionExists(repository.root, h)) {
    headError = 'No commit named “$h” in this repository.';
  }
  if (baseError != null || headError != null) {
    return (spec: null, baseError: baseError, headError: headError);
  }
  return (
    spec: LocalRangeSpec(repoPath: repository.root, base: b, head: h),
    baseError: null,
    headError: null,
  );
}

/// Whether [rev] names a commit in the repository at [repo].
Future<bool> gitRevisionExists(String repo, String rev) async {
  try {
    await GitCli(repo).resolveCommit(rev);
    return true;
  } on GitException {
    return false;
  }
}
