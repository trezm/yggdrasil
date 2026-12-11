import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Environment that isolates git from the machine's global and system
/// configuration.
Map<String, String> isolatedGitEnvironment(String home) => {
  'HOME': home,
  'XDG_CONFIG_HOME': home,
  'GIT_CONFIG_GLOBAL': p.join(home, 'gitconfig'),
  'GIT_CONFIG_NOSYSTEM': '1',
  'GIT_AUTHOR_DATE': '2026-01-01T00:00:00Z',
  'GIT_COMMITTER_DATE': '2026-01-01T00:00:00Z',
};

/// A sandbox directory for git repositories, deleted after the test.
final class GitSandbox {
  GitSandbox._(this.root) : environment = isolatedGitEnvironment(root);

  static Future<GitSandbox> create() async {
    final dir = await Directory.systemTemp.createTemp('ygg_sources_test_');
    addTearDown(() => dir.delete(recursive: true));
    await File(p.join(dir.path, 'gitconfig')).writeAsString('');
    return GitSandbox._(dir.path);
  }

  final String root;
  final Map<String, String> environment;

  /// Runs git in [dir] (relative to [root]) and returns trimmed stdout.
  Future<String> git(String dir, List<String> args) async {
    final result = await Process.run(
      'git',
      args,
      workingDirectory: p.join(root, dir),
      environment: environment,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
    }
    return (result.stdout as String).trim();
  }

  /// Creates a repository with a local identity on branch `main`.
  Future<String> init(String dir, {bool bare = false}) async {
    await Directory(p.join(root, dir)).create(recursive: true);
    await git(dir, ['init', '-q', '-b', 'main', if (bare) '--bare']);
    if (!bare) {
      await git(dir, ['config', 'user.name', 'Test User']);
      await git(dir, ['config', 'user.email', 'test@example.com']);
    }
    return p.join(root, dir);
  }

  Future<void> write(String dir, String path, Object content) async {
    final file = File(p.join(root, dir, path));
    await file.parent.create(recursive: true);
    if (content is String) {
      await file.writeAsString(content);
    } else {
      await file.writeAsBytes(content as List<int>);
    }
  }

  /// Stages everything and commits; returns the new commit's SHA.
  Future<String> commit(String dir, String message) async {
    await git(dir, ['add', '-A']);
    await git(dir, ['commit', '-q', '-m', message]);
    return git(dir, ['rev-parse', 'HEAD']);
  }
}
