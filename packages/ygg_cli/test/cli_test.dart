import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:ygg_cli/ygg_cli.dart';
import 'package:ygg_sources/ygg_sources.dart';

/// Result of one `ygg` run.
typedef Run = ({int code, String out, String err});

Future<Run> ygg(
  List<String> args, {
  required String cwd,
  Map<String, String> environment = const {},
  ProcessRunner runner = runProcess,
  http.Client Function()? httpClient,
}) async {
  final out = StringBuffer(), err = StringBuffer();
  final code = await YggCli(
    out: out,
    err: err,
    workingDirectory: cwd,
    environment: environment,
    runner: runner,
    httpClient: httpClient,
  ).run(args);
  return (code: code, out: out.toString(), err: err.toString());
}

void git(String dir, List<String> args) {
  final r = Process.runSync('git', [
    '-c',
    'user.name=T',
    '-c',
    'user.email=t@example.com',
    '-c',
    'init.defaultBranch=main',
    '-c',
    'commit.gpgsign=false',
    ...args,
  ], workingDirectory: dir);
  if (r.exitCode != 0) fail('git ${args.join(' ')}: ${r.stderr}');
}

void write(String dir, String path, String text) => File('$dir/$path')
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

void main() {
  test('Entire URLs select the Entire loader and exclude other sources', () {
    const url = 'https://entire.com/et/tools/-/trails/4/changes/viewer/7';
    final parsed = parseCommand(['tree', '--entire', url]) as TreeCommand;
    expect((parsed.options.target as EntireTarget).change.url, url);
    for (final other in [
      ['--pr', 'o/r#1'],
      ['--repo', 'folder'],
      ['main'],
    ]) {
      expect(
        () => parseCommand(['tree', '--entire', url, ...other]),
        throwsA(isA<UsageError>()),
      );
    }
    expect(
      () => parseCommand(['tree', '--entire', 'https://fake.example']),
      throwsA(isA<UsageError>()),
    );
  });

  late Directory temp;
  late String repo;

  setUpAll(() {
    temp = Directory.systemTemp.createTempSync('ygg_cli_test');
    repo = '${temp.path}/repo';
    Directory(repo).createSync();
    git(repo, ['init', '--quiet']);
    write(repo, 'src/lib.rs', '''
pub fn parse(input: &str) -> usize {
    input.len()
}

pub fn unused() {}
''');
    write(repo, 'app.py', '''
def load(path):
    return open(path).read()
''');
    write(repo, 'README.md', 'Hello\n');
    git(repo, ['add', '.']);
    git(repo, ['commit', '--quiet', '-m', 'base']);
    git(repo, ['checkout', '--quiet', '-b', 'feature']);
    write(repo, 'src/lib.rs', '''
pub fn parse(input: &str) -> usize {
    tokenize(input).len()
}

fn tokenize(input: &str) -> Vec<&str> {
    input.split(' ').collect()
}
''');
    write(repo, 'app.py', '''
def load(path):
    return clean(open(path).read())


def clean(text):
    return text.strip()
''');
    write(repo, 'README.md', 'Hello, world\n');
    write(repo, 'tests/test_app.py', '''
from app import clean


def test_clean():
    assert clean(" a ") == "a"
''');
    write(repo, 'src/broken.rs', 'fn broken( {\n');
    git(repo, ['add', '.']);
    git(repo, ['commit', '--quiet', '-m', 'Tokenize and clean']);
  });

  tearDownAll(() => temp.deleteSync(recursive: true));

  group('local revisions', () {
    test('text forest of a multi-language change', () async {
      final r = await ygg(['tree', 'main', '--edges'], cwd: repo);
      expect(r.err, isEmpty);
      expect(r.code, 0);
      final lines = r.out.split('\n');
      expect(
        lines[0],
        matches(
          RegExp(
            r'^main ← HEAD  \([0-9a-f]{7}\.\.[0-9a-f]{7}\)  5 files  \+\d+ −\d+$',
          ),
        ),
      );
      expect(lines[1], 'Tokenize and clean');
      expect(lines.skip(2).join('\n'), '''
CALL TREES (3)
├─ ƒ load  app.py:1  +1 −1
│  └─ ƒ clean  app.py:5  +4  [new]
├─ ƒ parse  src/lib.rs:1  +1 −1
│  └─ ƒ tokenize  src/lib.rs:5  +3  [new]
└─ ƒ unused  src/lib.rs:5  −1  [removed]
TESTS & EXAMPLES (1)
└─ ƒ test_clean  tests/test_app.py:4  +4  [new]
   └─ ƒ clean  app.py:5  ↗
OTHER CHANGES (3)
├─ ▤ README.md  +1 −1
├─ ▤ src/broken.rs (file scope)  +1  [new]
└─ ▤ tests/test_app.py (file scope)  +1  [new]
legend: ? ambiguous edge   ↗ shown above   ↻ calls an ancestor
EDGES (3)
  app.py#load → app.py#clean  resolved  head:2:12
  src/lib.rs#parse → src/lib.rs#tokenize  resolved  head:2:5
  tests/test_app.py#test_clean → app.py#clean  resolved  head:5:12
WARNINGS (1)
  Syntax errors in 1 file, results may be incomplete: src/broken.rs
''');
    });

    test('the default base, --repo and --json', () async {
      final r = await ygg(['tree', '--repo', repo, '--json'], cwd: temp.path);
      expect(r.code, 0, reason: r.err);
      final json = jsonDecode(r.out) as Map<String, Object?>;
      final info = json['info']! as Map<String, Object?>;
      expect(info['baseLabel'], 'main');
      expect(info['headLabel'], 'HEAD');
      final ids = [
        for (final b in (json['blocks']! as List).cast<Map<String, Object?>>())
          b['id'],
      ];
      expect(
        ids,
        containsAll(['app.py#clean', 'src/lib.rs#tokenize', 'README.md']),
      );
      final forest = json['forest']! as Map<String, Object?>;
      expect(
        [
          for (final t
              in (forest['tests']! as List).cast<Map<String, Object?>>())
            t['block'],
        ],
        ['tests/test_app.py#test_clean'],
      );
      expect(json['warnings'], [
        'Syntax errors in 1 file, results may be incomplete: src/broken.rs',
      ]);
    });

    test('--stats', () async {
      final r = await ygg(['tree', 'main', '--stats'], cwd: repo);
      expect(r.code, 0);
      expect(r.out, contains('\nSTATS\n'));
      expect(
        r.out,
        contains(RegExp(r'call trees +3  \(single node 1, max depth 2')),
      );
      expect(r.out, contains(RegExp(r'callables +6  \(code 5, test 1\)')));
      expect(
        r.out,
        contains(RegExp(r'test trees +1  \(single node 0, max depth 2')),
      );
      expect(r.out, contains(RegExp(r'time parsing +\d+ ms')));
    });

    test('not a repository', () async {
      final r = await ygg(['tree'], cwd: temp.path);
      expect(r.code, exitFailure);
      expect(r.err, 'ygg: Not a git repository: ${temp.path}\n');
      expect(r.out, isEmpty);
    });

    test('unknown revision', () async {
      final r = await ygg(['tree', 'nope', 'HEAD'], cwd: repo);
      expect(r.code, exitFailure);
      expect(r.err, 'ygg: Not a commit: "nope"\n');
    });

    test('usage error', () async {
      final r = await ygg(['tree', 'a', 'b', 'c'], cwd: repo);
      expect(r.code, exitUsage);
      expect(r.err, startsWith('ygg: Too many revisions: a b c'));
      expect(r.err, contains('Usage:'));
    });
  });

  group('pull requests', () {
    const base = '1111111111111111111111111111111111111111';
    const head = '2222222222222222222222222222222222222222';
    final contents = {
      ('a.py', base): 'def f():\n    return 1\n',
      ('a.py', head): 'def f():\n    return g()\n\n\ndef g():\n    return 1\n',
    };

    http.Client fakeGitHub(List<http.Request> seen) => MockClient((
      request,
    ) async {
      seen.add(request);
      // GitHub Enterprise Server serves the same API under /api/v3.
      final path = request.url.path.replaceFirst(RegExp('^/api/v3'), '');
      Object? body;
      if (path == '/repos/o/r/pulls/5') {
        body = {
          'title': 'Extract g',
          'state': 'open',
          'base': {'sha': base, 'ref': 'main'},
          'head': {'sha': head, 'ref': 'g', 'label': 'me:g'},
        };
      } else if (path.startsWith('/repos/o/r/compare/')) {
        body = {
          'merge_base_commit': {'sha': base},
        };
      } else if (path == '/repos/o/r/pulls/5/files') {
        body = [
          {
            'filename': 'a.py',
            'status': 'modified',
            'additions': 4,
            'deletions': 1,
            'patch':
                '@@ -1,2 +1,6 @@\n def f():\n-    return 1\n+    return g()\n'
                '+\n+\n+def g():\n+    return 1',
          },
        ];
      } else if (path == '/repos/o/r/contents/a.py') {
        final text = contents[('a.py', request.url.queryParameters['ref'])];
        if (text != null) return http.Response(text, 200);
      }
      if (body == null) return http.Response('{"message":"Not Found"}', 404);
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    /// A runner that plays `gh auth token`, recording its calls; [token]
    /// null means gh has no login for the host.
    ProcessRunner fakeGh(List<List<String>> calls, String? token) =>
        (
          String executable,
          List<String> args, {
          String? workingDirectory,
          Map<String, String>? environment,
        }) async {
          calls.add([executable, ...args]);
          return token == null
              ? const RunResult(exitCode: 1)
              : RunResult(exitCode: 0, stdout: utf8.encode('$token\n'));
        };

    test('through the GitHub API with a token from the environment', () async {
      final seen = <http.Request>[];
      final r = await ygg(
        ['tree', '--pr', 'https://github.com/o/r/pull/5'],
        cwd: temp.path,
        environment: {'GITHUB_TOKEN': 'secret'},
        httpClient: () => fakeGitHub(seen),
      );
      expect(r.err, isEmpty);
      expect(r.code, 0);
      expect(r.out, '''
o/r#5  Extract g
main ← me:g  (1111111..2222222)  1 file  +4 −1
CALL TREES (1)
└─ ƒ f  a.py:1  +1 −1
   └─ ƒ g  a.py:5  +4  [new]
''');
      expect(seen.first.headers['authorization'], 'Bearer secret');
    });

    test('token from gh when the environment has none', () async {
      final seen = <http.Request>[];
      final calls = <List<String>>[];
      final r = await ygg(
        ['tree', '--pr', 'o/r#5', '--json'],
        cwd: temp.path,
        runner: fakeGh(calls, 'from-gh'),
        httpClient: () => fakeGitHub(seen),
      );
      expect(r.code, 0, reason: r.err);
      expect(calls.single, ['gh', 'auth', 'token', '--hostname', 'github.com']);
      expect(seen.first.headers['authorization'], 'Bearer from-gh');
    });

    test('no token', () async {
      final r = await ygg(
        ['tree', '--pr', 'o/r#5'],
        cwd: temp.path,
        runner: fakeGh([], null),
        httpClient: () => MockClient((_) async => fail('no request expected')),
      );
      expect(r.code, exitFailure);
      expect(
        r.err,
        'ygg: No GitHub token for github.com: set GH_TOKEN or GITHUB_TOKEN, '
        'or log in with `gh auth login --hostname github.com`.\n',
      );
    });

    group('token per host', () {
      test('tokenVariables follows gh', () {
        expect(tokenVariables('github.com'), ['GH_TOKEN', 'GITHUB_TOKEN']);
        expect(tokenVariables('GitHub.com'), ['GH_TOKEN', 'GITHUB_TOKEN']);
        expect(tokenVariables('acme.ghe.com'), ['GH_TOKEN', 'GITHUB_TOKEN']);
        for (final host in [
          'ghe.example.com',
          'github.com.evil.io',
          'ghe.com',
        ]) {
          expect(tokenVariables(host), [
            'GH_ENTERPRISE_TOKEN',
            'GITHUB_ENTERPRISE_TOKEN',
          ], reason: host);
        }
      });

      test('GH_TOKEN is sent to a *.ghe.com host', () async {
        final seen = <http.Request>[];
        final r = await ygg(
          ['tree', '--pr', 'https://acme.ghe.com/o/r/pull/5'],
          cwd: temp.path,
          environment: {'GH_TOKEN': 'cloud', 'GH_ENTERPRISE_TOKEN': 'ent'},
          httpClient: () => fakeGitHub(seen),
        );
        expect(r.code, 0, reason: r.err);
        expect(seen.first.headers['authorization'], 'Bearer cloud');
      });

      test('another host gets GH_ENTERPRISE_TOKEN, not GH_TOKEN', () async {
        final seen = <http.Request>[];
        final r = await ygg(
          ['tree', '--pr', 'https://ghe.example.com/o/r/pull/5'],
          cwd: temp.path,
          environment: {'GH_TOKEN': 'public', 'GITHUB_ENTERPRISE_TOKEN': 'ent'},
          httpClient: () => fakeGitHub(seen),
        );
        expect(r.code, 0, reason: r.err);
        expect(seen.first.url.host, 'ghe.example.com');
        expect(seen.map((q) => q.headers['authorization']).toSet(), {
          'Bearer ent',
        });
      });

      test('GH_TOKEN with another host falls through to gh', () async {
        final seen = <http.Request>[];
        final calls = <List<String>>[];
        final r = await ygg(
          ['tree', '--pr', 'https://ghe.example.com/o/r/pull/5'],
          cwd: temp.path,
          environment: {'GH_TOKEN': 'public', 'GITHUB_TOKEN': 'public'},
          runner: fakeGh(calls, 'from-gh'),
          httpClient: () => fakeGitHub(seen),
        );
        expect(r.code, 0, reason: r.err);
        expect(calls.single, [
          'gh',
          'auth',
          'token',
          '--hostname',
          'ghe.example.com',
        ]);
        expect(seen.map((q) => q.headers['authorization']).toSet(), {
          'Bearer from-gh',
        });
      });

      test('GH_TOKEN with another host and no gh login fails', () async {
        final calls = <List<String>>[];
        final r = await ygg(
          ['tree', '--pr', 'https://github.com.evil.io/o/r/pull/5'],
          cwd: temp.path,
          environment: {'GH_TOKEN': 'public'},
          runner: fakeGh(calls, null),
          httpClient: () =>
              MockClient((_) async => fail('no request expected')),
        );
        expect(r.code, exitFailure);
        expect(
          r.err,
          'ygg: No GitHub token for github.com.evil.io: set GH_ENTERPRISE_TOKEN '
          'or GITHUB_ENTERPRISE_TOKEN, or log in with '
          '`gh auth login --hostname github.com.evil.io`.\n',
        );
        expect(calls.single.last, 'github.com.evil.io');
      });

      test('GH_ENTERPRISE_TOKEN is not sent to github.com', () async {
        final seen = <http.Request>[];
        final calls = <List<String>>[];
        final r = await ygg(
          ['tree', '--pr', 'o/r#5'],
          cwd: temp.path,
          environment: {'GH_ENTERPRISE_TOKEN': 'ent'},
          runner: fakeGh(calls, 'from-gh'),
          httpClient: () => fakeGitHub(seen),
        );
        expect(r.code, 0, reason: r.err);
        expect(calls, hasLength(1));
        expect(seen.first.headers['authorization'], 'Bearer from-gh');
      });
    });

    test('GitHub errors are reported without a stack trace', () async {
      final r = await ygg(
        ['tree', '--pr', 'o/r#9'],
        cwd: temp.path,
        environment: {'GH_TOKEN': 't'},
        httpClient: () => fakeGitHub([]),
      );
      expect(r.code, exitFailure);
      expect(r.err, startsWith('ygg: Not found on GitHub'));
      expect(r.err.trim().split('\n'), hasLength(1));
    });
  });
}
