/// Where a set of changes comes from (a pull request, or two local git refs).
library;

import 'diff.dart';

/// `owner/repo#number` on a GitHub host.
final class PullRequestRef {
  const PullRequestRef({
    required this.owner,
    required this.repo,
    required this.number,
    this.host = 'github.com',
  });

  final String host;
  final String owner;
  final String repo;
  final int number;

  /// Parses `https://github.com/o/r/pull/12[/...]`, `o/r#12` and `o/r/12`.
  /// Returns null when [input] is none of these.
  static PullRequestRef? tryParse(String input) {
    final text = input.trim();
    final url = RegExp(
      r'^(?:https?://)?([^/\s]+)/([^/\s]+)/([^/\s]+)/pull/(\d+)(?:[/?#].*)?$',
    ).firstMatch(text);
    if (url != null) {
      return PullRequestRef(
        host: url.group(1)!,
        owner: url.group(2)!,
        repo: url.group(3)!,
        number: int.parse(url.group(4)!),
      );
    }
    final short = RegExp(r'^([\w.-]+)/([\w.-]+)[#/](\d+)$').firstMatch(text);
    if (short != null) {
      return PullRequestRef(
        owner: short.group(1)!,
        repo: short.group(2)!,
        number: int.parse(short.group(3)!),
      );
    }
    return null;
  }

  String get slug => '$owner/$repo';

  @override
  bool operator ==(Object other) =>
      other is PullRequestRef &&
      other.host == host &&
      other.owner == owner &&
      other.repo == repo &&
      other.number == number;

  @override
  int get hashCode => Object.hash(host, owner, repo, number);

  @override
  String toString() => '$owner/$repo#$number';
}

/// Descriptive data about the change set under review.
final class ChangeSetInfo {
  const ChangeSetInfo({
    required this.title,
    required this.baseSha,
    required this.headSha,
    this.description = '',
    this.author,
    this.baseLabel = '',
    this.headLabel = '',
    this.url,
    this.pullRequest,
    this.isDraft = false,
    this.approvalRestriction,
    this.requestChangesRestriction,
    this.state,
  });

  final String title;
  final String description;
  final String? author;

  /// Branch / ref names for display, e.g. `main` and `feature/x`.
  final String baseLabel;
  final String headLabel;

  /// The commit the diff is computed AGAINST, i.e. the merge base of the base
  /// branch and head. Base-side line numbers and file contents refer to this
  /// commit.
  final String baseSha;

  /// The commit being reviewed. Reviews are submitted against this commit.
  final String headSha;

  final String? url;

  /// Null for local (non pull request) change sets.
  final PullRequestRef? pullRequest;
  final bool isDraft;

  /// Why the host will not currently accept approval from this user.
  final String? approvalRestriction;

  /// A decision may be blocked independently of an existing approval.
  final String? requestChangesRestriction;

  /// `open`, `closed`, `merged`; null for local change sets.
  final String? state;
}

/// Provides the diff and file contents of a change set.
abstract interface class ChangeSource {
  Future<ChangeSetInfo> info();

  /// All changed files with their hunks.
  Future<List<FileChange>> files();

  /// Text of [path] on [side] (use [FileChange.pathOn] for the right path).
  /// Null when the file does not exist there, is binary, or is too large.
  Future<String?> read(String path, DiffSide side);
}
