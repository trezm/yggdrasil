import 'package:test/test.dart';
import 'package:ygg_core/ygg_core.dart';

const exact = ImportMatch.exact;
const near = ImportMatch.near;
const none = ImportMatch.none;

/// Checks `source → file: match` cases for imports made in [fromPath].
void expectMatches(
  String language,
  String fromPath,
  Map<(String, String), ImportMatch> cases, {
  Map<String, String> packages = const {},
  Map<String, List<String>> modules = const {},
}) {
  cases.forEach((key, expected) {
    final (source, file) = key;
    expect(
      matchImport(
        language: language,
        source: source,
        fromPath: fromPath,
        filePath: file,
        fileModules: modules[file] ?? const [],
        filePackage: packages[file],
      ),
      expected,
      reason: '$source → $file',
    );
  });
}

void main() {
  test('JS/TS relative: the file, its index, or its directory tree', () {
    for (final language in jsLanguages) {
      expectMatches(language, 'src/app/a.ts', {
        ('./build', 'src/app/build.ts'): exact,
        ('./build.js', 'src/app/build.ts'): exact,
        ('./lib', 'src/app/lib/index.ts'): exact,
        ('../util/x', 'src/util/x.js'): exact,
        // Under the directory that contains the resolved module.
        ('./lib', 'src/app/lib/impl.ts'): near,
        ('./build', 'src/app/other.ts'): near,
        ('../util/x', 'src/util/y/z.ts'): near,
        ('../util/x', 'src/other/x.ts'): none,
        ('./build', 'bench/build.ts'): none,
      });
    }
  });

  test('JS/TS packages and aliases', () {
    expectMatches('typescript', 'src/a.ts', {
      ('@/lib/x', 'src/lib/x.ts'): exact,
      ('@scope/pkg/sub', 'packages/scope/pkg/sub/index.ts'): exact,
      // One segment: never exact; near when it is a directory or the stem.
      ('zod', 'packages/zod/src/types.ts'): near,
      ('zod', 'src/zod.ts'): near,
      ('esbuild', 'packages/x/build.ts'): none,
      ('@scope/pkg/sub', 'packages/pkg/other.ts'): near,
      ('node:fs', 'src/fs/index.ts'): none,
    });
  });

  test('Python relative: from the caller\'s package, one level per dot', () {
    expectMatches('python', 'src/flask/app.py', {
      ('.', 'src/flask/__init__.py'): exact,
      ('.json', 'src/flask/json/__init__.py'): exact,
      ('.helpers', 'src/flask/helpers.py'): exact,
      ('..x.y', 'src/x/y.py'): exact,
      ('.', 'src/flask/json/provider.py'): near,
      ('.json', 'src/flask/json/provider.py'): near,
      ('.json', 'src/flask/helpers.py'): none,
      ('..x', 'src/flask/x.py'): none,
    });
  });

  test('Python absolute: anchored at the root or a source directory', () {
    expectMatches('python', 'src/flask/app.py', {
      ('flask.json', 'src/flask/json/__init__.py'): exact,
      ('flask.json', 'src/flask/json.py'): exact,
      ('flask', 'src/flask/__init__.py'): exact,
      ('flask', 'lib/flask.py'): exact,
      ('flask', 'flask/__init__.py'): exact,
      ('flask', 'python/flask/x.py'): near,
      ('flask', 'src/flask/json/__init__.py'): near,
      // `json` is the standard library's: a nested `flask/json` is no match.
      ('json', 'src/flask/json/__init__.py'): none,
      ('json', 'src/flask/json.py'): none,
      ('a.b', 'src/a/b/c.py'): near,
      ('a.b', 'src/x/a.py'): none,
    });
  });

  test('Go: the last directories, or the package clause at the root', () {
    expectMatches(
      'go',
      'gin.go',
      {
        ('example.com/x/internal/fs', 'internal/fs/fs.go'): exact,
        ('example.com/x/render', 'render/json.go'): exact,
        ('github.com/gin-gonic/gin', 'gin.go'): exact,
        ('github.com/gin-gonic/gin/v2', 'context.go'): exact,
        ('gopkg.in/yaml.v3', 'yaml/decode.go'): exact,
        ('example.com/x/internal/fs', 'other/fs/fs.go'): none,
        ('example.com/x/fs', 'internal/fs/fs.go'): none,
        // The standard library never matches.
        ('net/http', 'internal/http/fs.go'): none,
        ('io/fs', 'internal/fs/fs.go'): none,
      },
      packages: {'gin.go': 'gin', 'context.go': 'gin'},
    );
  });

  test('Rust: module names, inline modules, path keywords, std', () {
    expectMatches(
      'rust',
      'src/app.rs',
      {
        ('crate::util', 'src/util.rs'): exact,
        ('crate::util', 'src/util/mod.rs'): exact,
        ('super::errors', 'src/errors.rs'): exact,
        ('crate::errors', 'src/lib.rs'): exact,
        ('thruster::core', 'thruster/src/core/request.rs'): exact,
        ('thruster::core', 'thruster/src/app.rs'): near,
        ('crate', 'src/anything.rs'): near,
        ('super', 'src/anything.rs'): near,
        ('crate::util', 'src/other.rs'): none,
        ('std::fs', 'src/fs.rs'): none,
        ('::std', 'src/std.rs'): none,
        ('core::fmt', 'src/fmt.rs'): none,
      },
      modules: {
        'src/lib.rs': ['errors'],
      },
    );
  });

  test('Dart: package URIs and relative URIs', () {
    expectMatches('dart', 'lib/src/a.dart', {
      ('package:p/src/x.dart', 'lib/src/x.dart'): exact,
      ('package:p/src/x.dart', 'p/lib/y.dart'): near,
      ('x.dart', 'lib/src/x.dart'): exact,
      ('../y.dart', 'lib/y.dart'): exact,
      ('x.dart', 'lib/src/z.dart'): near,
      ('dart:async', 'lib/async.dart'): none,
    });
  });

  test('languages without import rules match nothing', () {
    expect(
      matchImport(
        language: 'toy',
        source: 'a',
        fromPath: 'x',
        filePath: 'a.toy',
      ),
      none,
    );
  });

  test('modules extended by members and receivers', () {
    expect(extendModule('python', '.', ['json']), '.json');
    expect(extendModule('python', 'a.b', ['c']), 'a.b.c');
    expect(extendModule('rust', '', ['a']), 'a');
    expect(extendModule('rust', 'crate', ['util', 'x']), 'crate::util::x');
    expect(extendModule('typescript', './m', ['x']), './m/x');
    expect(extendModule('go', 'net/http', const []), 'net/http');
  });

  test('module keys find the files an import can name exactly', () {
    expect(moduleKey('python', '.json', 'src/flask/app.py'), 'json');
    expect(moduleKey('python', '.', 'src/flask/app.py'), 'flask');
    expect(moduleKey('python', 'flask.json', 'src/flask/app.py'), 'json');
    expect(moduleKey('typescript', './lib/index', 'src/a.ts'), 'lib');
    expect(moduleKey('typescript', '@scope/pkg', 'src/a.ts'), 'pkg');
    expect(moduleKey('go', 'example.com/x/y/v2', 'a.go'), 'y');
    expect(moduleKey('go', 'net/http', 'a.go'), isNull);
    expect(moduleKey('rust', 'crate::util', 'src/a.rs'), 'util');
    expect(moduleKey('rust', 'crate', 'src/a.rs'), isNull);
    expect(moduleKey('dart', 'package:p/src/x.dart', 'lib/a.dart'), 'x');
  });
}
