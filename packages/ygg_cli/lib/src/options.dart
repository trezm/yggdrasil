/// Command-line options of `ygg`.
library;

import 'package:args/args.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

/// Exit code for a malformed command line (`EX_USAGE` of sysexits.h).
const exitUsage = 64;

/// Exit code for any other expected failure (not a repository, unknown
/// revision, no token, GitHub error, ...).
const exitFailure = 1;

/// A command line that cannot be run as given. Its [message] is shown to the
/// user together with the usage text.
final class UsageError implements Exception {
  const UsageError(this.message);

  /// What is wrong with the command line.
  final String message;

  @override
  String toString() => message;
}

/// What to analyse: two local revisions or a pull request.
sealed class Target {
  const Target();
}

/// Two revisions of a local repository.
final class LocalTarget extends Target {
  const LocalTarget({this.base, this.head = 'HEAD'});

  /// The revision to compare against; null means the repository's default
  /// base (`GitRepositoryInfo.defaultBase`).
  final String? base;

  /// The revision under review.
  final String head;
}

/// A GitHub pull request.
final class PullRequestTarget extends Target {
  const PullRequestTarget(this.pullRequest);

  /// The pull request from `--pr`.
  final PullRequestRef pullRequest;
}

final class EntireTarget extends Target {
  const EntireTarget(this.change);
  final EntireChangeRef change;
}

/// The parsed command line of `ygg tree`.
final class TreeOptions {
  const TreeOptions({
    required this.target,
    this.repo,
    this.json = false,
    this.edges = false,
    this.stats = false,
    this.noColor = false,
  });

  /// What to analyse.
  final Target target;

  /// `--repo`: the local repository (for a pull request: a clone of it).
  /// Null means the current directory for local revisions, and the GitHub
  /// API only for pull requests.
  final String? repo;

  /// `--json`: print the analysis as JSON instead of text.
  final bool json;

  /// `--edges`: list every call edge after the forest.
  final bool edges;

  /// `--stats`: print counts and per-stage timings.
  final bool stats;

  /// `--no-color`: never emit ANSI escape sequences.
  final bool noColor;
}

/// The parsed command line: either a request for help or a tree command.
sealed class Command {
  const Command();
}

/// `ygg --help`, `ygg help` or `ygg tree --help`.
final class HelpCommand extends Command {
  const HelpCommand();
}

/// `ygg tree ...`.
final class TreeCommand extends Command {
  const TreeCommand(this.options);

  /// The parsed options.
  final TreeOptions options;
}

ArgParser _treeParser() => ArgParser()
  ..addOption(
    'repo',
    valueHelp: 'path',
    help:
        'The git repository (default: the current directory). With --pr, a '
        'clone of the pull request\'s repository to read files from.',
  )
  ..addOption(
    'pr',
    valueHelp: 'url | owner/repo#n',
    help:
        'Analyse a GitHub pull request. The token comes from \$GH_TOKEN or '
        '\$GITHUB_TOKEN for github.com and *.ghe.com, from '
        '\$GH_ENTERPRISE_TOKEN or \$GITHUB_ENTERPRISE_TOKEN for other hosts, '
        'else from `gh auth token --hostname <host>`.',
  )
  ..addFlag('json', negatable: false, help: 'Print a JSON document.')
  ..addFlag(
    'edges',
    negatable: false,
    help: 'List every call edge after the forest.',
  )
  ..addFlag(
    'stats',
    negatable: false,
    help: 'Print counts and per-stage timings.',
  )
  ..addOption(
    'entire',
    valueHelp: 'change-url',
    help: 'Analyse an Entire Change using the signed-in Entire CLI.',
  )
  ..addFlag('no-color', negatable: false, help: 'Never use ANSI colours.')
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

/// The usage text printed by `--help` and after usage errors.
String usage() => '''
Usage:
  ygg tree [options] [<base>] [<head>]
      Call trees of the changes from merge-base(<base>, <head>) to <head>.
      <head> defaults to HEAD, <base> to the repository's default branch.
  ygg tree --pr <url | owner/repo#n> [--repo <clone>] [options]
      Call trees of a GitHub pull request.
  ygg tree --entire <change-url> [options]
      Call trees of an Entire Change.

Options:
${_treeParser().usage}''';

/// Parses [arguments]. Throws [UsageError] when they are malformed.
Command parseCommand(List<String> arguments) {
  if (arguments.isEmpty) throw const UsageError('No command given.');
  final [command, ...rest] = arguments;
  if (command == '--help' || command == '-h' || command == 'help') {
    return const HelpCommand();
  }
  if (command != 'tree') throw UsageError('Unknown command "$command".');

  final ArgResults results;
  try {
    results = _treeParser().parse(rest);
  } on FormatException catch (e) {
    throw UsageError(e.message);
  }
  if (results.flag('help')) return const HelpCommand();

  final positional = results.rest;
  final repo = results.option('repo');
  if (repo != null && repo.isEmpty) {
    throw const UsageError('--repo must not be empty.');
  }
  final Target target;
  final pr = results.option('pr');
  final entire = results.option('entire');
  if (entire != null) {
    if (pr != null || repo != null || positional.isNotEmpty) {
      throw const UsageError(
        '--entire takes a Change URL without --pr, --repo or revisions.',
      );
    }
    final ref = EntireChangeRef.tryParse(entire);
    if (ref == null) throw const UsageError('Expected an Entire Change URL.');
    target = EntireTarget(ref);
  } else if (pr != null) {
    if (positional.isNotEmpty) {
      throw const UsageError('Revisions cannot be combined with --pr.');
    }
    final ref = PullRequestRef.tryParse(pr);
    if (ref == null) {
      throw UsageError(
        'Not a pull request: "$pr" (expected a pull request URL or '
        'owner/repo#number).',
      );
    }
    target = PullRequestTarget(ref);
  } else {
    if (positional.length > 2) {
      throw UsageError(
        'Too many revisions: ${positional.join(' ')} (at most <base> and '
        '<head>).',
      );
    }
    for (final rev in positional) {
      if (rev.isEmpty) throw const UsageError('A revision must not be empty.');
    }
    target = LocalTarget(
      base: positional.elementAtOrNull(0),
      head: positional.elementAtOrNull(1) ?? 'HEAD',
    );
  }
  return TreeCommand(
    TreeOptions(
      target: target,
      repo: repo,
      json: results.flag('json'),
      edges: results.flag('edges'),
      stats: results.flag('stats'),
      noColor: results.flag('no-color'),
    ),
  );
}
