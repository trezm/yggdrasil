/// Recognising test, benchmark and fixture code (design §1.1).
library;

/// Directory names whose contents are test code.
const testDirectories = {
  'test',
  'tests',
  '__tests__',
  'spec',
  'specs',
  'benches',
  'testdata',
  'fixtures',
};

final _testFile = RegExp(
  r'(^test_.*\.py$)|(_test\.[^.]+$)|(\.(test|spec)\.[^/]+$)|(_spec\.[^.]+$)'
  r'|(^conftest\.py$)|((Test|Tests)\.(java|kt|cs|scala|swift)$)',
);

/// Whether [path] looks like test, benchmark or fixture code: a directory in
/// [testDirectories] or ending in `-test` / `_test`, or a file named like
/// `*_test.go`, `*_test.dart`, `test_*.py`, `*_test.py`, `*.test.ts`,
/// `*.spec.js`, `*_spec.rb`, `conftest.py` or `FooTest.java`.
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
