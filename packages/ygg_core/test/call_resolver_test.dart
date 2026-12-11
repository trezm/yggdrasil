import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

import 'support/fixtures.dart';
import 'support/resolution.dart';

void main() {
  // A Rust method `Server::caller` in src/a.rs.
  final caller = method('src/a.rs', 'Server', 'caller');

  CallGrade grade(
    CallRef c,
    ChangeBlock target, {
    ChangeBlock? from,
    CallerScope? scope,
    TypeIndex? types,
  }) => gradeCandidate(from ?? caller, c, target, scope: scope, types: types);

  group('rows of the table', () {
    test('0: code never targets test code; tests may', () {
      final testFn = fn('tests/a.rs', 'f', isTest: true);
      expect(grade(call('f'), testFn), CallGrade.rejected);
      final testCaller = fn('tests/b.rs', 'g', isTest: true);
      expect(grade(call('f'), testFn, from: testCaller), CallGrade.plausible);
    });

    test('2: a bare call of a local, parameter or nested function', () {
      final f = fn('src/a.rs', 'f');
      expect(
        grade(call('f'), f, scope: CallerScope(locals: [bind('f')])),
        CallGrade.rejected,
      );
      expect(
        grade(call('f'), f, scope: CallerScope(nestedFunctions: {'f'})),
        CallGrade.rejected,
      );
      // A file-level variable, or a receiver call, is not row 1.
      expect(
        grade(call('f'), f, scope: CallerScope(fileLevel: [bind('f')])),
        CallGrade.strong,
      );
      expect(
        grade(
          call('f', 'util'),
          fn('src/util.rs', 'f'),
          scope: CallerScope(locals: [bind('f')]),
        ),
        CallGrade.rejected,
      );
    });

    test('11: constructor calls, bare or qualified', () {
      final py = fn('m/a.py', 'caller', language: 'python');
      ChangeBlock init(String file, String type) => fn(
        file,
        '__init__',
        scope: [type],
        kind: SymbolKind.constructor,
        language: 'python',
      );
      // Bare: graded as a bare call of `Foo` defined where the type is.
      expect(
        grade(call('Foo'), init('m/a.py', 'Foo'), from: py),
        CallGrade.strong,
      );
      expect(
        grade(call('Foo'), init('m/b.py', 'Foo'), from: py),
        CallGrade.plausible,
      );
      final imported = CallerScope(
        file: CallerFile(
          path: 'm/a.py',
          language: 'python',
          imports: [
            imp('Foo', '.models', original: 'Foo'),
            imp('models', '.', original: 'models'),
          ],
        ),
      );
      expect(
        grade(
          call('Foo'),
          init('m/models.py', 'Foo'),
          from: py,
          scope: imported,
        ),
        CallGrade.strong,
      );
      expect(
        grade(
          call('Foo'),
          init('x/other.py', 'Foo'),
          from: py,
          scope: imported,
        ),
        CallGrade.rejected,
      );
      // Through a module: row 20 in Python, which has no row 21.
      expect(
        grade(
          call('Foo', 'models'),
          init('m/models.py', 'Foo'),
          from: py,
          scope: imported,
        ),
        CallGrade.strong,
      );
      expect(
        grade(call('Foo', 'models'), init('m/models.py', 'Foo'), from: py),
        CallGrade.rejected,
      );
      // Row 21 where a module can be reached without an import.
      final dart = fn('lib/a.dart', 'caller', language: 'dart');
      expect(
        grade(
          call('Foo', 'models'),
          fn(
            'lib/models.dart',
            'Foo',
            scope: ['Foo'],
            kind: SymbolKind.constructor,
            language: 'dart',
          ),
          from: dart,
        ),
        CallGrade.strong,
      );
      // Only constructors of that type.
      expect(
        grade(call('Foo'), init('m/a.py', 'Bar'), from: py),
        CallGrade.rejected,
      );
    });

    test('3: bare call, free function same file / other file', () {
      expect(grade(call('f'), fn('src/a.rs', 'f')), CallGrade.strong);
      expect(grade(call('f'), fn('src/b.rs', 'f')), CallGrade.plausible);
      expect(
        grade(
          call('f'),
          fn('src/a.rs', 'f', scope: ['m'], kind: SymbolKind.function),
        ),
        CallGrade.strong,
      );
    });

    test('9: bare call, implicit receiver: same scope / other type', () {
      for (final language in implicitReceiverLanguages) {
        final from = method('lib/a.x', 'Server', 'caller', language: language);
        expect(
          grade(call('f'), method('lib/b.x', 'Server', 'f'), from: from),
          CallGrade.strong,
          reason: language,
        );
        expect(
          grade(call('f'), method('lib/a.x', 'Client', 'f'), from: from),
          CallGrade.weak,
          reason: language,
        );
      }
    });

    test('10: bare call, other languages: method rejected', () {
      for (final language in ['rust', 'python', 'typescript', 'go', null]) {
        final from = method('a', 'Server', 'caller', language: language);
        expect(
          grade(call('f'), method('a', 'Server', 'f'), from: from),
          CallGrade.rejected,
          reason: language,
        );
      }
    });

    test('12: path keyword, free function same file / other file', () {
      expect(grade(path('f', 'self'), fn('src/a.rs', 'f')), CallGrade.strong);
      expect(
        grade(path('f', 'super'), fn('src/b.rs', 'f')),
        CallGrade.plausible,
      );
      expect(
        grade(path('f', 'crate'), fn('src/b.rs', 'f')),
        CallGrade.plausible,
      );
      // `crate::util::f()` is not a path keyword: module-name row.
      expect(
        grade(path('f', 'crate::util'), fn('src/util.rs', 'f')),
        CallGrade.strong,
      );
    });

    test('13: path keyword, method rejected', () {
      expect(
        grade(path('f', 'self'), method('src/a.rs', 'Server', 'f')),
        CallGrade.rejected,
      );
    });

    test('14: self-like receiver, same scope', () {
      for (final c in [
        call('f', 'self'),
        call('f', 'this'),
        call('f', 'cls'),
        call('f', '&mut self'),
        path('f', 'Self'),
      ]) {
        expect(
          grade(c, method('src/b.rs', 'Server', 'f')),
          CallGrade.strong,
          reason: '$c',
        );
      }
      // `super` is not self-like, `Self` only by path, `self` only by access.
      expect(
        grade(call('f', 'super'), method('src/a.rs', 'Server', 'f')),
        CallGrade.rejected,
      );
      expect(
        grade(call('f', 'Self'), method('src/a.rs', 'Server', 'f')),
        CallGrade.rejected,
      );
      expect(
        grade(path('f', 'self'), method('src/a.rs', 'Server', 'f')),
        CallGrade.rejected,
      );
    });

    test('15: method of a transitive supertype, by self or super', () {
      final types = TypeIndex(
        supertypes: {
          'Server': {'Base'},
          'Base': {'Root'},
        },
      );
      for (final r in ['self', 'super', 'super()']) {
        expect(
          grade(call('f', r), method('src/r.rs', 'Root', 'f'), types: types),
          CallGrade.strong,
          reason: r,
        );
      }
      expect(
        grade(
          call('f', 'self'),
          method('src/r.rs', 'Other', 'f'),
          types: types,
        ),
        CallGrade.rejected,
      );
    });

    test("16: the trait whose method P implements", () {
      final impl = fn(
        'src/a.rs',
        'caller',
        scope: ['Point'],
        qualifier: 'Shape',
      );
      expect(
        grade(
          call('area', 'self'),
          method('src/s.rs', 'Shape', 'area'),
          from: impl,
        ),
        CallGrade.plausible,
      );
      expect(
        grade(
          call('area', 'self'),
          method('src/s.rs', 'Other', 'area'),
          from: impl,
        ),
        CallGrade.rejected,
      );
    });

    test('17: implementations of the trait P belongs to; interfaces', () {
      final defaultMethod = method('src/s.rs', 'Shape', 'describe');
      expect(
        grade(
          call('area', 'self'),
          fn('src/p.rs', 'area', scope: ['Point'], qualifier: 'Shape'),
          from: defaultMethod,
        ),
        CallGrade.weak,
      );
      final types = TypeIndex(interfaces: {'Readable'});
      expect(
        grade(
          call('read', 'this'),
          method('src/r.ts', 'Readable', 'read'),
          types: types,
        ),
        CallGrade.weak,
      );
      expect(
        grade(
          call('read', 'this'),
          method('src/r.ts', 'Reader', 'read'),
          types: types,
        ),
        CallGrade.rejected,
      );
    });

    test('18: self-like or super, anything else', () {
      expect(grade(call('f', 'this'), fn('src/a.rs', 'f')), CallGrade.rejected);
      expect(
        grade(call('f', 'super'), fn('src/a.rs', 'f')),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('use_middleware', 'self'),
          method('src/x.rs', 'App', 'use_middleware'),
        ),
        CallGrade.rejected,
      );
    });

    test('19: last segment is the innermost scope name', () {
      final target = method('src/p.rs', 'Parser', 'parse');
      expect(grade(path('parse', 'Parser'), target), CallGrade.strong);
      expect(
        grade(path('parse', 'crate::parser::Parser'), target),
        CallGrade.strong,
      );
      expect(
        grade(
          path('f', 'm'),
          fn('src/x.rs', 'f', scope: ['m'], kind: SymbolKind.function),
        ),
        CallGrade.strong,
      );
      // A JS object `app.init = function () {}`.
      final js = fn('lib/a.js', 'caller', language: 'javascript');
      expect(
        grade(
          call('init', 'app'),
          method('lib/app.js', 'app', 'init'),
          from: js,
        ),
        CallGrade.strong,
      );
      expect(grade(path('parse', 'Lexer'), target), CallGrade.rejected);
    });

    test('21: module name of a free function, when it can be a module', () {
      // Dart and languages without import records: unless it is a local.
      final dart = fn('lib/a.dart', 'caller', language: 'dart');
      expect(
        grade(call('get', 'util'), fn('lib/util.dart', 'get'), from: dart),
        CallGrade.strong,
      );
      final toy = fn('lib/a.toy', 'caller', language: 'toy');
      expect(
        grade(call('get', 'util'), fn('web/util/index.toy', 'get'), from: toy),
        CallGrade.strong,
      );
      expect(
        grade(
          call('get', 'util'),
          fn('web/util/index.toy', 'get'),
          from: toy,
          scope: CallerScope(locals: [bind('util')]),
        ),
        CallGrade.rejected,
      );
      // Never in Go, Python and JS/TS: a module needs an import there.
      for (final language in ['go', 'python', 'javascript', 'typescript']) {
        final from = fn('lib/a.x', 'caller', language: language);
        expect(
          grade(call('get', 'util'), fn('web/util/index.x', 'get'), from: from),
          CallGrade.rejected,
          reason: language,
        );
      }
      // Rust reaches modules by path only.
      expect(
        grade(path('get', 'util'), fn('src/util.rs', 'get')),
        CallGrade.strong,
      );
      expect(
        grade(call('get', 'util'), fn('src/util.rs', 'get')),
        CallGrade.rejected,
      );
    });

    test('22: trait-qualified call', () {
      final handle = fn(
        'src/a.rs',
        'handle',
        scope: ['Point'],
        qualifier: 'Handler',
      );
      expect(grade(path('handle', 'Handler'), handle), CallGrade.weak);
      expect(grade(path('handle', 'Other'), handle), CallGrade.rejected);
      // A universal trait says nothing about the implementation.
      final fmt = fn('src/a.rs', 'fmt', scope: ['Point'], qualifier: 'Display');
      expect(grade(path('fmt', 'Display'), fmt), CallGrade.rejected);
    });

    test('23: receivers that name a type or namespace', () {
      expect(
        grade(path('new', 'Vec'), method('src/s.rs', 'Server', 'new')),
        CallGrade.rejected,
      );
      expect(
        grade(path('swap', 'mem'), method('src/b.rs', 'Buffer', 'swap')),
        CallGrade.rejected,
      );
      expect(
        grade(call('f', 'Foo'), method('src/a.rs', 'Bar', 'f')),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('find_path', 'Router'),
          method('src/a.rs', 'Tree', 'find_path'),
        ),
        CallGrade.rejected,
      );
    });

    test('24: literal receivers', () {
      final target = method('src/a.py', 'Text', 'strip_all');
      for (final r in ['"x"', "'x'", '[1,2]', '1', '{}', 'r"x"', 'None']) {
        expect(
          grade(call('strip_all', r), target),
          CallGrade.rejected,
          reason: r,
        );
      }
      expect(grade(call('strip_all', 'value'), target), CallGrade.weak);
    });

    test('25: typed receiver, its type', () {
      final scope = CallerScope(
        locals: [
          bind('s', ['Server']),
        ],
      );
      expect(
        grade(
          call('handle', 's'),
          method('src/s.rs', 'Server', 'handle'),
          scope: scope,
        ),
        CallGrade.strong,
      );
      // File-level bindings count too.
      expect(
        grade(
          call('handle', 's'),
          method('src/s.rs', 'Server', 'handle'),
          scope: CallerScope(
            fileLevel: [
              bind('s', ['Server']),
            ],
          ),
        ),
        CallGrade.strong,
      );
    });

    test('26: typed receiver, a supertype or a type argument', () {
      final types = TypeIndex(
        supertypes: {
          'Server': {'Base'},
        },
      );
      final scope = CallerScope(
        locals: [
          bind('s', ['Server']),
          bind('a', ['Arc', 'Foo']),
        ],
      );
      expect(
        grade(
          call('run', 's'),
          method('src/b.rs', 'Base', 'run'),
          scope: scope,
          types: types,
        ),
        CallGrade.plausible,
      );
      expect(
        grade(
          call('run', 'a'),
          method('src/f.rs', 'Foo', 'run'),
          scope: scope,
          types: types,
        ),
        CallGrade.plausible,
      );
    });

    test('27: typed receiver, a trait implementation or an override', () {
      final types = TypeIndex(
        supertypes: {
          'Special': {'Shape'},
        },
      );
      final scope = CallerScope(
        locals: [
          bind('s', ['Shape']),
        ],
      );
      expect(
        grade(
          call('area', 's'),
          fn('src/p.rs', 'area', scope: ['Point'], qualifier: 'Shape'),
          scope: scope,
          types: types,
        ),
        CallGrade.weak,
      );
      expect(
        grade(
          call('area', 's'),
          method('src/p.rs', 'Special', 'area'),
          scope: scope,
          types: types,
        ),
        CallGrade.weak,
      );
    });

    test('28: typed receiver, anything else', () {
      final scope = CallerScope(
        locals: [
          bind('s', ['Server']),
        ],
      );
      expect(
        grade(
          call('use_middleware', 's'),
          method('src/a.rs', 'App', 'use_middleware'),
          scope: scope,
        ),
        CallGrade.rejected,
      );
      // Conflicting declared types make the receiver untyped again.
      final conflicting = CallerScope(
        locals: [
          bind('s', ['Server']),
          bind('s', ['App']),
        ],
      );
      expect(
        grade(
          call('use_middleware', 's'),
          method('src/a.rs', 'App', 'use_middleware'),
          scope: conflicting,
        ),
        CallGrade.weak,
      );
    });

    test('a binding of the caller shadows a file-level one', () {
      final shadowed = CallerScope(
        locals: [
          bind('s', ['Server']),
        ],
        fileLevel: [
          bind('s', ['App']),
        ],
      );
      expect(
        grade(
          call('handle', 's'),
          method('src/a.rs', 'Server', 'handle'),
          scope: shadowed,
        ),
        CallGrade.strong,
      );
      expect(
        grade(
          call('handle', 's'),
          method('src/a.rs', 'App', 'handle'),
          scope: shadowed,
        ),
        CallGrade.rejected,
      );
      // An untyped local hides the file-level type: the receiver is unknown
      // and rows 22-25 apply.
      final untyped = CallerScope(
        locals: [bind('s')],
        fileLevel: [
          bind('s', ['App']),
        ],
      );
      expect(
        grade(
          call('use_middleware', 's'),
          method('src/a.rs', 'App', 'use_middleware'),
          scope: untyped,
        ),
        CallGrade.weak,
      );
      // Without the local, the file-level type applies.
      expect(
        grade(
          call('use_middleware', 's'),
          method('src/a.rs', 'App', 'use_middleware'),
          scope: CallerScope(
            fileLevel: [
              bind('s', ['App']),
            ],
          ),
        ),
        CallGrade.strong,
      );
    });

    test('29: untyped receiver named like the type', () {
      expect(
        grade(call('parse', 'parser'), method('src/p.rs', 'Parser', 'parse')),
        CallGrade.plausible,
      );
      expect(
        grade(
          call('get', 'self.http_client'),
          method('src/h.rs', 'HttpClient', 'get'),
        ),
        CallGrade.plausible,
      );
      expect(
        grade(
          call('parse', 'parser'),
          fn('src/parser.py', 'parse', language: 'python'),
        ),
        CallGrade.rejected,
      );
    });

    test('30: untyped receiver with name affinity', () {
      final go = fn('ctx.go', 'caller', language: 'go');
      expect(
        grade(
          call('Render', 'c'),
          method('ctx.go', 'Context', 'Render'),
          from: go,
        ),
        CallGrade.weak,
      );
      expect(
        grade(
          call('Render', 'x'),
          method('ctx.go', 'Context', 'Render'),
          from: go,
        ),
        CallGrade.rejected,
      );
    });

    test('31: untyped receiver, distinctive name', () {
      final target = method('src/e.rs', 'Engine', 'use_middleware');
      expect(grade(call('use_middleware', 'app'), target), CallGrade.weak);
      expect(grade(call('use_middleware', '(a+b)'), target), CallGrade.weak);
      // Not when T implements a trait, nor for protocol methods.
      expect(
        grade(
          call('use_middleware', 'app'),
          fn('src/e.rs', 'use_middleware', scope: ['Engine'], qualifier: 'Tr'),
        ),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('to_string', 'app'),
          method('src/e.rs', 'Engine', 'to_string'),
        ),
        CallGrade.rejected,
      );
    });

    test('32: untyped receiver, anything else', () {
      expect(
        grade(call('get', 'cache'), method('src/h.rs', 'Store', 'get')),
        CallGrade.rejected,
      );
      expect(
        grade(call('find_all', 'x'), fn('src/a.rs', 'find_all')),
        CallGrade.rejected,
      );
      expect(
        grade(call('strip', '(a+b)'), fn('src/a.rs', 'strip')),
        CallGrade.rejected,
      );
    });

    test('methods without a scope match none of rows 14-18 and 25-31', () {
      final anonymous = fn(
        'lib/a.js',
        'use_middleware',
        kind: SymbolKind.method,
      );
      expect(
        grade(call('use_middleware', 'this'), anonymous),
        CallGrade.rejected,
      );
      expect(
        grade(call('use_middleware', 'app'), anonymous),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('use_middleware', 'app'),
          anonymous,
          scope: CallerScope(
            locals: [
              bind('app', ['App']),
            ],
          ),
        ),
        CallGrade.rejected,
      );
    });
  });

  group('regressions from the evaluation', () {
    test('os.environ.get() does not reach SecureCookieSession.get', () {
      final py = fn('app.py', 'caller', language: 'python');
      expect(
        grade(
          call('get', 'os.environ'),
          method('flask/sessions.py', 'SecureCookieSession', 'get'),
          from: py,
        ),
        CallGrade.rejected,
      );
    });

    test('args.into() does not reach Box::into@Into', () {
      expect(
        grade(
          call('into', 'args'),
          fn('src/b.rs', 'into', scope: ['Box'], qualifier: 'Into'),
        ),
        CallGrade.rejected,
      );
    });

    test('context.extra.get() does not reach OpenAPIApp::get', () {
      expect(
        grade(
          call('get', 'context.extra'),
          method('src/o.rs', 'OpenAPIApp', 'get'),
        ),
        CallGrade.rejected,
      );
    });

    test('Go c.Render() inside Context.HTML does not reach HTML.Render', () {
      final html = method('context.go', 'Context', 'HTML', language: 'go');
      final target = method('render/html.go', 'HTML', 'Render', language: 'go');
      expect(
        grade(
          call('Render', 'c'),
          target,
          from: html,
          scope: CallerScope(
            locals: [
              bind('c', ['Context']),
            ],
          ),
        ),
        CallGrade.rejected,
      );
      expect(
        grade(call('Render', 'c'), target, from: html),
        CallGrade.rejected,
      );
    });

    test('t.Run, require.Error and io.Copy do not reach methods', () {
      final go = fn('gin_test.go', 'TestX', language: 'go', isTest: true);
      expect(
        grade(call('Run', 't'), method('gin.go', 'Engine', 'Run'), from: go),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('Error', 'require'),
          method('errors.go', 'Error', 'Error'),
          from: go,
        ),
        CallGrade.rejected,
      );
      expect(
        grade(
          call('Error', 'require'),
          method('ctx.go', 'Context', 'Error'),
          from: go,
        ),
        CallGrade.rejected,
      );
      expect(
        grade(call('Copy', 'io'), method('w.go', 'Writer', 'Copy'), from: go),
        CallGrade.rejected,
      );
    });

    test('self.body() in Request does not reach BasicActixContext::body', () {
      final from = method('src/request.rs', 'Request', 'read');
      expect(
        grade(
          call('body', 'self'),
          method('src/actix.rs', 'BasicActixContext', 'body'),
          from: from,
        ),
        CallGrade.rejected,
      );
    });

    test("this.get('Link') in res.links does not reach req.get", () {
      final from = method(
        'lib/response.js',
        'res',
        'links',
        language: 'javascript',
      );
      expect(
        grade(
          call('get', 'this'),
          method('lib/request.js', 'req', 'get', language: 'javascript'),
          from: from,
        ),
        CallGrade.rejected,
      );
    });

    test('App::<u32>::create(2) reaches App::create', () {
      expect(
        grade(
          path('create', 'App::<u32>'),
          method('src/app.rs', 'App', 'create'),
        ),
        CallGrade.strong,
      );
    });

    test('(a + b).strip() does not reach a free function strip', () {
      final py = fn('a.py', 'caller', language: 'python');
      expect(
        grade(
          call('strip', '(a + b)'),
          fn('a.py', 'strip', language: 'python'),
          from: py,
        ),
        CallGrade.rejected,
      );
    });
  });

  test('receiver normalisation and segments', () {
    expect(normalizeReceiver(' & mut self '), 'self');
    expect(normalizeReceiver('&mutself'), 'self');
    expect(normalizeReceiver('mutex'), 'mutex');
    expect(normalizeReceiver('a.b(x, f(y))!'), 'a.b');
    expect(normalizeReceiver('App::<u32>'), 'App');
    expect(normalizeReceiver('Vec::<T>'), 'Vec');
    expect(normalizeReceiver('foo::<T>()'), 'foo');
    expect(normalizeReceiver('a::<HashMap<K, V>>::b'), 'a::b');
    expect(normalizeReceiver('Box<dyn Fn() -> u8>'), 'Box');
    expect(normalizeReceiver('a->b'), 'a->b');
    expect(normalizeReceiver('(a + b)'), 'a+b');
    // Wrapping parentheses, `new` / `await`, composite literals.
    expect(normalizeReceiver('(await load())'), 'load');
    expect(normalizeReceiver('(SecureJSON{Prefix:p,Data:d})'), 'SecureJSON');
    final constructed = {
      '(SecureJSON{Prefix:p,Data:d})': 'SecureJSON',
      'Foo{X:1}': 'Foo',
      '(&Foo{x})': 'Foo',
      'render.JSON{Data:d}': 'render.JSON',
      'new Foo(a)': 'Foo',
      'new db.Batch()': 'db.Batch',
      'new Foo': 'Foo',
      'Foo(a)': 'Foo',
      'Foo::new(a)': 'Foo',
      'Foo::<T>::default()': 'Foo',
      'Foo::new(a)?': 'Foo',
      'foo(a)': null,
      'a.b(x)': null,
      '(await load())': null,
      '{a:1}': null,
      'self.client': null,
    };
    constructed.forEach(
      (r, type) => expect(prepareReceiver(r).constructed, type, reason: r),
    );
    expect(normalizeReceiver('super()'), 'super');
    expect(lastSegment('a?.b'), 'b');
    expect(lastSegment('a->b'), 'b');
    expect(receiverSegments('crate::util'), ['crate', 'util']);
    expect(moduleNamesOf('src/util/mod.rs'), {'mod', 'util'});
  });

  group('name affinity', () {
    test('word splitting', () {
      expect(splitWords('BasicHyperContext'), ['basic', 'hyper', 'context']);
      expect(splitWords('HTTPServer'), ['http', 'server']);
      expect(splitWords('app_ctx'), ['app', 'ctx']);
      expect(splitWords('findCaseInsensitivePath'), [
        'find',
        'case',
        'insensitive',
        'path',
      ]);
    });

    test('short and long receivers', () {
      expect(hasNameAffinity('rg', 'RouterGroup'), isTrue);
      expect(hasNameAffinity('c', 'Context'), isTrue);
      expect(hasNameAffinity('w', 'responseWriter'), isTrue);
      expect(hasNameAffinity('c', 'SecureCookieSession'), isFalse);
      expect(hasNameAffinity('t', 'Engine'), isFalse);
      expect(hasNameAffinity('c', 'BasicContext'), isTrue);
      expect(hasNameAffinity('hsc', 'HttpServerConfig'), isTrue);
      expect(hasNameAffinity('ctx', 'Context'), isTrue);
      expect(hasNameAffinity('app_ctx', 'AppContext'), isTrue);
      expect(hasNameAffinity('req', 'Request'), isTrue);
      // The receiver must stand for the whole name.
      expect(hasNameAffinity('ctx', 'AppContext'), isFalse);
      expect(hasNameAffinity('server', 'SSLHyperServer'), isFalse);
      expect(hasNameAffinity('request', 'ActixRequest'), isFalse);
      expect(hasNameAffinity('err', 'SliceValidationError'), isFalse);
      expect(hasNameAffinity('runner', 'FlaskCliRunner'), isFalse);
      expect(hasNameAffinity('extra', 'OpenAPIApp'), isFalse);
      expect(hasNameAffinity('ctx_app', 'AppContext'), isFalse);
    });

    test('distinctive names', () {
      expect(isDistinctiveName('use_middleware'), isTrue);
      expect(isDistinctiveName('findCaseInsensitivePath'), isTrue);
      expect(isDistinctiveName('get'), isFalse);
      expect(isDistinctiveName('to_string'), isFalse);
      // Digit runs are not words for distinctiveness.
      expect(isDistinctiveName('sha256'), isFalse);
      expect(isDistinctiveName('utf8'), isFalse);
      expect(isDistinctiveName('handle2'), isFalse);
      expect(isDistinctiveName('sha256_digest'), isTrue);
    });

    test('affinity still uses digit words', () {
      expect(splitWords('sha256'), ['sha', '256']);
      expect(hasNameAffinity('utf8_decoder', 'Utf8Decoder'), isTrue);
      expect(hasNameAffinity('sha256', 'Sha256'), isTrue);
      expect(hasNameAffinity('sha256', 'Sha256Hasher'), isFalse);
    });
  });

  group('resolver regressions', () {
    CallResolution resolve(
      ChangeBlock from,
      List<ChangeBlock> blocks,
      CallRef c,
    ) => NameCallResolver([
      from,
      ...blocks,
    ], TypeIndex()).resolve(from, c, CallerScope.empty);

    test('bare helper() in a Python method links to the module function', () {
      final from = method('m/a.py', 'C', 'run', language: 'python');
      final sibling = method('m/a.py', 'C', 'helper', language: 'python');
      final module = fn('m/a.py', 'helper', language: 'python');
      expect(resolve(from, [sibling, module], call('helper')).targets, [
        module.id,
      ]);
      expect(resolve(from, [sibling], call('helper')).targets, isEmpty);
    });

    test('in Dart a same-scope method shadows the free function', () {
      final from = method('lib/a.dart', 'C', 'run', language: 'dart');
      final sibling = method('lib/a.dart', 'C', 'helper', language: 'dart');
      final free = fn('lib/a.dart', 'helper', language: 'dart');
      final r = resolve(from, [sibling, free], call('helper'));
      expect(r.targets, [sibling.id]);
      expect(r.confidence, EdgeConfidence.resolved);
      // Without the sibling, the free function is found.
      expect(resolve(from, [free], call('helper')).targets, [free.id]);
    });

    test('Foo(...) in Python links to Foo.__init__; listed once', () {
      final from = fn('m/a.py', 'main', language: 'python');
      final init = fn(
        'm/foo.py',
        '__init__',
        scope: ['Foo'],
        kind: SymbolKind.constructor,
      );
      final r = resolve(from, [init], call('Foo'));
      expect(r.targets, [init.id]);
      expect(r.confidence, EdgeConfidence.resolved);
      final dart = fn('lib/a.dart', 'main', language: 'dart');
      final ctor = fn(
        'lib/foo.dart',
        'Foo',
        scope: ['Foo'],
        kind: SymbolKind.constructor,
      );
      expect(resolve(dart, [ctor], call('Foo')).targets, [ctor.id]);
    });

    test('Vec::new() and m::f()', () {
      final newFn = method('src/server.rs', 'Server', 'new');
      expect(resolve(caller, [newFn], path('new', 'Vec')).targets, isEmpty);
      final inline = fn(
        'src/x.rs',
        'f',
        scope: ['m'],
        kind: SymbolKind.function,
      );
      expect(resolve(caller, [inline], path('f', 'm')).targets, [inline.id]);
    });
  });

  group('selection', () {
    CallResolution resolve(List<ChangeBlock> blocks, CallRef c) =>
        NameCallResolver([
          ...blocks,
          caller,
        ], TypeIndex()).resolve(caller, c, CallerScope.empty);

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

    test('several targets of the best grade are ambiguous', () {
      final r = resolve([fn('x/b.rs', 'f'), fn('y/c.rs', 'f')], call('f'));
      expect(r.targets, hasLength(2));
      expect(r.confidence, EdgeConfidence.ambiguous);
    });

    test('a single weak target is ambiguous', () {
      final r = resolve([
        method('src/a.rs', 'Other', 'do_work'),
      ], call('do_work', 'value'));
      expect(r.targets, hasLength(1));
      expect(r.confidence, EdgeConfidence.ambiguous);
    });

    test('locality narrows ties: same file, else same directory', () {
      final sameDir = method('src/b.rs', 'B', 'get_item');
      final elsewhere = method('lib/c.rs', 'C', 'get_item');
      final sameFile = method('src/a.rs', 'A', 'get_item');
      expect(resolve([sameDir, elsewhere], call('get_item', 'v')).targets, [
        sameDir.id,
      ]);
      expect(
        resolve([sameDir, elsewhere, sameFile], call('get_item', 'v')).targets,
        [sameFile.id],
      );
    });

    test('more than three weak candidates leave the call unresolved', () {
      List<ChangeBlock> methods(int n) => [
        for (var i = 0; i < n; i++) method('m$i/x.rs', 'T$i', 'run_job'),
      ];
      final three = resolve(methods(3), call('run_job', 'job'));
      expect(three.targets, hasLength(3));
      expect(three.confidence, EdgeConfidence.ambiguous);
      expect(resolve(methods(4), call('run_job', 'job')).targets, isEmpty);
      final narrowed = resolve([
        ...methods(4),
        method('src/z.rs', 'Z', 'run_job'),
      ], call('run_job', 'job'));
      expect(narrowed.targets, ['src/z.rs#Z.run_job']);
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
      expect(edges.first.sites.map((s) => (s.side, s.line, s.column)), [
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
          'start()\nfn same\n  start()\nend\nfn start\nend\n',
          'start()\nfn same\n  start()\nend\nfn start\n  x = 1\nend\n',
        ),
      });
      expect(a.graph.edges, isEmpty);
    });

    test(
      'bindings: parameters, locals, file-level variables, nested functions',
      () {
        final a = analyze({
          'f.toy': (
            src('''
let global: Server
class Server
  fn handle
  end
  fn close
  end
end
fn helper
end
fn run(s: Server, helper)
  s.handle()
  helper()
end
fn stop
  global.close()
end
fn other
  fn helper
  end
  let s
  helper()
  s.handle()
end
'''),
            src('''
let global: Server
class Server
  fn handle
    a()
  end
  fn close
    a()
  end
end
fn helper
  a()
end
fn run(s: Server, helper)
  s.handle()
  helper()
  a()
end
fn stop
  global.close()
  a()
end
fn other
  fn helper
  end
  let s
  helper()
  s.handle()
  a()
end
'''),
          ),
        });
        // `run`'s typed `s` is invisible in `other`, whose untyped `s` only has
        // name affinity with `Server`; `helper()` calls a parameter in `run`
        // and a nested function in `other`.
        expect(
          a.graph.edges.map((e) => '${e.from} -> ${e.to} ${e.confidence.name}'),
          [
            'f.toy#run -> f.toy#Server.handle resolved',
            'f.toy#stop -> f.toy#Server.close resolved',
            'f.toy#other -> f.toy#Server.handle ambiguous',
          ],
        );
      },
    );

    test('5,000 changed functions resolve in well under two seconds', () {
      final text = StringBuffer('class Server\n  fn handle_it\n  end\nend\n');
      for (var i = 0; i < 5000; i++) {
        text.write(
          'fn f$i(p: Server, q)\n'
          '  let x: Server\n'
          '  let y\n'
          '  x.handle_it()\n'
          '  f${i + 1}()\n'
          'end\n',
        );
      }
      final file = fileOf('big.toy', null, text.toString());
      final attribution = attributeFile(
        file.change,
        headSymbols: file.headSymbols,
      );
      final watch = Stopwatch()..start();
      final edges = resolveCalls(
        blocks: attribution.blocks,
        files: [FileCalls.of(attribution, head: file.headSymbols)],
      );
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(2000));
      // Each f_i calls Server.handle_it and f_(i+1) (absent for the last).
      expect(edges, hasLength(9999));
      expect(
        edges.where(
          (e) =>
              e.to == 'big.toy#Server.handle_it' &&
              e.confidence == EdgeConfidence.resolved,
        ),
        hasLength(5000),
      );
    });

    test('a pair with mixed confidences is resolved', () {
      final edges = resolveCalls(
        blocks: [
          caller,
          method('src/a.rs', 'Other', 'do_it'),
          fn('x/y.rs', 'do_it'),
        ],
        files: [
          FileCalls(
            ownerOf: (_, _) => caller.id,
            head: const FileSymbols(
              language: 'javascript',
              defs: [],
              calls: [
                CallRef(
                  name: 'do_it',
                  receiver: 'v',
                  line: 3,
                  column: 0,
                  endColumn: 1,
                ),
                CallRef(name: 'do_it', line: 2, column: 4, endColumn: 5),
              ],
            ),
          ),
        ],
      );
      expect(edges.map((e) => (e.to, e.confidence, e.sites.length)), [
        ('x/y.rs#do_it', EdgeConfidence.resolved, 1),
        ('src/a.rs#Other.do_it', EdgeConfidence.ambiguous, 1),
      ]);
    });

    test('the resolver can be replaced', () {
      final target = fn('src/b.rs', 'anything');
      final edges = resolveCalls(
        blocks: [caller, target],
        files: [
          FileCalls(
            ownerOf: (_, _) => caller.id,
            head: FileSymbols(
              language: 'rust',
              defs: const [],
              calls: [call('zzz')],
            ),
          ),
        ],
        resolverFactory: (_, _) => _Fixed(target.id),
      );
      expect(edges.single.to, target.id);
    });
  });
}

final class _Fixed implements CallResolver {
  _Fixed(this.target);

  final String target;

  @override
  CallResolution resolve(ChangeBlock caller, CallRef call, CallerScope scope) =>
      CallResolution([target], EdgeConfidence.resolved);
}
