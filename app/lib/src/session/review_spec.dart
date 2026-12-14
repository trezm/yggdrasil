/// What a review is opened on: plain, isolate-sendable data.
library;

import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'github_host.dart';

/// What to review, without credentials. Stored in the recent-reviews list.
sealed class ReviewSpec {
  const ReviewSpec();

  /// Identifies the review's persisted state (drafts, viewed marks, body).
  /// Null when nothing is persisted (the sample).
  String? get storageKey;

  /// Short display name, e.g. `owner/repo #12` or the repository folder.
  String get label;

  Map<String, Object?> toJson();

  /// Parses [toJson] output; null when [json] is not a spec, or is a pull
  /// request on a host other than github.com (stored data is not trusted to
  /// decide where a token goes).
  static ReviewSpec? tryFromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return switch (json['type']) {
        'pullRequest' when !isSupportedHost(json['host']! as String) => null,
        'pullRequest' => PullRequestSpec(
          PullRequestRef(
            host: json['host']! as String,
            owner: json['owner']! as String,
            repo: json['repo']! as String,
            number: json['number']! as int,
          ),
          clonePath: json['clonePath'] as String?,
        ),
        'entire' => EntireSpec.tryParse(json['url'] as String? ?? ''),
        'local' => LocalRangeSpec(
          repoPath: json['repoPath']! as String,
          base: json['base']! as String,
          head: json['head']! as String,
        ),
        'sample' => const SampleSpec(),
        _ => null,
      };
    } on TypeError {
      return null;
    }
  }
}

/// A GitHub pull request, optionally read from a local clone.
final class PullRequestSpec extends ReviewSpec {
  const PullRequestSpec(this.pullRequest, {this.clonePath});

  final PullRequestRef pullRequest;

  /// A local clone of the pull request's repository; when set, files are
  /// read with git instead of the contents API.
  final String? clonePath;

  @override
  String get storageKey =>
      'pr:${pullRequest.host.toLowerCase()}/'
      '${pullRequest.owner.toLowerCase()}/${pullRequest.repo.toLowerCase()}'
      '#${pullRequest.number}';

  @override
  String get label => '${pullRequest.slug} #${pullRequest.number}';

  @override
  Map<String, Object?> toJson() => {
    'type': 'pullRequest',
    'host': pullRequest.host,
    'owner': pullRequest.owner,
    'repo': pullRequest.repo,
    'number': pullRequest.number,
    if (clonePath != null) 'clonePath': clonePath,
  };

  @override
  bool operator ==(Object other) =>
      other is PullRequestSpec &&
      other.pullRequest == pullRequest &&
      other.clonePath == clonePath;

  @override
  int get hashCode => Object.hash(pullRequest, clonePath);
}

/// Only the canonical link is persisted. Resolve its repository and API
/// region from the current Entire CLI account each time it is opened.
final class EntireSpec extends ReviewSpec {
  const EntireSpec(this.change);
  final EntireChangeRef change;
  static EntireSpec? tryParse(String text) {
    final ref = EntireChangeRef.tryParse(text);
    return ref == null ? null : EntireSpec(ref);
  }

  @override
  String get label => 'Entire · ${change.label}';
  @override
  String get storageKey =>
      'entire:${change.project}/${change.repo}#${change.number}';
  @override
  Map<String, Object?> toJson() => {'type': 'entire', 'url': change.url};
  @override
  bool operator ==(Object other) =>
      other is EntireSpec && storageKey == other.storageKey;
  @override
  int get hashCode => storageKey.hashCode;
}

/// Two revisions of a local repository, diffed from their merge base.
final class LocalRangeSpec extends ReviewSpec {
  const LocalRangeSpec({
    required this.repoPath,
    required this.base,
    required this.head,
  });

  /// The repository's top-level directory.
  final String repoPath;
  final String base;
  final String head;

  @override
  String get storageKey => 'local:$repoPath@$base..$head';

  @override
  String get label {
    final parts = repoPath.split(RegExp(r'[/\\]'))
      ..removeWhere((p) => p.isEmpty);
    return parts.isEmpty ? repoPath : parts.last;
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'local',
    'repoPath': repoPath,
    'base': base,
    'head': head,
  };

  @override
  bool operator ==(Object other) =>
      other is LocalRangeSpec &&
      other.repoPath == repoPath &&
      other.base == base &&
      other.head == head;

  @override
  int get hashCode => Object.hash(repoPath, base, head);
}

/// The built-in demo review.
final class SampleSpec extends ReviewSpec {
  const SampleSpec();

  @override
  String? get storageKey => null;

  @override
  String get label => 'Sample review';

  @override
  Map<String, Object?> toJson() => {'type': 'sample'};

  @override
  bool operator ==(Object other) => other is SampleSpec;

  @override
  int get hashCode => (SampleSpec).hashCode;
}

/// A [ReviewSpec] plus the credentials needed to load it. Sent to the
/// loading isolate; never persisted, logged or shown.
final class ReviewTarget {
  const ReviewTarget(this.spec, {this.token});

  final ReviewSpec spec;

  /// GitHub token; required for pull requests.
  final String? token;

  @override
  String toString() => 'ReviewTarget(${spec.label})';
}
