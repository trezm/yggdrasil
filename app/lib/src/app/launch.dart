/// Command-line arguments: what to open at start-up.
library;

import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../session/github_host.dart';
import '../session/review_spec.dart';

/// Usage text for `--help` and argument errors.
const launchUsage = '''
Usage:
  yggdrasil                                     open the home screen
  yggdrasil <pr-url | owner/repo#n> [--repo <clone>]
                                                review a pull request
  yggdrasil --repo <path> [--base <rev>] [--head <rev>]
                                                review a local range
  yggdrasil <entire-change-url>                 review an Entire Change
  yggdrasil --sample                            open the demo review''';

/// What the arguments ask for.
sealed class LaunchRequest {
  const LaunchRequest();
}

/// Show the home screen.
final class LaunchHome extends LaunchRequest {
  const LaunchHome();
}

/// Print [launchUsage] and exit successfully.
final class LaunchHelp extends LaunchRequest {
  const LaunchHelp();
}

/// Open [spec] directly.
final class LaunchReview extends LaunchRequest {
  const LaunchReview(this.spec);
  final ReviewSpec spec;
}

/// Open a local range once the repository's defaults are known.
final class LaunchLocal extends LaunchRequest {
  const LaunchLocal(this.repoPath, {this.base, this.head});
  final String repoPath;
  final String? base;
  final String? head;
}

/// The arguments are invalid.
final class LaunchError extends LaunchRequest {
  const LaunchError(this.message, {this.exitCode = 64});
  final String message;

  /// 64 (EX_USAGE) for bad arguments, 66 (EX_NOINPUT) for a missing
  /// repository.
  final int exitCode;
}

/// Parses the command line. Options take their value as the next argument
/// or after `=`.
LaunchRequest parseLaunchArguments(List<String> args) {
  if (args.isEmpty) return const LaunchHome();
  String? repo, base, head, pr;
  var sample = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    final eq = arg.indexOf('=');
    final name = arg.startsWith('--') && eq > 0 ? arg.substring(0, eq) : arg;
    String? value() {
      if (eq > 0 && arg.startsWith('--')) return arg.substring(eq + 1);
      if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
        return args[++i];
      }
      return null;
    }

    switch (name) {
      case '--help' || '-h':
        return const LaunchHelp();
      case '--sample' when eq < 0:
        sample = true;
      case '--repo' || '--base' || '--head':
        final v = value();
        if (v == null || v.isEmpty) {
          return LaunchError('$name needs a value.');
        }
        switch (name) {
          case '--repo':
            repo = v;
          case '--base':
            base = v;
          default:
            head = v;
        }
      default:
        if (arg.startsWith('-')) return LaunchError('Unknown option: $arg');
        if (pr != null) return LaunchError('Unexpected argument: $arg');
        pr = arg;
    }
  }
  if (sample) {
    return repo == null && base == null && head == null && pr == null
        ? const LaunchReview(SampleSpec())
        : const LaunchError(
            '--sample cannot be combined with other arguments.',
          );
  }
  if (pr != null) {
    if (EntireSpec.tryParse(pr) case final spec?) {
      if (repo != null || head != null || base != null) {
        return const LaunchError(
          'An Entire Change URL takes no local Git options.',
        );
      }
      return LaunchReview(spec);
    }
    final ref = PullRequestRef.tryParse(pr);
    if (ref == null) {
      return LaunchError(
        'Not a pull request: $pr (expected a URL or owner/repo#number).',
      );
    }
    if (unsupportedHostMessage(ref.host) case final message?) {
      return LaunchError(message);
    }
    if (base != null || head != null) {
      return const LaunchError(
        '--base and --head apply to local ranges, not pull requests.',
      );
    }
    return LaunchReview(PullRequestSpec(ref, clonePath: repo));
  }
  if (repo != null) return LaunchLocal(repo, base: base, head: head);
  return const LaunchError('--base and --head need --repo <path>.');
}

/// Fills in the defaults of [request] from the repository: its top-level
/// directory, the suggested base and the current branch.
Future<LaunchRequest> resolveLocalLaunch(
  LaunchLocal request, {
  Future<GitRepositoryInfo?> Function(String path) inspect =
      GitRepositoryInfo.inspect,
}) async {
  final info = await inspect(request.repoPath);
  if (info == null) {
    return LaunchError(
      'Not a git repository: ${request.repoPath}',
      exitCode: 66,
    );
  }
  final base = request.base ?? info.defaultBase;
  if (base == null) {
    return const LaunchError(
      'Could not guess the base revision; pass --base <rev>.',
    );
  }
  return LaunchReview(
    LocalRangeSpec(
      repoPath: info.root,
      base: base,
      head: request.head ?? info.currentBranch ?? 'HEAD',
    ),
  );
}
