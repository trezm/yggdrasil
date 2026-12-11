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
    git(repo, ['commit', '--quiet', '-am', 'Tokenize and clean']);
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
            r'^HEAD ← main  \([0-9a-f]{7}\.\.[0-9a-f]{7}\)  3 files  \+\d+ −\d+$',
          ),
        ),
      );
      expect(lines[1], 'Tokenize and clean');
      expect(
        r.out,
        contains('''
CALL TREES (3)
├─ ƒ load  app.py:1  +1 −1
│  └─ ƒ clean  app.py:5  +2  [new]
├─ ƒ parse  src/lib.rs:1  +1 −1
│  └─ ƒ tokenize  src/lib.rs:5  +3  [new]
└─ ƒ unused  src/lib.rs:5  −1  [removed]
OTHER CHANGES (2)
├─ ▤ README.md  +1 −1
└─ ▤ app.py (file scope)  +2
'''),
      );
      expect(
        r.out,
        contains('  app.py#load → app.py#clean  resolved  head:2:12'),
      );
      expect(
        r.out,
        contains(
          '  src/lib.rs#parse → src/lib.rs#tokenize  resolved  head:2:5',
        ),
      );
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
    });

    test('--stats', () async {
      final r = await ygg(['tree', 'main', '--stats'], cwd: repo);
      expect(r.code, 0);
      expect(r.out, contains('\nSTATS\n'));
      expect(
        r.out,
        contains(RegExp(r'call trees +3  \(single node 1, max depth 2')),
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
      final path = request.url.path;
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
me:g ← main  (1111111..2222222)  1 file  +4 −1
CALL TREES (1)
└─ ƒ f  a.py:1  +1 −1
   └─ ƒ g  a.py:5  +2  [new]
OTHER CHANGES (1)
└─ ▤ a.py (file scope)  +2
''');
      expect(seen.first.headers['authorization'], 'Bearer secret');
    });

    test('token from gh when the environment has none', () async {
      final seen = <http.Request>[];
      final calls = <List<String>>[];
      Future<RunResult> gh(
        String executable,
        List<String> args, {
        String? workingDirectory,
        Map<String, String>? environment,
      }) async {
        calls.add([executable, ...args]);
        return RunResult(exitCode: 0, stdout: utf8.encode('from-gh\n'));
      }

      final r = await ygg(
        ['tree', '--pr', 'o/r#5', '--json'],
        cwd: temp.path,
        runner: gh,
        httpClient: () => fakeGitHub(seen),
      );
      expect(r.code, 0, reason: r.err);
      expect(calls.single, ['gh', 'auth', 'token', '--hostname', 'github.com']);
      expect(seen.first.headers['authorization'], 'Bearer from-gh');
    });

    test('no token', () async {
      Future<RunResult> noGh(
        String executable,
        List<String> args, {
        String? workingDirectory,
        Map<String, String>? environment,
      }) async => const RunResult(exitCode: 1);

      final r = await ygg(
        ['tree', '--pr', 'o/r#5'],
        cwd: temp.path,
        runner: noGh,
        httpClient: () => MockClient((_) async => fail('no request expected')),
      );
      expect(r.code, exitFailure);
      expect(r.err, startsWith('ygg: No GitHub token for github.com'));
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
