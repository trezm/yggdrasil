import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';

ChangeBlock fn(String path, String name, [List<String> scope = const []]) =>
    ChangeBlock(
      id: '$path#${[...scope, name].join('.')}',
      kind: BlockKind.callable,
      changeType: ChangeType.modified,
      path: path,
      name: name,
      qualifiedName: [...scope, name].join('.'),
      symbolKind: scope.isEmpty ? SymbolKind.function : SymbolKind.method,
      scope: scope,
      headSpan: const LineSpan(1, 2),
    );

CallRef call(String name, [String? receiver]) =>
    CallRef(name: name, receiver: receiver, line: 1, column: 0, endColumn: 1);

void main() {
  final caller = fn('src/a.rs', 'caller', ['Server']);
  final freeCaller = fn('src/a.rs', 'caller');

  CallGrade grade(CallRef c, ChangeBlock target, [ChangeBlock? from]) =>
      gradeCandidate(from ?? caller, c, target);

  group('grades (one test per row of the table)', () {
    test('bare f(): free function, same file → strong', () {
      expect(grade(call('f'), fn('src/a.rs', 'f')), CallGrade.strong);
    });
    test('bare f(): free function, other file → plausible', () {
      expect(grade(call('f'), fn('src/b.rs', 'f')), CallGrade.plausible);
    });
    test('bare f(): method in the same scope → strong', () {
      expect(
        grade(call('f'), fn('src/other.rs', 'f', ['Server'])),
        CallGrade.strong,
      );
    });
    test('bare f(): method of another type → weak', () {
      expect(grade(call('f'), fn('src/a.rs', 'f', ['Client'])), CallGrade.weak);
      // "Same scope" needs a non-empty scope.
      expect(
        grade(call('f'), fn('src/a.rs', 'f', ['Server']), freeCaller),
        CallGrade.weak,
      );
      // ... and equal lists, not just the same innermost name.
      expect(
        grade(call('f'), fn('src/a.rs', 'f', ['outer', 'Server'])),
        CallGrade.weak,
      );
    });
    test('self-like receiver: same scope → strong', () {
      for (final r in ['self', 'Self', 'this', 'super', 'cls', '&mut self']) {
        expect(
          grade(call('f', r), fn('src/b.rs', 'f', ['Server'])),
          CallGrade.strong,
          reason: r,
        );
      }
    });
    test('self-like receiver: method of another type → weak', () {
      expect(
        grade(call('f', 'self'), fn('src/a.rs', 'f', ['Base'])),
        CallGrade.weak,
      );
    });
    test('self-like receiver: free function → rejected', () {
      expect(grade(call('f', 'this'), fn('src/a.rs', 'f')), CallGrade.rejected);
    });
    test('X.f() / X::f(): last segment is the innermost scope → strong', () {
      final target = fn('src/p.rs', 'parse', ['Parser']);
      expect(grade(call('parse', 'Parser'), target), CallGrade.strong);
      expect(
        grade(call('parse', 'crate::parser::Parser'), target),
        CallGrade.strong,
      );
    });
    test('m.f() / m::f(): module name of a free function → strong', () {
      expect(
        grade(call('get', 'util'), fn('src/util.rs', 'get')),
        CallGrade.strong,
      );
      expect(
        grade(call('get', 'crate::util'), fn('src/util/mod.rs', 'get')),
        CallGrade.strong,
      );
      expect(
        grade(call('get', 'util'), fn('web/util/index.ts', 'get')),
        CallGrade.strong,
      );
      expect(
        grade(call('Get', 'http'), fn('pkg/http/client.go', 'Get')),
        CallGrade.strong,
      );
    });
    test('v.f(): folded receiver matches the scope name → plausible', () {
      expect(
        grade(call('parse', 'parser'), fn('src/p.rs', 'parse', ['Parser'])),
        CallGrade.plausible,
      );
      expect(
        grade(
          call('get', 'self.http_client'),
          fn('src/h.rs', 'get', ['HttpClient']),
        ),
        CallGrade.plausible,
      );
    });
    test('any other receiver: method → weak', () {
      expect(
        grade(call('get', 'cache'), fn('src/h.rs', 'get', ['HttpClient'])),
        CallGrade.weak,
      );
    });
    test('any other receiver: free function → rejected', () {
      expect(
        grade(call('get', 'cache'), fn('src/a.rs', 'get')),
        CallGrade.rejected,
      );
    });
  });

  test('receiver normalisation and last segment', () {
    expect(normalizeReceiver(' & mut self '), 'self');
    expect(normalizeReceiver('*this'), 'this');
    expect(normalizeReceiver('&mutself'), 'self');
    expect(normalizeReceiver('mutex'), 'mutex');
    expect(normalizeReceiver('a.b()?'), 'a.b');
    expect(normalizeReceiver('a.b(x, f(y))!'), 'a.b');
    expect(lastSegment('a::b'), 'b');
    expect(lastSegment('a->b'), 'b');
    expect(lastSegment('a?.b'), 'b');
    expect(lastSegment('self.client.pool()'), 'pool');
    expect(lastSegment('x'), 'x');
    expect(moduleNamesOf('src/util/mod.rs'), {'mod', 'util'});
    expect(moduleNamesOf('main.go'), {'main'});
  });

  group('selection', () {
    CallResolution resolve(
      List<ChangeBlock> blocks,
      CallRef c, [
      ChangeBlock? from,
    ]) => NameCallResolver([
      ...blocks,
      from ?? caller,
    ]).resolve(from ?? caller, c);

    test('the best grade wins and rejected candidates are dropped', () {
      final strong = fn('src/a.rs', 'f');
      final r = resolve([fn('src/b.rs', 'f'), strong], call('f'));
      expect(r.targets, [strong.id]);
      expect(r.confidence, EdgeConfidence.resolved);
      expect(
        resolve([fn('src/a.rs', 'f')], call('f', 'self')).targets,
        isEmpty,
      );
    });

    test('the caller is never its own candidate', () {
      expect(resolve([], call('caller')).targets, isEmpty);
    });

    test('a single plausible target is resolved', () {
      final r = resolve([fn('lib/b.rs', 'f')], call('f'));
      expect(r.confidence, EdgeConfidence.resolved);
    });

    test('several targets of the best grade are ambiguous', () {
      final r = resolve([fn('x/b.rs', 'f'), fn('y/c.rs', 'f')], call('f'));
      expect(r.targets, hasLength(2));
      expect(r.confidence, EdgeConfidence.ambiguous);
    });

    test('a single weak target is ambiguous', () {
      final r = resolve([
        fn('src/a.rs', 'f', ['Other']),
      ], call('f', 'value'));
      expect(r.targets, hasLength(1));
      expect(r.confidence, EdgeConfidence.ambiguous);
    });

    test('locality narrows ties: same file, else same directory', () {
      final sameDir = fn('src/b.rs', 'get', ['B']);
      final elsewhere = fn('lib/c.rs', 'get', ['C']);
      final sameFile = fn('src/a.rs', 'get', ['A']);
      expect(resolve([sameDir, elsewhere], call('get', 'v')).targets, [
        sameDir.id,
      ]);
      expect(
        resolve([sameDir, elsewhere, sameFile], call('get', 'v')).targets,
        [sameFile.id],
      );
    });

    test('more than three weak candidates leave the call unresolved', () {
      List<ChangeBlock> methods(int n) => [
        for (var i = 0; i < n; i++) fn('m$i/x.rs', 'run', ['T$i']),
      ];
      final three = resolve(methods(3), call('run', 'job'));
      expect(three.targets, hasLength(3));
      expect(three.confidence, EdgeConfidence.ambiguous);
      expect(resolve(methods(4), call('run', 'job')).targets, isEmpty);
      // Locality first: four weak candidates narrowed to one by directory.
      final narrowed = resolve([
        ...methods(4),
        fn('src/z.rs', 'run', ['Z']),
      ], call('run', 'job'));
      expect(narrowed.targets, ['src/z.rs#Z.run']);
    });
  });

  group('resolveCalls', () {
    test('edges, merged sites and confidence', () {
      final a = analyze({
        'main.toy': (
          src('''
fn main
  run()
end
fn run
  step()
end
fn step
end
'''),
          src('''
fn main
  run()
  run() run()
  main()
end
fn run
  step()
  x = 1
end
fn step
  y = 2
end
'''),
        ),
      });
      final edges = a.graph.edges;
      expect(edges.map((e) => '${e.from} -> ${e.to}'), [
        'main.toy#main -> main.toy#run',
        'main.toy#run -> main.toy#step',
      ]);
      final sites = edges.first.sites;
      expect(sites.map((s) => (s.side, s.line, s.column)), [
        (DiffSide.head, 2, 2),
        (DiffSide.head, 3, 2),
        (DiffSide.head, 3, 8),
      ]);
      expect(edges.first.confidence, EdgeConfidence.resolved);
    });

    test('base-side calls link only to removed blocks', () {
      final a = analyze({
        'f.toy': (
          src('''
fn main
  helper()
  keep()
end
fn helper
end
fn keep
end
'''),
          src('''
fn main
  keep()
end
fn keep
  x = 1
end
'''),
        ),
      });
      expect(
        a.graph.edges.map(
          (e) => '${e.from} -> ${e.to} ${e.sites.map((s) => s.side.name)}',
        ),
        [
          'f.toy#main -> f.toy#keep (head)',
          'f.toy#main -> f.toy#helper (base)',
        ],
      );
    });

    test('unchanged callers and non-callable owners make no edges', () {
      final a = analyze({
        'f.toy': (
          src('''
start()
fn same
  start()
end
fn start
end
'''),
          src('''
start()
fn same
  start()
end
fn start
  x = 1
end
'''),
        ),
      });
      expect(a.graph.edges, isEmpty);
    });

    test('a pair with mixed confidences is resolved', () {
      final edges = resolveCalls(
        blocks: [
          caller,
          fn('src/a.rs', 'f', ['Other']),
          fn('x/y.rs', 'f'),
        ],
        files: [
          FileCalls(
            ownerOf: (_, _) => caller.id,
            headCalls: [
              const CallRef(
                name: 'f',
                receiver: 'v',
                line: 3,
                column: 0,
                endColumn: 1,
              ),
              const CallRef(name: 'f', line: 2, column: 4, endColumn: 5),
            ],
          ),
        ],
      );
      expect(edges.map((e) => (e.to, e.confidence, e.sites.length)), [
        ('x/y.rs#f', EdgeConfidence.resolved, 1),
        ('src/a.rs#Other.f', EdgeConfidence.ambiguous, 1),
      ]);
    });

    test('the resolver can be replaced', () {
      final target = fn('src/b.rs', 'anything');
      final edges = resolveCalls(
        blocks: [caller, target],
        files: [
          FileCalls(ownerOf: (_, _) => caller.id, headCalls: [call('zzz')]),
        ],
        resolverFactory: (_) => _Fixed(target.id),
      );
      expect(edges.single.to, target.id);
    });
  });
}

final class _Fixed implements CallResolver {
  _Fixed(this.target);

  final String target;

  @override
  CallResolution resolve(ChangeBlock caller, CallRef call) =>
      CallResolution([target], EdgeConfidence.resolved);
}
