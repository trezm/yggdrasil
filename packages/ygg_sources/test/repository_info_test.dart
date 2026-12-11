import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/temp_repo.dart';

void main() {
  late GitSandbox sandbox;
  late String repo;

  Future<GitRepositoryInfo?> inspect(String path) => GitRepositoryInfo.inspect(
    path,
    environment: {
      ...sandbox.environment,
      // Never discover a repository above the sandbox.
      'GIT_CEILING_DIRECTORIES': sandbox.root,
    },
  );

  String real(String path) => Directory(path).resolveSymbolicLinksSync();

  setUp(() async {
    sandbox = await GitSandbox.create();
    repo = await sandbox.init('repo');
    await sandbox.write('repo', 'f.txt', 'main\n');
    await sandbox.commit('repo', 'Main', date: DateTime.utc(2026, 1, 1));
    await sandbox.git('repo', ['checkout', '-q', '-b', 'feature']);
    await sandbox.write('repo', 'f.txt', 'feature\n');
    await sandbox.commit('repo', 'Feature', date: DateTime.utc(2026, 1, 2));
    await sandbox.git('repo', ['checkout', '-q', '-b', 'develop', 'main']);
    await sandbox.write('repo', 'f.txt', 'develop\n');
    await sandbox.commit('repo', 'Develop', date: DateTime.utc(2026, 1, 3));
    await sandbox.git('repo', ['checkout', '-q', 'feature']);
    await Directory(p.join(repo, 'sub', 'dir')).create(recursive: true);
  });

  test('on a branch, from a subdirectory, without origin/HEAD', () async {
    final info = (await inspect(p.join(repo, 'sub', 'dir')))!;
    expect(real(info.root), real(repo));
    expect(info.currentBranch, 'feature');
    expect(info.branches, ['feature', 'develop', 'main']);
    expect(info.defaultBase, 'main');
  });

  test('never suggests the current branch as base', () async {
    await sandbox.git('repo', ['checkout', '-q', 'main']);
    final info = (await inspect(repo))!;
    expect(info.currentBranch, 'main');
    expect(info.branches, ['main', 'develop', 'feature']);
    expect(info.defaultBase, 'develop');
  });

  test('detached HEAD', () async {
    await sandbox.git('repo', ['checkout', '-q', '--detach', 'feature']);
    final info = (await inspect(repo))!;
    expect(info.currentBranch, isNull);
    expect(info.branches, ['develop', 'feature', 'main']);
    expect(info.defaultBase, 'main');
  });

  test('origin/HEAD present, then dangling', () async {
    await sandbox.git('repo', ['checkout', '-q', 'develop']);
    await sandbox.git('', ['clone', '-q', repo, 'clone']);
    final clone = p.join(sandbox.root, 'clone');
    var info = (await inspect(clone))!;
    expect(info.currentBranch, 'develop');
    expect(info.branches, ['develop']);
    expect(info.defaultBase, 'origin/develop');

    await sandbox.git('clone', [
      'symbolic-ref',
      'refs/remotes/origin/HEAD',
      'refs/remotes/origin/gone',
    ]);
    info = (await inspect(clone))!;
    expect(info.defaultBase, isNull, reason: 'only branch is the current one');
  });

  test('unborn branch in a fresh repository', () async {
    final fresh = await sandbox.init('fresh');
    final info = (await inspect(fresh))!;
    expect(info.currentBranch, 'main');
    expect(info.branches, ['main']);
    expect(info.defaultBase, isNull);
  });

  test('not a repository → null', () async {
    final plain = p.join(sandbox.root, 'plain');
    await Directory(plain).create();
    expect(await inspect(plain), isNull);
    expect(await inspect(p.join(sandbox.root, 'does-not-exist')), isNull);
    expect(await inspect(await sandbox.init('bare.git', bare: true)), isNull);
  });
}
