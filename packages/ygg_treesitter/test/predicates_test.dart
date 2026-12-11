import 'package:test/test.dart';
import 'package:ygg_treesitter/src/predicates.dart';
import 'package:ygg_treesitter/src/query.dart';
import 'package:ygg_treesitter/src/source_text.dart';

/// Names captured as @n by [query] over [source] (Python).
List<String> run(String query, String source) {
  final compiled = CompiledQuery('python', query);
  addTearDown(compiled.dispose);
  final text = SourceText(source);
  return [
    for (final match in compiled.run(text).matches)
      for (final c in match.captures)
        if (compiled.captureNames[c.id] == 'n')
          text.slice(c.startByte, c.endByte),
  ];
}

void main() {
  const source = 'foo = 1\nbar = 2\nBAZ = 3\nfoo = foo\n';

  test('#eq? and #not-eq? with a string', () {
    expect(run('((identifier) @n (#eq? @n "foo"))', source), [
      'foo',
      'foo',
      'foo',
    ]);
    expect(run('((identifier) @n (#not-eq? @n "foo"))', source), [
      'bar',
      'BAZ',
    ]);
  });

  test('#eq? and #not-eq? between captures', () {
    const q =
        '(assignment left: (identifier) @n right: (identifier) @r (#eq? @n @r))';
    expect(run(q, source), ['foo']);
    const r =
        '(assignment left: (identifier) @n right: (identifier) @r (#not-eq? @n @r))';
    expect(run(r, 'a = b\nc = c\n'), ['a']);
  });

  test('#match? and #not-match?', () {
    expect(run(r'((identifier) @n (#match? @n "^[A-Z]+$"))', source), ['BAZ']);
    expect(run(r'((identifier) @n (#not-match? @n "^[a-z]"))', source), [
      'BAZ',
    ]);
  });

  test('#any-of? and #not-any-of?', () {
    expect(run('((identifier) @n (#any-of? @n "bar" "BAZ"))', source), [
      'bar',
      'BAZ',
    ]);
    expect(run('((identifier) @n (#not-any-of? @n "bar" "BAZ"))', source), [
      'foo',
      'foo',
      'foo',
    ]);
  });

  test('quantified captures: every node, or any node for any- forms', () {
    // A quantified capture yields several nodes within ONE match.
    List<String> texts(int capture) => ['a', 'b'];
    bool check(String operator, List<PredicateArg> args) =>
        Predicate.parse(operator, args)!.test(texts);
    const x = PredicateArg.capture(0);
    expect(check('eq?', [x, const PredicateArg.string('a')]), isFalse);
    expect(check('any-eq?', [x, const PredicateArg.string('a')]), isTrue);
    expect(check('not-eq?', [x, const PredicateArg.string('c')]), isTrue);
    expect(check('any-not-eq?', [x, const PredicateArg.string('a')]), isTrue);
    expect(check('match?', [x, const PredicateArg.string('^[ab]')]), isTrue);
    expect(check('match?', [x, const PredicateArg.string('^a')]), isFalse);
    expect(check('any-match?', [x, const PredicateArg.string('^b')]), isTrue);
    expect(
      check('any-not-match?', [x, const PredicateArg.string('^a')]),
      isTrue,
    );
    expect(check('any-of?', [x, const PredicateArg.string('a')]), isFalse);
    expect(
      check('any-of?', [
        x,
        const PredicateArg.string('a'),
        const PredicateArg.string('b'),
      ]),
      isTrue,
    );
    // Capture against capture compares pairwise.
    expect(check('eq?', [x, x]), isTrue);
  });

  test('property directives are ignored, unknown predicates rejected', () {
    expect(
      run('((identifier) @n (#set! kind "x") (#is-not? local))', 'a = 1\n'),
      ['a'],
    );
    expect(
      () => CompiledQuery('python', '((identifier) @n (#frobnicate? @n))'),
      throwsA(isA<QueryException>()),
    );
  });

  group('rustRegExp', () {
    test('Unicode-aware classes', () {
      expect(rustRegExp(r'^\d+$').hasMatch('١٢'), isTrue);
      expect(rustRegExp(r'^\w+$').hasMatch('größe_1'), isTrue);
      expect(rustRegExp(r'^\W$').hasMatch('-'), isTrue);
      expect(rustRegExp(r'^\pL+$').hasMatch('Ωmega'), isTrue);
    });

    test('anchors, flags, escapes, POSIX classes, named groups', () {
      expect(rustRegExp(r'\Aab\z').hasMatch('ab'), isTrue);
      expect(rustRegExp('(?i)^abc').hasMatch('ABC'), isTrue);
      expect(rustRegExp(r"^\'\-\#$").hasMatch("'-#"), isTrue);
      expect(rustRegExp(r'^[[:upper:]_]+$').hasMatch('A_B'), isTrue);
      expect(rustRegExp(r'^[]a]$').hasMatch(']'), isTrue);
      expect(rustRegExp(r'(?P<x>a)').firstMatch('a')!.namedGroup('x'), 'a');
      expect(rustRegExp(r'^\x{41}$').hasMatch('A'), isTrue);
    });

    test('rejects constructs without a faithful translation', () {
      expect(() => rustRegExp(r'(?i:a)b'), throwsFormatException);
      expect(() => rustRegExp(r'[a-z&&[^b]]'), throwsFormatException);
      expect(() => rustRegExp(r'\Q'), throwsFormatException);
    });
  });
}
