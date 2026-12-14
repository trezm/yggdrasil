import 'package:http/http.dart' as http;
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'github_host.dart';
import 'review_spec.dart';

/// Builds the [ChangeSource] of a target. Runs inside the loading isolate, so
/// implementations must be top-level or static functions.
typedef ChangeSourceFactory =
    ChangeSource Function(ReviewTarget target, http.Client client);

/// The production [ChangeSourceFactory]: the GitHub API (or a local clone)
/// for pull requests, git for local ranges.
ChangeSource createChangeSource(ReviewTarget target, http.Client client) {
  switch (target.spec) {
    case PullRequestSpec(:final pullRequest, :final clonePath):
      final api = gitHubApiFor(pullRequest, target.token, client: () => client);
      return clonePath == null
          ? GitHubChangeSource(api, pullRequest)
          : ClonedPullRequestSource(api, pullRequest, clonePath);
    case LocalRangeSpec(:final repoPath, :final base, :final head):
      return LocalGitChangeSource(repoPath, base: base, head: head);
    case EntireSpec(:final change):
      return EntireChangeSource(client, change);
    case SampleSpec():
      throw ArgumentError.value(target, 'target', 'has no change source');
  }
}
