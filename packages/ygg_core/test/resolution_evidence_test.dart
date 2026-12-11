import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/resolution.dart';

/// A call on [line] (so that tests can tell several apart).
CallRef callAt(
  String name, {
  String? receiver,
  bool viaPath = false,
  bool isMacro = false,
  int line = 1,
}) => CallRef(
  name: name,
  receiver: receiver,
  viaPath: viaPath,
  isMacro: isMacro,
  line: line,
  column: 0,
  endColumn: 1,
);

void main() {
  group('row 1: macros', () {
    final caller = fn('src/a.rs', 'run');
    final macroCall = callAt('error', isMacro: true);

    test('a macro invocation never reaches a function', () {
      expect(
        gradeCandidate(caller, macroCall, fn('src/a.rs', 'error')),
        CallGrade.rejected,
      );
      expect(
        gradeCandidate(
          caller,
          macroCall,
          fn('src/a.rs', 'error', kind: SymbolKind.macro),
        ),
        CallGrade.strong,
      );
      expect(
        gradeCandidate(
          caller,
          callAt('error'),
          fn('src/a.rs', 'error', kind: SymbolKind.macro),
        ),
        CallGrade.rejected,
      );
    });

    test('Rust error!("…") with a changed fn error: no edge', () {
      expect(
        edgesFrom(
          caller,
          [fn('src/log.rs', 'error'), fn('src/a.rs', 'error')],
          {
            'src/a.rs': FileSymbols(
              language: 'rust',
              defs: [def('run'), def('error', start: 5)],
              calls: [macroCall],
            ),
          },
        ),
        isEmpty,
      );
    });
  });

  group("row 4: the caller's file defines the name", () {
    test('TS: an unchanged clone() of the same file shadows other files', () {
      final caller = fn('src/a.ts', 'copy', language: 'typescript');
      final files = {
        'src/a.ts': FileSymbols(
          language: 'typescript',
          defs: [def('copy'), def('clone', start: 3, end: 5)],
          calls: [callAt('clone')],
        ),
      };
      expect(
        edgesFrom(caller, [
          fn('bench/libs.ts', 'clone', isTest: true),
          fn('src/libs.ts', 'clone'),
        ], files),
        isEmpty,
      );
      // Without the definition, a script without imports links (row 8).
      expect(
        edgesFrom(
          caller,
          [fn('src/libs.ts', 'clone')],
          {
            'src/a.ts': FileSymbols(
              language: 'typescript',
              defs: [def('copy')],
              calls: [callAt('clone')],
            ),
          },
        ),
        ['src/libs.ts#clone resolved'],
      );
    });

    test('recursion: the caller is the definition', () {
      final caller = fn('src/a.ts', 'mergeValues', language: 'typescript');
      expect(
        edgesFrom(
          caller,
          [fn('src/b.ts', 'mergeValues')],
          {
            'src/a.ts': FileSymbols(
              language: 'typescript',
              defs: [def('mergeValues', end: 9)],
              calls: [callAt('mergeValues', line: 4)],
            ),
          },
        ),
        isEmpty,
      );
    });

    test('only a scope that encloses the caller counts', () {
      final caller = fn('a.toy', 'run', language: 'toy');
      CallGrade gradeWith(List<String> scope) => gradeCandidate(
        caller,
        call('f'),
        fn('b.toy', 'f', language: 'toy'),
        scope: CallerScope(
          file: CallerFile(
            path: 'a.toy',
            language: 'toy',
            defs: [
              def('m', kind: SymbolKind.module, end: 9),
              def('f', scope: scope, start: 2, end: 3),
            ],
          ),
        ),
      );
      expect(gradeWith(const []), CallGrade.rejected);
      expect(gradeWith(const ['m']), CallGrade.plausible);
    });

    test('a function nested in another callable is not visible', () {
      final caller = fn('a.toy', 'run', language: 'toy');
      final scope = CallerScope(
        file: CallerFile(
          path: 'a.toy',
          language: 'toy',
          defs: [def('other', end: 5), def('f', start: 2, end: 3)],
        ),
      );
      expect(
        gradeCandidate(
          caller,
          call('f'),
          fn('b.toy', 'f', language: 'toy'),
          scope: scope,
        ),
        CallGrade.plausible,
      );
    });
  });

  group('row 5: the caller imports the name', () {
    final caller = fn('src/a.ts', 'main', language: 'typescript');
    FileSymbols ts(List<ImportRef> imports, String callee) => FileSymbols(
      language: 'typescript',
      defs: [def('main')],
      calls: [callAt(callee)],
      imports: imports,
    );

    test('exact / near / not at all', () {
      expect(
        edgesFrom(
          caller,
          [fn('src/build.ts', 'build')],
          {
            'src/a.ts': ts([
              imp('build', './build', original: 'build'),
            ], 'build'),
          },
        ),
        ['src/build.ts#build resolved'],
      );
      expect(
        gradeCandidate(
          caller,
          call('build'),
          fn('src/build.ts', 'build'),
          scope: CallerScope(
            file: CallerFile(
              path: 'src/a.ts',
              language: 'typescript',
              imports: [imp('build', './build', original: 'build')],
            ),
          ),
        ),
        CallGrade.strong,
      );
      expect(
        gradeCandidate(
          caller,
          call('helper'),
          fn('src/lib/impl.ts', 'helper'),
          scope: CallerScope(
            file: CallerFile(
              path: 'src/a.ts',
              language: 'typescript',
              imports: [imp('helper', './lib', original: 'helper')],
            ),
          ),
        ),
        CallGrade.weak,
      );
      // `build` from the esbuild package is not the repository's build.
      expect(
        edgesFrom(
          caller,
          [fn('packages/x/build.ts', 'build')],
          {
            'src/a.ts': ts([
              imp('build', 'esbuild', original: 'build'),
            ], 'build'),
          },
        ),
        isEmpty,
      );
    });

    test('an alias calls the original name', () {
      expect(
        edgesFrom(
          caller,
          [fn('src/build.ts', 'build')],
          {
            'src/a.ts': ts([imp('b', './build', original: 'build')], 'b'),
          },
        ),
        ['src/build.ts#build resolved'],
      );
    });

    test('a parsed module that defines the name itself is the only target', () {
      final files = {
        'src/a.ts': ts([imp('build', './build', original: 'build')], 'build'),
        'src/build.ts': FileSymbols(
          language: 'typescript',
          defs: [def('build')],
          calls: const [],
        ),
      };
      // `src/other.ts` is near, but `./build` defines `build` unchanged.
      expect(edgesFrom(caller, [fn('src/other.ts', 'build')], files), isEmpty);
    });

    test('Python: from flask.json import dumps', () {
      final py = fn('src/flask/app.py', 'run', language: 'python');
      expect(
        edgesFrom(
          py,
          [fn('src/flask/json/__init__.py', 'dumps')],
          {
            'src/flask/app.py': FileSymbols(
              language: 'python',
              defs: [def('run')],
              calls: [callAt('dumps')],
              imports: [imp('dumps', 'flask.json', original: 'dumps')],
            ),
          },
        ),
        ['src/flask/json/__init__.py#dumps resolved'],
      );
    });

    test('Rust: use crate::util::f', () {
      final rs = fn('src/main.rs', 'main');
      expect(
        gradeCandidate(
          rs,
          call('f'),
          fn('src/util.rs', 'f'),
          scope: CallerScope(
            file: CallerFile(
              path: 'src/main.rs',
              language: 'rust',
              imports: [imp('f', 'crate::util', original: 'f')],
            ),
          ),
        ),
        CallGrade.strong,
      );
    });
  });

  group('rows 6-8: neither defined nor imported', () {
    test('6, Go: the same package only', () {
      final caller = fn('pkg/a.go', 'Run', language: 'go');
      FileSymbols go(String package) => FileSymbols(
        language: 'go',
        defs: const [],
        calls: const [],
        package: package,
      );
      final files = {
        'pkg/a.go': FileSymbols(
          language: 'go',
          defs: [def('Run')],
          calls: [callAt('helper')],
          package: 'pkg',
        ),
        'pkg/b.go': go('pkg'),
        'pkg/b_x.go': go('pkg_test'),
        'other/c.go': go('other'),
      };
      expect(edgesFrom(caller, [fn('pkg/b.go', 'helper')], files), [
        'pkg/b.go#helper resolved',
      ]);
      expect(edgesFrom(caller, [fn('other/c.go', 'helper')], files), isEmpty);
      expect(edgesFrom(caller, [fn('pkg/b_x.go', 'helper')], files), isEmpty);
    });

    test('7, Rust: only with a wildcard import', () {
      final caller = fn('src/main.rs', 'main');
      CallGrade gradeWith(List<ImportRef> imports) => gradeCandidate(
        caller,
        call('f'),
        fn('src/other.rs', 'f'),
        scope: CallerScope(
          file: CallerFile(
            path: 'src/main.rs',
            language: 'rust',
            imports: imports,
          ),
        ),
      );
      expect(gradeWith(const []), CallGrade.rejected);
      expect(gradeWith([imp('*', 'super')]), CallGrade.plausible);
    });

    test('7, Python and JS/TS modules; 8, scripts and other languages', () {
      CallGrade gradeIn(String language, List<ImportRef> imports) =>
          gradeCandidate(
            fn('src/a.x', 'main', language: language),
            call('f'),
            fn('src/b.x', 'f', language: language),
            scope: CallerScope(
              file: CallerFile(
                path: 'src/a.x',
                language: language,
                imports: imports,
              ),
            ),
          );
      final other = imp('g', './g', original: 'g');
      expect(gradeIn('python', const []), CallGrade.rejected);
      expect(gradeIn('python', [imp('*', 'm')]), CallGrade.plausible);
      expect(gradeIn('typescript', [other]), CallGrade.rejected);
      expect(
        gradeIn('javascript', [other, imp('*', './x')]),
        CallGrade.plausible,
      );
      // Row 8.
      expect(gradeIn('javascript', const []), CallGrade.plausible);
      expect(gradeIn('java', const []), CallGrade.plausible);
      expect(gradeIn('toy', [other]), CallGrade.plausible);
    });
  });

  group('row 20: modules through imports', () {
    final app = fn('src/flask/app.py', 'run', language: 'python');
    final dumps = fn('src/flask/json/__init__.py', 'dumps', language: 'python');
    FileSymbols py(List<ImportRef> imports, CallRef c) => FileSymbols(
      language: 'python',
      defs: [def('run')],
      calls: [c],
      imports: imports,
    );

    test('Python: import json is not flask.json', () {
      expect(
        edgesFrom(
          app,
          [dumps],
          {
            'src/flask/app.py': py([
              imp('json', 'json'),
            ], callAt('dumps', receiver: 'json')),
          },
        ),
        isEmpty,
      );
    });

    test('Python: from . import json', () {
      expect(
        edgesFrom(
          app,
          [dumps],
          {
            'src/flask/app.py': py([
              imp('json', '.', original: 'json'),
            ], callAt('dumps', receiver: 'json')),
          },
        ),
        ['src/flask/json/__init__.py#dumps resolved'],
      );
    });

    test('Python: import flask; flask.jsonify() is near: weak', () {
      final jsonify = fn(
        'src/flask/json/__init__.py',
        'jsonify',
        language: 'python',
      );
      final scope = CallerScope(
        file: CallerFile(
          path: 'src/flask/app.py',
          language: 'python',
          imports: [imp('flask', 'flask')],
        ),
      );
      expect(
        gradeCandidate(app, call('jsonify', 'flask'), jsonify, scope: scope),
        CallGrade.weak,
      );
    });

    test('a parameter named like the import is a value', () {
      final scope = CallerScope(
        locals: [bind('json')],
        file: CallerFile(
          path: 'src/flask/app.py',
          language: 'python',
          imports: [imp('json', '.', original: 'json')],
        ),
      );
      expect(
        gradeCandidate(app, call('dumps', 'json'), dumps, scope: scope),
        CallGrade.rejected,
      );
    });

    test('a module reaches no method', () {
      final caller = fn('main.go', 'main', language: 'go');
      expect(
        gradeCandidate(
          caller,
          call('ListenAndServe', 'http'),
          method('server.go', 'Server', 'ListenAndServe', language: 'go'),
          scope: CallerScope(
            file: CallerFile(
              path: 'main.go',
              language: 'go',
              imports: [imp('http', 'net/http')],
            ),
          ),
        ),
        CallGrade.rejected,
      );
    });

    test('JS: a required module may be an object with methods', () {
      final caller = fn('lib/express.js', 'main', language: 'javascript');
      expect(
        gradeCandidate(
          caller,
          call('handle_request', 'proto'),
          method(
            'lib/router.js',
            'Router',
            'handle_request',
            language: 'javascript',
          ),
          scope: CallerScope(
            file: CallerFile(
              path: 'lib/express.js',
              language: 'javascript',
              imports: [imp('proto', './application')],
            ),
          ),
        ),
        CallGrade.weak,
      );
    });

    test('Rust: an aliased member falls through as its original name', () {
      final caller = fn('src/app.rs', 'run');
      final scope = CallerScope(
        file: CallerFile(
          path: 'src/app.rs',
          language: 'rust',
          imports: [
            imp('Error', 'crate::errors', original: 'ThrusterError'),
            imp('util', 'crate', original: 'util'),
          ],
        ),
      );
      expect(
        gradeCandidate(
          caller,
          path('new', 'Error'),
          method('src/errors.rs', 'ThrusterError', 'new'),
          scope: scope,
        ),
        CallGrade.strong,
      );
      expect(
        gradeCandidate(
          caller,
          path('new', 'Error'),
          method('src/errors.rs', 'Error', 'new'),
          scope: scope,
        ),
        CallGrade.rejected,
      );
      // `use crate::util;` then `util::f()`: the member is the module.
      expect(
        gradeCandidate(
          caller,
          path('f', 'util'),
          fn('src/util.rs', 'f'),
          scope: scope,
        ),
        CallGrade.strong,
      );
    });
  });

  group('where a type comes from', () {
    test('Go: fs http.FileSystem is not the repository\'s FileSystem', () {
      final caller = fn('fs.go', 'Dir', language: 'go');
      final open = method(
        'internal/fs/fs.go',
        'FileSystem',
        'Open',
        language: 'go',
      );
      Map<String, FileSymbols> files(ImportRef import, String type) => {
        'fs.go': FileSymbols(
          language: 'go',
          defs: [def('Dir', end: 3)],
          calls: [callAt('Open', receiver: 'fs', line: 2)],
          bindings: [
            LocalBinding(name: 'fs', line: 1, types: [type]),
          ],
          imports: [import],
          package: 'gin',
        ),
      };
      expect(
        edgesFrom(caller, [
          open,
        ], files(imp('http', 'net/http'), 'http.FileSystem')),
        isEmpty,
      );
      expect(
        edgesFrom(caller, [
          open,
        ], files(imp('fsx', 'example.com/x/internal/fs'), 'fsx.FileSystem')),
        ['internal/fs/fs.go#FileSystem.Open resolved'],
      );
    });

    test('Go: an unqualified type is one of the same package', () {
      final caller = fn('a/x.go', 'Run', language: 'go');
      final scope = CallerScope(
        locals: [
          bind('s', ['Server']),
        ],
        file: CallerFile(path: 'a/x.go', language: 'go', package: 'a'),
      );
      expect(
        gradeCandidate(
          caller,
          call('Handle', 's'),
          method('a/s.go', 'Server', 'Handle', language: 'go'),
          scope: scope,
        ),
        CallGrade.strong,
      );
      expect(
        gradeCandidate(
          caller,
          call('Handle', 's'),
          method('b/s.go', 'Server', 'Handle', language: 'go'),
          scope: scope,
        ),
        CallGrade.rejected,
      );
    });

    test('Rust: a path qualifier names the candidate\'s module', () {
      final caller = fn('src/main.rs', 'main');
      final scope = CallerScope(
        locals: [
          bind('f', ['fs.File']),
          bind('a', ['crate.app.App']),
        ],
        file: CallerFile(path: 'src/main.rs', language: 'rust'),
      );
      CallGrade g(String receiver, ChangeBlock target) => gradeCandidate(
        caller,
        call(target.name, receiver),
        target,
        scope: scope,
      );
      expect(g('f', method('src/fs.rs', 'File', 'read')), CallGrade.strong);
      expect(
        g('f', method('src/io/file.rs', 'File', 'read')),
        CallGrade.rejected,
      );
      expect(g('a', method('src/app.rs', 'App', 'get')), CallGrade.strong);
      expect(g('a', method('src/web.rs', 'App', 'get')), CallGrade.rejected);
    });

    test('Go: (SecureJSON{…}).WriteContentType(w) is constructed', () {
      final caller = fn('render/json.go', 'Render', language: 'go');
      final targets = [
        method(
          'render/json.go',
          'SecureJSON',
          'WriteContentType',
          language: 'go',
        ),
        method('render/json.go', 'JSON', 'WriteContentType', language: 'go'),
        method('render/xml.go', 'XML', 'WriteContentType', language: 'go'),
      ];
      expect(
        edgesFrom(caller, targets, {
          'render/json.go': FileSymbols(
            language: 'go',
            defs: [def('Render')],
            calls: [
              callAt(
                'WriteContentType',
                receiver: '(SecureJSON{Prefix:p,Data:d})',
              ),
            ],
            package: 'render',
          ),
          'render/xml.go': const FileSymbols(
            language: 'go',
            defs: [],
            calls: [],
            package: 'render',
          ),
        }),
        ['render/json.go#SecureJSON.WriteContentType resolved'],
      );
    });

    test(
      'constructed receivers are typed: new Foo(a).run() reaches a base',
      () {
        final caller = fn('src/a.ts', 'main', language: 'typescript');
        final types = TypeIndex(
          supertypes: {
            'Foo': {'Base'},
          },
        );
        expect(
          gradeCandidate(
            caller,
            call('run', 'new Foo(a)'),
            method('src/b.ts', 'Base', 'run', language: 'typescript'),
            types: types,
          ),
          CallGrade.plausible,
        );
      },
    );
  });

  group('imported type names (rows 19 and 25)', () {
    final caller = fn('src/v3/helpers.ts', 'check', language: 'typescript');
    final v3 = method(
      'src/v3/types.ts',
      'ZodType',
      'parse',
      language: 'typescript',
    );
    final v4 = method(
      'src/v4/schemas.ts',
      'ZodType',
      'parse',
      language: 'typescript',
    );
    FileSymbols helpers(CallRef c, {List<LocalBinding> bindings = const []}) =>
        FileSymbols(
          language: 'typescript',
          defs: [def('check', end: 3)],
          calls: [c],
          bindings: bindings,
          imports: [imp('ZodType', './types', original: 'ZodType')],
        );

    test('x: ZodType reaches the imported ZodType only', () {
      expect(
        edgesFrom(
          caller,
          [v3, v4],
          {
            'src/v3/helpers.ts': helpers(
              callAt('parse', receiver: 'x', line: 2),
              bindings: const [
                LocalBinding(name: 'x', line: 1, types: ['ZodType']),
              ],
            ),
          },
        ),
        ['src/v3/types.ts#ZodType.parse resolved'],
      );
    });

    test('ZodType.create() and new ZodType().parse() too', () {
      final create = [
        for (final path in ['src/v3/types.ts', 'src/v4/schemas.ts'])
          method(path, 'ZodType', 'create', language: 'typescript'),
      ];
      expect(
        edgesFrom(caller, create, {
          'src/v3/helpers.ts': helpers(
            callAt('create', receiver: 'ZodType', line: 2),
          ),
        }),
        ['src/v3/types.ts#ZodType.create resolved'],
      );
      expect(
        edgesFrom(
          caller,
          [v3, v4],
          {
            'src/v3/helpers.ts': helpers(
              callAt('parse', receiver: 'new ZodType()', line: 2),
            ),
          },
        ),
        ['src/v3/types.ts#ZodType.parse resolved'],
      );
    });

    test('Python: werkzeug\'s Response is not flask\'s', () {
      final app = fn('src/flask/app.py', 'make_response', language: 'python');
      final forceType = method(
        'src/flask/wrappers.py',
        'Response',
        'force_type',
        language: 'python',
      );
      List<String> edgesWith(ImportRef import) => edgesFrom(
        app,
        [forceType],
        {
          'src/flask/app.py': FileSymbols(
            language: 'python',
            defs: [def('make_response', end: 3)],
            calls: [callAt('force_type', receiver: 'Response', line: 2)],
            imports: [import],
          ),
        },
      );
      expect(
        edgesWith(imp('Response', 'werkzeug.wrappers', original: 'Response')),
        isEmpty,
      );
      expect(edgesWith(imp('Response', '.wrappers', original: 'Response')), [
        'src/flask/wrappers.py#Response.force_type resolved',
      ]);
    });

    test('Rust: exact and near imports both qualify', () {
      CallGrade gradeFrom(String from, String importSource, String target) =>
          gradeCandidate(
            fn(from, 'main'),
            call('get', 'app'),
            method(target, 'App', 'get'),
            scope: CallerScope(
              locals: [
                bind('app', ['App']),
              ],
              file: CallerFile(
                path: from,
                language: 'rust',
                imports: [imp('App', importSource, original: 'App')],
              ),
            ),
          );
      expect(
        gradeFrom('src/main.rs', 'crate::app', 'src/app/thruster_app.rs'),
        CallGrade.strong,
      );
      expect(
        gradeFrom(
          'examples/x.rs',
          'thruster',
          'thruster/src/app/thruster_app.rs',
        ),
        CallGrade.strong,
      );
      expect(
        gradeFrom('src/main.rs', 'crate::app', 'src/web/server.rs'),
        CallGrade.rejected,
      );
    });

    test('supertypes and trait implementations are not checked', () {
      final types = TypeIndex(
        supertypes: {
          'ZodType': {'ZodBase'},
        },
      );
      expect(
        gradeCandidate(
          caller,
          call('parse', 'x'),
          method('src/v4/base.ts', 'ZodBase', 'parse', language: 'typescript'),
          scope: CallerScope(
            locals: [
              bind('x', ['ZodType']),
            ],
            file: CallerFile(
              path: 'src/v3/helpers.ts',
              language: 'typescript',
              imports: [imp('ZodType', './types', original: 'ZodType')],
            ),
          ),
          types: types,
        ),
        CallGrade.plausible,
      );
    });
  });

  group('row 22: trait-qualified calls', () {
    final caller = fn('src/ctx.rs', 'new');
    FileSymbols calling(CallRef c) =>
        FileSymbols(language: 'rust', defs: [def('new', end: 3)], calls: [c]);

    test('Default::default() reaches no implementation', () {
      expect(
        edgesFrom(
          caller,
          [
            method('src/a.rs', 'A', 'default', qualifier: 'Default'),
            method('src/b.rs', 'B', 'default', qualifier: 'Default'),
          ],
          {
            'src/ctx.rs': calling(
              callAt('default', receiver: 'Default', viaPath: true, line: 2),
            ),
          },
        ),
        isEmpty,
      );
    });

    test('Handler::handle(x) is a weak, ambiguous edge', () {
      expect(
        edgesFrom(
          caller,
          [method('src/a.rs', 'A', 'handle', qualifier: 'Handler')],
          {
            'src/ctx.rs': calling(
              callAt('handle', receiver: 'Handler', viaPath: true, line: 2),
            ),
          },
        ),
        ['src/a.rs#A.handle@Handler ambiguous'],
      );
    });
  });

  group('nearest definer', () {
    // class A: def dumps / class B(A): def dumps / class C(B): def run.
    final caller = fn(
      'src/c.py',
      'run',
      scope: ['C'],
      kind: SymbolKind.method,
      language: 'python',
    );
    FileSymbols classes({
      required bool bDumps,
      bool bInit = false,
    }) => FileSymbols(
      language: 'python',
      defs: [
        def('A', kind: SymbolKind.type, end: 9),
        def('dumps', kind: SymbolKind.method, scope: ['A'], start: 2),
        def('__init__', kind: SymbolKind.constructor, scope: ['A'], start: 3),
        def('B', kind: SymbolKind.type, supertypes: ['A'], start: 10, end: 19),
        if (bDumps)
          def('dumps', kind: SymbolKind.method, scope: ['B'], start: 11),
        if (bInit)
          def(
            '__init__',
            kind: SymbolKind.constructor,
            scope: ['B'],
            start: 12,
          ),
      ],
      calls: const [],
    );
    ChangeBlock py(String type, String name, [SymbolKind? kind]) => fn(
      'src/ab.py',
      name,
      scope: [type],
      kind: kind ?? SymbolKind.method,
      language: 'python',
    );
    Map<String, FileSymbols> files(FileSymbols ab, CallRef c) => {
      'src/ab.py': ab,
      'src/c.py': FileSymbols(
        language: 'python',
        defs: [
          def('C', kind: SymbolKind.type, supertypes: ['B'], end: 9),
          def('run', kind: SymbolKind.method, scope: ['C'], start: 2, end: 4),
        ],
        calls: [c],
      ),
    };
    final selfDumps = callAt('dumps', receiver: 'self', line: 3);

    test('self.dumps() reaches the nearest override only', () {
      expect(
        edgesFrom(caller, [
          py('A', 'dumps'),
          py('B', 'dumps'),
        ], files(classes(bDumps: true), selfDumps)),
        ['src/ab.py#B.dumps resolved'],
      );
    });

    test('an unchanged nearest override hides the changed base', () {
      expect(
        edgesFrom(caller, [
          py('A', 'dumps'),
        ], files(classes(bDumps: true), selfDumps)),
        isEmpty,
      );
      // Without B.dumps, A.dumps is the nearest.
      expect(
        edgesFrom(caller, [
          py('A', 'dumps'),
        ], files(classes(bDumps: false), selfDumps)),
        ['src/ab.py#A.dumps resolved'],
      );
    });

    test('super().__init__() starts at the supertypes', () {
      final superInit = callAt('__init__', receiver: 'super()', line: 3);
      final aInit = py('A', '__init__', SymbolKind.constructor);
      expect(
        edgesFrom(caller, [
          aInit,
        ], files(classes(bDumps: false, bInit: true), superInit)),
        isEmpty,
      );
      expect(
        edgesFrom(caller, [aInit], files(classes(bDumps: false), superInit)),
        ['src/ab.py#A.__init__ resolved'],
      );
    });

    test('Rust: the inherent method wins over a trait implementation', () {
      final main = fn('src/main.rs', 'main');
      final inherent = method('src/app.rs', 'App', 'get');
      final viaTrait = method(
        'src/app.rs',
        'App',
        'get',
        qualifier: 'Testable',
      );
      final rust = {
        'src/main.rs': FileSymbols(
          language: 'rust',
          defs: [def('main', end: 3)],
          calls: [callAt('get', receiver: 'app', line: 2)],
          bindings: const [
            LocalBinding(name: 'app', line: 1, types: ['App']),
          ],
        ),
        'src/app.rs': FileSymbols(
          language: 'rust',
          defs: [
            def('App', kind: SymbolKind.impl, end: 4),
            def('get', kind: SymbolKind.method, scope: ['App'], start: 2),
            def('App', kind: SymbolKind.impl, qualifier: 'Testable', start: 5),
            def(
              'get',
              kind: SymbolKind.method,
              scope: ['App'],
              qualifier: 'Testable',
              start: 6,
            ),
          ],
          calls: const [],
        ),
      };
      expect(edgesFrom(main, [inherent, viaTrait], rust), [
        'src/app.rs#App.get resolved',
      ]);
      expect(edgesFrom(main, [viaTrait], rust), isEmpty);
    });

    test('overrides below the receiver\'s type are not affected', () {
      final types = TypeIndex.of([
        FileSymbols(
          language: 'python',
          defs: [
            def('Base', kind: SymbolKind.type, end: 3),
            def('run', kind: SymbolKind.method, scope: ['Base'], start: 2),
            def('Child', kind: SymbolKind.type, supertypes: ['Base'], start: 4),
            def('run', kind: SymbolKind.method, scope: ['Child'], start: 5),
          ],
          calls: const [],
        ),
      ]);
      expect(
        gradeCandidate(
          fn('src/m.py', 'main', language: 'python'),
          call('run', 'b'),
          method('src/x.py', 'Child', 'run', language: 'python'),
          scope: CallerScope(
            locals: [
              bind('b', ['Base']),
            ],
          ),
          types: types,
        ),
        CallGrade.weak,
      );
    });
  });

  group('name affinity covers the whole type name', () {
    for (final (receiver, type, name) in [
      ('err', 'SliceValidationError', 'Error'),
      ('request', 'ActixRequest', 'path'),
      ('runner', 'FlaskCliRunner', 'invoke'),
    ]) {
      test('$receiver.$name() does not reach $type.$name', () {
        expect(
          gradeCandidate(
            fn('src/a.x', 'main', language: 'toy'),
            call(name, receiver),
            method('src/b.x', type, name, language: 'toy'),
          ),
          CallGrade.rejected,
        );
      });
    }
  });

  group('round 6: near, values, test cases, namespaces, private', () {
    ChangeBlock ts(String path, String name, {SymbolKind? kind}) =>
        fn(path, name, language: 'typescript', kind: kind);
    FileSymbols tsFile(
      List<CallRef> calls, {
      List<ImportRef> imports = const [],
      List<SymbolDef> defs = const [],
    }) => FileSymbols(
      language: 'typescript',
      defs: [def('main', end: 9), ...defs],
      calls: calls,
      imports: imports,
    );

    test('import * as z from "zod": near is weak, private is unreachable', () {
      final caller = ts('packages/zod/src/v4/x.ts', 'main');
      final record = ts('packages/zod/src/core/memoizer.ts', 'record');
      final files = {
        'packages/zod/src/v4/x.ts': tsFile(
          [callAt('record', receiver: 'z', line: 2)],
          imports: [imp('z', 'zod')],
        ),
      };
      expect(edgesFrom(caller, [record], files), [
        'packages/zod/src/core/memoizer.ts#record ambiguous',
      ]);
      expect(
        resolveCalls(
          blocks: [caller, record],
          files: [
            FileCalls(
              path: 'packages/zod/src/v4/x.ts',
              head: files.values.single,
              ownerOf: (_, _) => caller.id,
            ),
            FileCalls(
              path: 'packages/zod/src/core/memoizer.ts',
              ownerOf: (_, _) => null,
              privateIds: {record.id},
            ),
          ],
        ),
        isEmpty,
      );
    });

    test('import * as z from "../index.js": z.string() is weak', () {
      final caller = ts('lib/src/v4/a.ts', 'main');
      expect(
        gradeCandidate(
          caller,
          call('string', 'z'),
          ts('lib/src/util/x.ts', 'string'),
          scope: CallerScope(
            file: CallerFile(
              path: 'lib/src/v4/a.ts',
              language: 'typescript',
              imports: [imp('z', '../index.js')],
            ),
          ),
        ),
        CallGrade.weak,
      );
    });

    test('a test("string") case is never a target', () {
      final caller = fn(
        'src/b.test.ts',
        'main',
        language: 'typescript',
        isTest: true,
      );
      final testCase = fn(
        'src/a.test.ts',
        'string',
        language: 'typescript',
        isTest: true,
      );
      expect(
        resolveCalls(
          blocks: [caller, testCase],
          files: [
            FileCalls(
              path: 'src/b.test.ts',
              head: tsFile(
                [callAt('string', receiver: 'z', line: 2)],
                // `./index.js` is near `src/a.test.ts`: only the flag keeps it out.
                imports: [imp('z', './index.js')],
              ),
              ownerOf: (_, _) => caller.id,
            ),
            FileCalls(
              path: 'src/a.test.ts',
              ownerOf: (_, _) => null,
              testCaseIds: {testCase.id},
            ),
          ],
        ),
        isEmpty,
      );
    });

    test('a describe("deepPartial") block shadows nothing', () {
      final caller = ts('src/partial.test.ts', 'main');
      final deepPartial = ts('src/helpers.ts', 'deepPartial');
      expect(
        edgesFrom(
          caller,
          [deepPartial],
          {
            'src/partial.test.ts': tsFile(
              [callAt('deepPartial', line: 2)],
              imports: [
                imp('deepPartial', './helpers', original: 'deepPartial'),
              ],
              defs: [
                const SymbolDef(
                  name: 'deepPartial',
                  kind: SymbolKind.function,
                  span: LineSpan(10, 20),
                  nameLine: 10,
                  isTestCase: true,
                ),
              ],
            ),
          },
        ),
        ['src/helpers.ts#deepPartial resolved'],
      );
    });

    test('test cases are no nearest definer and define no module name', () {
      final index = TypeIndex.of(
        const [],
        files: {
          'src/a.ts': const FileSymbols(
            language: 'typescript',
            defs: [
              SymbolDef(
                name: 'build',
                kind: SymbolKind.function,
                span: LineSpan(1, 3),
                nameLine: 1,
                isTestCase: true,
              ),
              SymbolDef(
                name: 'run',
                kind: SymbolKind.method,
                span: LineSpan(5, 6),
                nameLine: 5,
                scope: ['T'],
                isTestCase: true,
              ),
            ],
            calls: [],
          ),
        },
      );
      expect(index.file('src/a.ts')!.names, isEmpty);
      expect(index.nearestDefiner({'T'}, 'run'), isNull);
    });

    test('Rust: App::create().get("/b") is a value, not a module path', () {
      final caller = fn('examples/hello.rs', 'main');
      final get = fn('demo/src/app/testing_async.rs', 'get');
      final scope = CallerScope(
        file: CallerFile(
          path: 'examples/hello.rs',
          language: 'rust',
          imports: [
            imp('App', 'demo', original: 'App'),
            imp('query_params', 'demo', original: 'query_params'),
          ],
        ),
      );
      for (final receiver in [
        'App::create()',
        'App::<Req,Ctx>::create(x)',
        '_.query_params',
      ]) {
        expect(
          gradeCandidate(caller, path('get', receiver), get, scope: scope),
          CallGrade.rejected,
          reason: receiver,
        );
      }
      // A value is still an untyped receiver for methods.
      expect(
        gradeCandidate(
          caller,
          call('get_header', 'make().headers'),
          method('src/h.rs', 'Headers', 'get_header'),
        ),
        CallGrade.plausible,
      );
    });

    test('values and constructed receivers', () {
      for (final r in [
        'App::<A,B>::create(x)',
        'make().b',
        'xs[0]',
        '_.params',
      ]) {
        expect(prepareReceiver(r).isValue, isTrue, reason: r);
      }
      for (final r in ['super()', 'HyperServer::new(app)', 'self.app', 'Foo']) {
        expect(prepareReceiver(r).isValue, isFalse, reason: r);
      }
      expect(
        prepareReceiver('HyperServer::new(app)').constructed,
        'HyperServer',
      );
    });

    test('{util} from "../core/index.js": util.f() tries ../core/util', () {
      final caller = ts('src/v4/classic/schemas.ts', 'main');
      final ownPaths = ts('src/v4/core/util.ts', 'ownPaths');
      final files = {
        'src/v4/classic/schemas.ts': tsFile(
          [callAt('ownPaths', receiver: 'util', line: 2)],
          imports: [imp('util', '../core/index.js', original: 'util')],
        ),
      };
      expect(edgesFrom(caller, [ownPaths], files), [
        'src/v4/core/util.ts#ownPaths resolved',
      ]);
      expect(
        gradeCandidate(
          caller,
          call('ownPaths', 'util'),
          ownPaths,
          scope: CallerScope(
            file: CallerFile(
              path: 'src/v4/classic/schemas.ts',
              language: 'typescript',
              imports: [imp('util', '../core', original: 'util')],
            ),
          ),
        ),
        CallGrade.plausible,
      );
      expect(namespaceDirectory('./core/index.js'), './core');
      expect(namespaceDirectory('./core'), './core');
    });

    test('Default::default() in impl Node reaches Node\'s implementation', () {
      final caller = fn(
        'src/node.rs',
        'new',
        scope: ['Node'],
        kind: SymbolKind.method,
      );
      expect(
        edgesFrom(
          caller,
          [
            method('src/node.rs', 'Node', 'default', qualifier: 'Default'),
            method('src/other.rs', 'Other', 'default', qualifier: 'Default'),
          ],
          {
            'src/node.rs': FileSymbols(
              language: 'rust',
              defs: [
                def('new', kind: SymbolKind.method, scope: ['Node'], end: 3),
              ],
              calls: [
                callAt('default', receiver: 'Default', viaPath: true, line: 2),
              ],
            ),
          },
        ),
        ['src/node.rs#Node.default@Default ambiguous'],
      );
    });
  });

  group('Rust macros through imports', () {
    List<String> edgesOf(
      String from,
      ImportRef import,
      ChangeBlock target, {
      bool macro = true,
    }) => edgesFrom(
      fn(from, 'main'),
      [target],
      {
        from: FileSymbols(
          language: 'rust',
          defs: [def('main', end: 3)],
          calls: [callAt(import.name, isMacro: macro, line: 2)],
          imports: [import],
        ),
      },
    );
    ChangeBlock macro(String path, String name) =>
        fn(path, name, kind: SymbolKind.macro);

    test('use crate::pinbox reaches an exported macro in any file', () {
      expect(
        edgesOf(
          'src/app.rs',
          imp('pinbox', 'crate', original: 'pinbox'),
          macro('src/parser/middleware_traits.rs', 'pinbox'),
        ),
        ['src/parser/middleware_traits.rs#pinbox resolved'],
      );
    });

    test('use thruster::m reaches a companion crate\'s macro, weakly', () {
      expect(
        edgesOf(
          'examples/x.rs',
          imp('m', 'thruster', original: 'm'),
          macro('thruster-proc/src/lib.rs', 'm'),
        ),
        ['thruster-proc/src/lib.rs#m ambiguous'],
      );
    });

    test('the standard library still never matches', () {
      expect(
        edgesOf(
          'src/app.rs',
          imp('println', 'std', original: 'println'),
          macro('src/log.rs', 'println'),
        ),
        isEmpty,
      );
    });

    test('nothing changes for functions', () {
      expect(
        edgesOf(
          'examples/x.rs',
          imp('f', 'thruster', original: 'f'),
          fn('thruster-proc/src/lib.rs', 'f'),
          macro: false,
        ),
        isEmpty,
      );
    });
  });

  test('base-side calls use the base side\'s imports', () {
    final caller = const ChangeBlock(
      id: 'src/a.ts#main',
      kind: BlockKind.callable,
      changeType: ChangeType.modified,
      path: 'src/a.ts',
      name: 'main',
      qualifiedName: 'main',
      symbolKind: SymbolKind.function,
      headSpan: LineSpan(1, 3),
      baseSpan: LineSpan(1, 3),
      language: 'typescript',
    );
    final removed = const ChangeBlock(
      id: 'src/old.ts#helper',
      kind: BlockKind.callable,
      changeType: ChangeType.removed,
      path: 'src/old.ts',
      name: 'helper',
      qualifiedName: 'helper',
      symbolKind: SymbolKind.function,
      baseSpan: LineSpan(1, 3),
      language: 'typescript',
    );
    final edges = resolveCalls(
      blocks: [caller, removed],
      files: [
        FileCalls(
          path: 'src/a.ts',
          ownerOf: (_, _) => caller.id,
          base: FileSymbols(
            language: 'typescript',
            defs: [def('main', end: 3)],
            calls: [callAt('helper', line: 2)],
            imports: [imp('helper', './old', original: 'helper')],
          ),
          head: FileSymbols(
            language: 'typescript',
            defs: [def('main', end: 3)],
            calls: [callAt('helper', line: 2)],
            imports: [imp('helper', 'lodash', original: 'helper')],
          ),
        ),
      ],
    );
    expect(edges.map((e) => '${e.to} ${e.sites.single.side.name}'), [
      'src/old.ts#helper base',
    ]);
  });
}
