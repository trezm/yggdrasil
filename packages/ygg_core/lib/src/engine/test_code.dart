/// Recognising test, benchmark and fixture code (design §1.1).
library;

/// Directory names whose contents are test, benchmark, example or fixture
/// code.
const testDirectories = {
  'test',
  'tests',
  '__tests__',
  'spec',
  'specs',
  'testing',
  'testdata',
  'testutil',
  'testutils',
  'fixtures',
  'mocks',
  '__mocks__',
  'e2e',
  'bench',
  'benches',
  'benchmark',
  'benchmarks',
  'example',
  'examples',
};

final _testFile = RegExp(
  r'^(?:test_.*\.py|conftest\.py|testing\.[^.]+|testing_.*\.[^.]+'
  r'|test_utils\.[^.]+|test_helpers\.[^.]+)$'
  r'|_tests?\.[^.]+$|\.(?:test|spec)\.[^/]+$|_spec\.[^.]+$|_bench\.[^.]+$'
  r'|(?:Test|Tests)\.(?:java|kt|cs|scala|swift)$',
);

/// Whether [path] looks like test, benchmark, example or fixture code: a
/// directory in [testDirectories] or ending in `-test` / `_test`, or a file
/// named like `test_*.py`, `*_test.*`, `*_tests.*`, `*.test.*`, `*.spec.*`,
/// `*_spec.*`, `*_bench.*`, `conftest.py`, `testing.*`, `testing_*.*`,
/// `test_utils.*`, `test_helpers.*` or `FooTest.java`.
bool isTestPath(String path) {
  final parts = path.split('/');
  for (final dir in parts.take(parts.length - 1)) {
    if (testDirectories.contains(dir) ||
        dir.endsWith('-test') ||
        dir.endsWith('_test')) {
      return true;
    }
  }
  return _testFile.hasMatch(parts.last);
}

/// Whether one of the names in [scope] is a test module (`tests`, `test`).
bool isTestScope(Iterable<String> scope) =>
    scope.any((s) => s == 'tests' || s == 'test');
