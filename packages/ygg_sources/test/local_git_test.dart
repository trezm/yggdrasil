import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'support/temp_repo.dart';

String _lines(String prefix, int count) =>
    [for (var i = 1; i <= count; i++) '$prefix line $i\n'].join();

const _algBase = 'a\nb\nc\na\nb\nb\na\n';
const _algHead = 'c\nb\na\nb\na\nc\n';
const _blocksBase = '{\n  a\n}\n{\n  b\n}\n';
const _blocksHead = '{\n  a\n}\n{\n  n\n}\n{\n  b\n}\n';

void main() {
  late GitSandbox sandbox;
  late String repo;
  late String mergeBase;
  late String featureHead;

  setUp(() async {
    sandbox = await GitSandbox.create();
    repo = await sandbox.init('repo');
    await sandbox.write('repo', 'a.txt', _lines('a', 20));
    await sandbox.write('repo', 'del.txt', 'to be deleted\n');
    await sandbox.write('repo', 'old_name.dart', _lines('renamed', 30));
    await sandbox.write('repo', 'bin.dat', [1, 2, 0, 3, 4]);
    await sandbox.write('repo', 'big.txt', 'x\n');
    // Fixtures on which git's diff algorithms and the indent heuristic
    // disagree (see the user-configuration test).
    await sandbox.write('repo', 'alg.txt', _algBase);
    await sandbox.write('repo', 'blocks.txt', _blocksBase);
    mergeBase = await sandbox.commit('repo', 'Initial');

    await sandbox.git('repo', ['checkout', '-q', '-b', 'feature']);
    await sandbox.write(
      'repo',
      'a.txt',
      _lines('a', 20).replaceFirst('a line 15\n', 'a line fifteen\n'),
    );
    await sandbox.git('repo', ['rm', '-q', 'del.txt']);
    await sandbox.git('repo', ['rm', '-q', 'old_name.dart']);
    await sandbox.write(
      'repo',
      'lib/new name.dart',
      _lines('renamed', 30).replaceFirst('renamed line 30', 'renamed END'),
    );
    await sandbox.write('repo', 'a b/ü#.txt', 'grüße\n');
    await sandbox.write('repo', 'bin.dat', [1, 2, 0, 3, 5]);
    await sandbox.write('repo', 'big.txt', 'y' * (2 * 1024 * 1024 + 1));
    await sandbox.write('repo', 'alg.txt', _algHead);
    await sandbox.write('repo', 'blocks.txt', _blocksHead);
    featureHead = await sandbox.commit('repo', 'Feature work');

    // The base branch advances after the branch point; its changes must not
    // show up in the review.
    await sandbox.git('repo', ['checkout', '-q', 'main']);
    await sandbox.write(
      'repo',
      'a.txt',
      _lines('a', 20).replaceFirst('a line 1\n', 'a line ONE\n'),
    );
    await sandbox.write('repo', 'main_only.txt', 'main\n');
    await sandbox.commit('repo', 'Main moves on');
  });

  LocalGitChangeSource source({
    String base = 'main',
    String head = 'feature',
  }) => LocalGitChangeSource(
    repo,
    base: base,
    head: head,
    environment: sandbox.environment,
  );

  test('info: merge base, head, single-commit title, labels', () async {
    final info = await source().info();
    expect(info.baseSha, mergeBase);
    expect(info.headSha, featureHead);
    expect(info.title, 'Feature work');
    expect(info.author, 'Test User');
    expect(info.baseLabel, 'main');
    expect(info.headLabel, 'feature');
    expect(info.pullRequest, isNull);
    expect(info.state, isNull);
  });

  test('info: multi-commit title', () async {
    await sandbox.git('repo', ['checkout', '-q', 'feature']);
    await sandbox.write('repo', 'more.txt', 'more\n');
    await sandbox.commit('repo', 'Second');
    expect((await source().info()).title, 'feature ← main');
  });

  test(
    'files: statuses, renames, binary, odd names; merge-base semantics',
    () async {
      final files = {for (final f in await source().files()) f.path: f};
      expect(
        files.keys,
        unorderedEquals([
          'a.txt',
          'del.txt',
          'lib/new name.dart',
          'a b/ü#.txt',
          'bin.dat',
          'big.txt',
          'alg.txt',
          'blocks.txt',
        ]),
      );
      expect(files.containsKey('main_only.txt'), isFalse);

      final a = files['a.txt']!;
      expect(a.status, FileStatus.modified);
      expect(a.hunks, hasLength(1));
      expect(a.hunks.single.baseStart, 12);
      expect(
        a.hunks.single.lines
            .where((l) => l.kind != DiffLineKind.context)
            .map((l) => '$l'),
        ['-a line 15', '+a line fifteen'],
        reason: "main's change to line 1 is not part of the diff",
      );
      expect(a.additions, 1);
      expect(a.deletions, 1);

      expect(files['del.txt']!.status, FileStatus.removed);

      final renamed = files['lib/new name.dart']!;
      expect(renamed.status, FileStatus.renamed);
      expect(renamed.previousPath, 'old_name.dart');
      expect(renamed.hunks.single.lines.last.text, 'renamed END');

      expect(files['a b/ü#.txt']!.status, FileStatus.added);
      expect(files['a b/ü#.txt']!.hunks.single.lines.single.text, 'grüße');

      expect(files['bin.dat']!.isBinary, isTrue);
      expect(files['bin.dat']!.hunks, isEmpty);
    },
  );

  test(
    'read: both sides, renamed and deleted paths, binary, oversize',
    () async {
      final s = source();
      expect(await s.read('a.txt', DiffSide.base), _lines('a', 20));
      expect(await s.read('a.txt', DiffSide.head), contains('a line fifteen'));
      expect(
        await s.read('old_name.dart', DiffSide.base),
        _lines('renamed', 30),
      );
      expect(await s.read('old_name.dart', DiffSide.head), isNull);
      expect(await s.read('lib/new name.dart', DiffSide.base), isNull);
      expect(
        await s.read('lib/new name.dart', DiffSide.head),
        contains('renamed END'),
      );
      expect(await s.read('del.txt', DiffSide.base), 'to be deleted\n');
      expect(await s.read('del.txt', DiffSide.head), isNull);
      expect(await s.read('a b/ü#.txt', DiffSide.head), 'grüße\n');
      expect(await s.read('a b/ü#.txt', DiffSide.base), isNull);
      expect(await s.read('bin.dat', DiffSide.head), isNull);
      expect(await s.read('big.txt', DiffSide.base), 'x\n');
      expect(await s.read('big.txt', DiffSide.head), isNull);
      expect(await s.read('lib', DiffSide.head), isNull, reason: 'a directory');
      expect(
        await s.read('*.txt', DiffSide.head),
        isNull,
        reason: 'no globbing',
      );
      expect(await s.read('main_only.txt', DiffSide.head), isNull);
    },
  );

  test('works with SHAs and HEAD-relative revs', () async {
    final info = await source(base: mergeBase, head: featureHead).info();
    expect(info.baseSha, mergeBase);
    final files = await source(base: 'main~1', head: 'feature').files();
    expect(files, hasLength(8));
  });

  test('invalid rev → GitException', () async {
    await expectLater(
      source(head: 'no-such-branch').info(),
      throwsA(
        isA<GitException>().having(
          (e) => '$e',
          'toString',
          contains('no-such-branch'),
        ),
      ),
    );
    await expectLater(
      source(head: '--output=/tmp/x').files(),
      throwsA(isA<GitException>()),
    );
  });

  test('unrelated histories → GitException', () async {
    await sandbox.git('repo', ['checkout', '-q', '--orphan', 'lonely']);
    await sandbox.write('repo', 'z.txt', 'z\n');
    await sandbox.commit('repo', 'Orphan');
    await expectLater(
      source(head: 'lonely').files(),
      throwsA(
        isA<GitException>().having(
          (e) => '$e',
          'toString',
          contains('common ancestor'),
        ),
      ),
    );
  });

  test('not a repository → GitException with stderr', () async {
    await expectLater(
      LocalGitChangeSource(
        sandbox.root,
        base: 'main',
        head: 'feature',
        environment: {
          ...sandbox.environment,
          'GIT_CEILING_DIRECTORIES': sandbox.root,
        },
      ).info(),
      throwsA(
        isA<GitException>().having(
          (e) => e.stderr,
          'stderr',
          contains('not a git repository'),
        ),
      ),
    );
  });

  test('user configuration does not change the output', () async {
    for (final setting in [
      ['diff.noprefix', 'true'],
      ['diff.mnemonicPrefix', 'true'],
      ['color.ui', 'always'],
      ['core.quotepath', 'true'],
      ['diff.renames', 'false'],
      ['diff.external', 'false'],
      ['diff.context', '10'],
      ['diff.suppressBlankEmpty', 'true'],
      ['diff.algorithm', 'histogram'],
      ['diff.indentHeuristic', 'false'],
    ]) {
      await sandbox.git('repo', ['config', ...setting]);
    }
    final files = {for (final f in await source().files()) f.path: f};
    expect(files['lib/new name.dart']!.status, FileStatus.renamed);
    expect(files['a b/ü#.txt']!.hunks, hasLength(1));
    expect(files['a.txt']!.hunks.single.lines, hasLength(8));
    // Myers output, as GitHub computes it; histogram yields
    // `-a -b  c -a -b  b  a +b +a +c`.
    expect(files['alg.txt']!.hunks.single.lines.map((l) => '$l'), [
      '-a',
      '-b',
      ' c',
      '-a',
      ' b',
      '+a',
      ' b',
      ' a',
      '+c',
    ]);
    // With the indent heuristic the inserted block is a whole `{ … }`;
    // without it, the hunk starts one line later and splits the braces.
    final blocks = files['blocks.txt']!.hunks.single;
    expect(blocks.baseStart, 1);
    expect(blocks.lines.map((l) => '$l'), [
      ' {',
      '   a',
      ' }',
      '+{',
      '+  n',
      '+}',
      ' {',
      '   b',
      ' }',
    ]);
  });

  test('GitCli passes stable config and reports failures', () async {
    final calls = <List<String>>[];
    final git = GitCli(
      '/repo',
      runner: (exe, args, {workingDirectory, environment}) async {
        calls.add([exe, ...args]);
        expect(workingDirectory, '/repo');
        expect(environment?['GIT_TERMINAL_PROMPT'], '0');
        return const RunResult(exitCode: 128, stderr: [102, 97, 105, 108]);
      },
    );
    await expectLater(
      git.run(['fetch', 'https://user:ghp_secret@github.com/o/r.git']),
      throwsA(
        isA<GitException>()
            .having((e) => e.exitCode, 'exitCode', 128)
            .having((e) => e.stderr, 'stderr', 'fail')
            .having((e) => '$e', 'toString', isNot(contains('ghp_secret'))),
      ),
    );
    expect(calls.single.take(4), [
      'git',
      '--no-pager',
      '-c',
      'core.quotepath=off',
    ]);
  });
}
