import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

import 'support.dart';

const _fixtures = {
  'sample.rs': 'a.rs',
  'sample.py': 'a.py',
  'sample.js': 'a.js',
  'sample.ts': 'a.ts',
  'sample.tsx': 'a.tsx',
  'sample.go': 'a.go',
  'sample_dart.txt': 'a.dart',
  'evidence.rs': 'b.rs',
  'evidence.py': 'b.py',
  'evidence.js': 'b.js',
  'evidence.ts': 'b.ts',
  'evidence.go': 'b.go',
  'evidence_dart.txt': 'b.dart',
  'assignments.js': 'c.js',
};

void main() {
  test('unsupported paths', () async {
    expect(analyzer.languageOf('README.md'), isNull);
    expect(analyzer.languageOf('Makefile'), isNull);
    expect(analyzer.languageOf('.rs'), isNull);
    expect(analyzer.languageOf(r'C:\src\Main.RS'), 'rust');
    expect(await analyzer.symbols('a.txt', 'x'), isNull);
    expect(await analyzer.highlights('a.txt', 'x'), isNull);
  });

  test('empty source', () async {
    for (final path in _fixtures.values) {
      final symbols = (await analyzer.symbols(path, ''))!;
      expect(symbols.defs, isEmpty);
      expect(symbols.calls, isEmpty);
      expect(symbols.hasErrors, isFalse);
      expect(await analyzer.highlights(path, ''), [<HighlightToken>[]]);
    }
  });

  test('broken source: hasErrors, partial results, no throw', () async {
    final symbols = (await analyzer.symbols(
      'a.rs',
      'fn ok() { call(); }\nfn broken( {\nstruct S { x: }\n',
    ))!;
    expect(symbols.hasErrors, isTrue);
    expect(symbols.defs.map((d) => d.name), contains('ok'));
    expect(symbols.calls.map((c) => c.name), contains('call'));
    for (final path in _fixtures.values) {
      final s = (await analyzer.symbols(path, ')]}{([ \u0000 \uD800 "\'`'))!;
      expect(s.hasErrors, isTrue, reason: path);
      expect(await analyzer.highlights(path, '{{{{'), isNotNull);
    }
  });

  test('non-ASCII lines: UTF-16 columns', () async {
    const source = 'fn f() {\n    let ö = "😀"; größe(ö); x.ñame();\n}\n';
    final symbols = (await analyzer.symbols('a.rs', source))!;
    expect(describeCalls(symbols), ['2:18-23 größe', '2:30-34 x → ñame']);
    final line = source.split('\n')[1];
    expect(line.substring(18, 23), 'größe');
    expect(line.substring(30, 34), 'ñame');
    final highlights = (await analyzer.highlights('a.rs', source))!;
    expect(describeLine(highlights, source, 2), contains('"😀"@string'));
  });

  test('CRLF source', () async {
    const source = '/// Doc.\r\nfn f() {\r\n    g();\r\n}\r\n';
    final symbols = (await analyzer.symbols('a.rs', source))!;
    expect(describeDefs(symbols), ['L1-4 function f @2']);
    expect(describeCalls(symbols), ['3:4-5 g']);
    final highlights = (await analyzer.highlights('a.rs', source))!;
    expect(describeLine(highlights, source, 1), [
      '/// Doc.@comment.documentation',
    ]);
  });

  test('a blank line breaks a leading comment block', () async {
    const source = '// detached\n\n// attached\n#[test]\nfn f() {}\n';
    final symbols = (await analyzer.symbols('a.rs', source))!;
    expect(describeDefs(symbols), ['L3-5 function f @5']);
  });

  test(
    'a comment at the end of a preceding definition is not leading',
    () async {
      const source = 'def a():\n    pass\n    # end of a\ndef b():\n    pass\n';
      final symbols = (await analyzer.symbols('a.py', source))!;
      expect(describeDefs(symbols), [
        'L1-3 function a @1',
        'L4-5 function b @4',
      ]);
    },
  );

  test('nested functions and closures are reported; outer first', () async {
    const source = '''
function outer() {
  const inner = () => {
    function deepest() { leaf(); }
    deepest();
  };
  return inner;
}
''';
    final symbols = (await analyzer.symbols('a.js', source))!;
    expect(describeDefs(symbols), [
      'L1-7 function outer @1',
      'L2-5 function inner @2',
      'L3 function deepest @3',
    ]);
  });

  test(
    'highlights of every fixture: sorted, non-overlapping, in range',
    () async {
      for (final MapEntry(key: name, value: path) in _fixtures.entries) {
        final source = fixture(name);
        final lines = source.split('\n');
        final highlights = (await analyzer.highlights(path, source))!;
        expect(highlights.length, lines.length, reason: name);
        for (var i = 0; i < highlights.length; i++) {
          var previousEnd = 0;
          for (final token in highlights[i]) {
            expect(
              token.start,
              greaterThanOrEqualTo(previousEnd),
              reason: '$name:${i + 1}',
            );
            expect(token.end, greaterThan(token.start));
            expect(token.end, lessThanOrEqualTo(lines[i].length));
            previousEnd = token.end;
          }
        }
      }
    },
  );

  test('multi-line tokens are split per line', () async {
    const source = 'x = """a\nbb\nc"""\n';
    final highlights = (await analyzer.highlights('a.py', source))!;
    expect(describeLine(highlights, source, 1), contains('"""a@string'));
    expect(describeLine(highlights, source, 2), ['bb@string']);
    expect(describeLine(highlights, source, 3), ['c"""@string']);
  });

  test('a source over the size limit is not parsed', () async {
    final small = TreeSitterAnalyzer(maxSourceLength: 10);
    addTearDown(small.dispose);
    final symbols = (await small.symbols('a.rs', 'fn f() {}\nfn g() {}\n'))!;
    expect(symbols.defs, isEmpty);
    expect(symbols.hasErrors, isTrue);
    expect(await small.highlights('a.rs', 'fn f() {}\n'), hasLength(2));
  });

  test('a ~5,000 line file analyses well under a second', () async {
    final source = StringBuffer();
    for (var i = 0; source.toString().split('\n').length < 5000; i++) {
      source.writeln('''
/// Doc $i.
pub fn function_$i(x: u32) -> u32 {
    let y = helper_$i(x) + other::call(x);
    y.checked_add(1).unwrap_or(0)
}
''');
    }
    final text = source.toString();
    // Warm up: compile the queries.
    await analyzer.symbols('w.rs', 'fn w() {}');
    await analyzer.highlights('w.rs', 'fn w() {}');
    final stopwatch = Stopwatch()..start();
    final symbols = (await analyzer.symbols('big.rs', text))!;
    final highlights = (await analyzer.highlights('big.rs', text))!;
    stopwatch.stop();
    expect(symbols.defs.length, greaterThan(800));
    expect(highlights.length, greaterThanOrEqualTo(5000));
    expect(stopwatch.elapsedMilliseconds, lessThan(1000));
  });

  group('generated files stay near-linear', () {
    const count = 20000;
    // Path → (block i, lines per block, lines of code per definition).
    final cases = {
      'gen.py': (
        (int i) =>
            '# Comment one for f$i.\n# Comment two.\n'
            'def f$i(x):\n    return g(x) + $i\n\n',
        5,
        2,
      ),
      'gen.go': (
        (int i) =>
            '// F$i does things.\n// More.\n'
            'func F$i(x int) int {\n\treturn g(x) + $i\n}\n\n',
        6,
        3,
      ),
    };
    for (final MapEntry(key: path, value: (block, stride, code))
        in cases.entries) {
      test('$count functions with leading comments ($path)', () async {
        final header = path.endsWith('.go') ? 'package gen\n\n' : '';
        final text =
            '$header${[for (var i = 0; i < count; i++) block(i)].join()}';
        final first = header.isEmpty ? 1 : 3;
        final stopwatch = Stopwatch()..start();
        final symbols = (await analyzer.symbols(path, text))!;
        final highlights = (await analyzer.highlights(path, text))!;
        stopwatch.stop();
        expect(symbols.hasErrors, isFalse);
        expect(symbols.defs, hasLength(count));
        for (final i in [0, 1, 9999, count - 1]) {
          // Two comment lines, the code, a blank line.
          final start = first + i * stride;
          expect(
            symbols.defs[i].span,
            LineSpan(start, start + 1 + code),
            reason: '$i',
          );
          expect(symbols.defs[i].nameLine, start + 2);
        }
        expect(symbols.calls, hasLength(count));
        // One parameter `x` per function.
        expect(symbols.bindings, hasLength(count));
        expect(symbols.bindings.last.line, first + (count - 1) * stride + 2);
        expect(highlights[first - 1], isNotEmpty);
        expect(stopwatch.elapsedMilliseconds, lessThan(5000));
      });
    }

    test('one long non-ASCII line (minified style)', () async {
      final text = 'var ä="ü";${'f();' * count}\n';
      final stopwatch = Stopwatch()..start();
      final symbols = (await analyzer.symbols('min.js', text))!;
      final highlights = (await analyzer.highlights('min.js', text))!;
      stopwatch.stop();
      expect(symbols.calls, hasLength(count));
      // `var ä="ü";` is 10 UTF-16 units but 12 bytes.
      expect(symbols.calls.last.column, 10 + (count - 1) * 4);
      expect(symbols.calls.last.endColumn, 11 + (count - 1) * 4);
      expect(highlights.first.last.end, 10 + count * 4);
      expect(stopwatch.elapsedMilliseconds, lessThan(5000));
    });
  });

  test('dispose', () async {
    final local = TreeSitterAnalyzer();
    await local.symbols('a.go', 'package a');
    local.dispose();
    expect(() => local.symbols('a.go', 'package a'), throwsStateError);
  });
}
