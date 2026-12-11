import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/app/launch.dart';
import 'package:yggdrasil/src/session/review_spec.dart';

void main() {
  ReviewSpec? spec(List<String> args) =>
      (parseLaunchArguments(args) as LaunchReview).spec;

  test('no arguments open the home screen', () {
    expect(parseLaunchArguments([]), isA<LaunchHome>());
    expect(parseLaunchArguments(['--help']), isA<LaunchHelp>());
  });

  test('pull requests, with an optional clone', () {
    const ref = PullRequestRef(owner: 'o', repo: 'r', number: 5);
    expect(spec(['o/r#5']), const PullRequestSpec(ref));
    expect(
      spec(['https://github.com/o/r/pull/5', '--repo', '/src/r']),
      const PullRequestSpec(ref, clonePath: '/src/r'),
    );
    expect(
      spec(['--repo=/src/r', 'o/r#5']),
      const PullRequestSpec(ref, clonePath: '/src/r'),
    );
  });

  test('local ranges and the sample', () {
    final local =
        parseLaunchArguments(['--repo', '/x', '--base', 'v1', '--head=v2'])
            as LaunchLocal;
    expect((local.repoPath, local.base, local.head), ('/x', 'v1', 'v2'));
    final defaults = parseLaunchArguments(['--repo', '/x']) as LaunchLocal;
    expect((defaults.base, defaults.head), (null, null));
    expect(spec(['--sample']), const SampleSpec());
  });

  test('bad arguments are errors with exit code 64', () {
    for (final args in [
      ['--frobnicate'],
      ['o/r'],
      ['o/r#1', 'o/r#2'],
      ['--repo'],
      ['--base', 'main'],
      ['o/r#1', '--base', 'main'],
      ['--sample', '--repo', '/x'],
    ]) {
      final result = parseLaunchArguments(args);
      expect(result, isA<LaunchError>(), reason: '$args');
      expect((result as LaunchError).exitCode, 64);
    }
  });

  test('local defaults come from the repository', () async {
    Future<GitRepositoryInfo?> inspect(String path) async => path == '/repo/sub'
        ? const GitRepositoryInfo(
            root: '/repo',
            branches: ['feature', 'main'],
            currentBranch: 'feature',
            defaultBase: 'main',
          )
        : null;
    final resolved =
        await resolveLocalLaunch(
              const LaunchLocal('/repo/sub'),
              inspect: inspect,
            )
            as LaunchReview;
    expect(
      resolved.spec,
      const LocalRangeSpec(repoPath: '/repo', base: 'main', head: 'feature'),
    );
    final missing =
        await resolveLocalLaunch(const LaunchLocal('/nope'), inspect: inspect)
            as LaunchError;
    expect(missing.exitCode, 66);
  });

  test('pull requests on hosts other than github.com are refused', () {
    for (final url in [
      'https://github.com.evil.example/o/r/pull/1',
      'https://ghe.example/o/r/pull/1',
    ]) {
      final result = parseLaunchArguments([url]) as LaunchError;
      final host = Uri.parse(url).host;
      expect(
        result.message,
        'Only github.com pull requests are supported; $host is not.',
      );
      expect(result.exitCode, 64);
    }
    expect(spec(['https://GitHub.com/o/r/pull/5']), isA<PullRequestSpec>());
  });
}
