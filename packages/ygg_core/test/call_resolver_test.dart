import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';

/// A callable block; a non-empty [scope] makes it a method unless [kind]
/// says otherwise.
ChangeBlock fn(
  String path,
  String name, [
  List<String> scope = const [],
  SymbolKind? kind,
  String? qualifier,
  String? language = 'rust',
]) => ChangeBlock(
  id: '$path#${[...scope, name].join('.')}',
  kind: BlockKind.callable,
  changeType: ChangeType.modified,
  path: path,
  name: name,
  qualifiedName: [...scope, name].join('.'),
  symbolKind: kind ?? (scope.isEmpty ? SymbolKind.function : SymbolKind.method),
  scope: scope,
  qualifier: qualifier,
  headSpan: const LineSpan(1, 2),
  language: language,
);

CallRef call(String name, [String? receiver, bool viaPath = false]) => CallRef(
  name: name,
  receiver: receiver,
  viaPath: viaPath,
  line: 1,
  column: 0,
  endColumn: 1,
);

CallRef path(String name, String receiver) => call(name, receiver, true);

void main() {
  // A Rust method `Server::caller` in src/a.rs.
  final caller = fn('src/a.rs', 'caller', ['Server']);

  CallGrade grade(CallRef c, ChangeBlock target, [ChangeBlock? from]) =>
      gradeCandidate(from ?? caller, c, target);

  group('grades (one test per row of the table)', () {
    test('constructor call: same file → strong, other file → plausible', () {
      final py = fn('m/a.py', 'caller', [], null, null, 'python');
      final init = fn('m/a.py', '__init__', ['Foo'], SymbolKind.constructor);
      expect(grade(call('Foo'), init, py), CallGrade.strong);
      expect(
        grade(
          call('Foo'),
          fn('m/b.py', '__init__', ['Foo'], SymbolKind.constructor),
          py,
        ),
        CallGrade.plausible,
      );
      // Only for bare calls, and only for constructors of that type.
      expect(grade(call('Foo', 'models'), init, py), CallGrade.rejected);
      expect(
        grade(
          call('Foo'),
          fn('m/a.py', '__init__', ['Bar'], SymbolKind.constructor),
          py,
        ),
        CallGrade.rejected,
      );
      expect(
        grade(call('Foo'), fn('m/a.py', 'helper', ['Foo']), py),
        CallGrade.rejected,
      );
    });

    test('bare f(): free function, same file / other file', () {
      expect(grade(call('f'), fn('src/a.rs', 'f')), CallGrade.strong);
      expect(grade(call('f'), fn('src/b.rs', 'f')), CallGrade.plausible);
      // A function inside an inline module is free, whatever its scope.
      expect(
        grade(call('f'), fn('src/a.rs', 'f', ['m'], SymbolKind.function)),
        CallGrade.strong,
      );
    });

    test('bare f(), implicit-receiver language: method same scope / other', () {
      for (final language in implicitReceiverLanguages) {
        final from = fn('lib/a.x', 'caller', ['Server'], null, null, language);
        expect(
          grade(call('f'), fn('lib/b.x', 'f', ['Server']), from),
          CallGrade.strong,
          reason: language,
        );
        expect(
          grade(call('f'), fn('lib/a.x', 'f', ['Client']), from),
          CallGrade.weak,
          reason: language,
        );
      }
    });

    test('bare f(), any other language: method → rejected', () {
      for (final language in ['rust', 'python', 'typescript', 'go', null]) {
        final from = fn('a', 'caller', ['Server'], null, null, language);
        expect(
          grade(call('f'), fn('a', 'f', ['Server']), from),
          CallGrade.rejected,
          reason: language,
        );
        expect(
          grade(
            call('new'),
            fn('a', 'new', ['Server'], SymbolKind.constructor),
            from,
          ),
          CallGrade.rejected,
          reason: language,
        );
      }
    });

    test('path keyword: free function same file / other file', () {
      expect(grade(path('f', 'self'), fn('src/a.rs', 'f')), CallGrade.strong);
      expect(
        grade(path('f', 'super'), fn('src/b.rs', 'f')),
        CallGrade.plausible,
      );
      expect(
        grade(path('f', 'crate'), fn('src/b.rs', 'f')),
        CallGrade.plausible,
      );
      expect(
        grade(path('f', 'super::super'), fn('lib.rs', 'f')),
        CallGrade.plausible,
      );
    });

    test('path keyword: method → rejected', () {
      expect(
        grade(path('f', 'self'), fn('src/a.rs', 'f', ['Server'])),
        CallGrade.rejected,
      );
      expect(
        grade(path('f', 'super'), fn('src/b.rs', 'f', ['X'])),
        CallGrade.rejected,
      );
    });

    test('self-like receiver: method same scope / other type', () {
      final cases = [
        call('f', 'self'),
        call('f', 'this'),
        call('f', 'super'),
        call('f', 'cls'),
        call('f', '&mut self'),
        path('f', 'Self'),
      ];
      for (final c in cases) {
        expect(
          grade(c, fn('src/b.rs', 'f', ['Server'])),
          CallGrade.strong,
          reason: '$c',
        );
        expect(
          grade(c, fn('src/a.rs', 'f', ['Base'])),
          CallGrade.weak,
          reason: '$c',
        );
      }
      // Equal, non-empty scope lists only.
      expect(
        grade(call('f', 'self'), fn('src/a.rs', 'f', ['outer', 'Server'])),
        CallGrade.weak,
      );
      // `Self` by member access and `self` by path are not self-like.
      expect(
        grade(call('f', 'Self'), fn('src/a.rs', 'f', ['Server'])),
        CallGrade.rejected,
      );
      expect(
        grade(path('f', 'self'), fn('src/a.rs', 'f', ['Server'])),
        CallGrade.rejected,
      );
    });

    test('self-like receiver: free function → rejected', () {
      expect(grade(call('f', 'this'), fn('src/a.rs', 'f')), CallGrade.rejected);
      expect(grade(path('f', 'Self'), fn('src/a.rs', 'f')), CallGrade.rejected);
    });

    test('last segment is the innermost scope name → strong', () {
      final target = fn('src/p.rs', 'parse', ['Parser']);
      expect(grade(path('parse', 'Parser'), target), CallGrade.strong);
      expect(grade(call('parse', 'Parser'), target), CallGrade.strong);
      expect(
        grade(path('parse', 'crate::parser::Parser'), target),
        CallGrade.strong,
      );
      // An inline module: `m::f()` → free `f` in `mod m {}`.
      expect(
        grade(path('f', 'm'), fn('src/x.rs', 'f', ['m'], SymbolKind.function)),
        CallGrade.strong,
      );
    });

    test(
      'last segment is a module name of the file, free function → strong',
      () {
        expect(
          grade(call('get', 'util'), fn('src/util.rs', 'get')),
          CallGrade.strong,
        );
        expect(
          grade(path('get', 'crate::util'), fn('src/util/mod.rs', 'get')),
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
        // Methods do not match by module name.
        expect(
          grade(call('get', 'util'), fn('src/util.rs', 'get', ['Cache'])),
          CallGrade.weak,
        );
      },
    );

    test('trait-qualified call: last segment is the qualifier → plausible', () {
      expect(
        grade(
          path('fmt', 'Display'),
          fn('src/a.rs', 'fmt', ['Point'], null, 'Display'),
        ),
        CallGrade.plausible,
      );
      expect(
        grade(
          path('fmt', 'fmt::Display'),
          fn('src/a.rs', 'fmt', ['Point'], null, 'Display'),
        ),
        CallGrade.plausible,
      );
    });

    test('folded receiver matches the scope name, method → plausible', () {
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
      // Free functions are not matched this way.
      expect(
        grade(
          call('parse', 'parser'),
          fn('src/p.rs', 'parse', ['Parser'], SymbolKind.function),
        ),
        CallGrade.rejected,
      );
    });

    test('receiver naming a type or namespace → rejected', () {
      // Regressions: `Vec::new()` and `mem::swap()` are not our methods.
      expect(
        grade(path('new', 'Vec'), fn('src/s.rs', 'new', ['Server'])),
        CallGrade.rejected,
      );
      expect(
        grade(path('swap', 'mem'), fn('src/b.rs', 'swap', ['Buffer'])),
        CallGrade.rejected,
      );
      expect(
        grade(path('swap', 'std::mem'), fn('src/b.rs', 'swap')),
        CallGrade.rejected,
      );
      // Upper-case last segment by member access.
      expect(
        grade(call('f', 'Foo'), fn('src/a.rs', 'f', ['Bar'])),
        CallGrade.rejected,
      );
      expect(
        grade(call('f', 'a.Foo'), fn('src/a.rs', 'f')),
        CallGrade.rejected,
      );
    });

    test('any other receiver: method → weak, free function → rejected', () {
      expect(
        grade(call('get', 'cache'), fn('src/h.rs', 'get', ['HttpClient'])),
        CallGrade.weak,
      );
      expect(
        grade(call('get', 'cache'), fn('src/a.rs', 'get')),
        CallGrade.rejected,
      );
    });
  });

  group('regressions at the resolver level', () {
    CallResolution resolve(
      ChangeBlock from,
      List<ChangeBlock> blocks,
      CallRef c,
    ) => NameCallResolver([from, ...blocks]).resolve(from, c);

    test('bare helper() in a Python method links to the module function', () {
      final from = fn('m/a.py', 'run', ['C'], null, null, 'python');
      final sibling = fn('m/a.py', 'helper', ['C'], null, null, 'python');
      final module = fn('m/a.py', 'helper', [], null, null, 'python');
      expect(resolve(from, [sibling, module], call('helper')).targets, [
        module.id,
      ]);
      expect(resolve(from, [sibling], call('helper')).targets, isEmpty);
    });

    test('bare helper() in a Dart method links to the sibling method', () {
      final from = fn('lib/a.dart', 'run', ['C'], null, null, 'dart');
      final sibling = fn('lib/a.dart', 'helper', ['C'], null, null, 'dart');
      final r = resolve(from, [sibling], call('helper'));
      expect(r.targets, [sibling.id]);
      expect(r.confidence, EdgeConfidence.resolved);
    });

    test('Foo(...) in Python links to Foo.__init__', () {
      final from = fn('m/a.py', 'main', [], null, null, 'python');
      final init = fn('m/foo.py', '__init__', ['Foo'], SymbolKind.constructor);
      final r = resolve(from, [init], call('Foo'));
      expect(r.targets, [init.id]);
      expect(r.confidence, EdgeConfidence.resolved);
    });

    test('a constructor named like its type is listed once', () {
      final from = fn('lib/a.dart', 'main', [], null, null, 'dart');
      final ctor = fn('lib/foo.dart', 'Foo', ['Foo'], SymbolKind.constructor);
      final r = resolve(from, [ctor], call('Foo'));
      expect(r.targets, [ctor.id]);
      expect(r.confidence, EdgeConfidence.resolved);
    });

    test('Vec::new() does not link to Server::new; m::f() reaches mod m', () {
      final newFn = fn('src/server.rs', 'new', ['Server']);
      expect(resolve(caller, [newFn], path('new', 'Vec')).targets, isEmpty);
      final inline = fn('src/x.rs', 'f', ['m'], SymbolKind.function);
      expect(resolve(caller, [inline], path('f', 'm')).targets, [inline.id]);
    });

    test('super::f() links to a free f in another file as plausible', () {
      final f = fn('src/lib.rs', 'f');
      final r = resolve(caller, [f], path('f', 'super'));
      expect(r.targets, [f.id]);
      expect(r.confidence, EdgeConfidence.resolved);
      expect(
        gradeCandidate(caller, path('f', 'super'), f),
        CallGrade.plausible,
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
