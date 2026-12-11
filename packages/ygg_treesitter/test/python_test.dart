import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols('pkg/config.py', fixture('sample.py')))!;
  });

  test('language', () {
    expect(analyzer.languageOf('a/b.py'), 'python');
    expect(analyzer.languageOf('stubs/b.pyi'), 'python');
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions: decorators and comments belong to the definition', () {
    expect(describeDefs(symbols), [
      'L5 constant MAX_RETRIES @5',
      'L6 variable default_name @6',
      'L9-11 function helper @10',
      'L14-40 type Config @15',
      'L18 field Config.name @18',
      'L19 field Config.retries @19',
      'L21-23 constructor Config.__init__ @21',
      'L25-30 method Config.load @28',
      'L32-40 method Config.outer @32',
      'L33-34 function Config.inner @33',
      'L36-38 type Config.Local @36',
      'L37-38 method Config.Local.method @37',
      'L43 function handler @43',
    ]);
    expect(def(symbols, 'Config.Local.method').scope, ['Config', 'Local']);
    expect(def(symbols, 'Config.inner').scope, ['Config']);
  });

  test('calls', () {
    expect(describeCalls(symbols), [
      '11:19-23 os.path → join',
      '22:8-13 super',
      '22:16-24 super() → __init__',
      '27:5-10 cache',
      '29:15-24 read_file',
      '30:19-24 cls → parse',
      '30:31-39 cls.parse(data) → validate',
      '34:19-25 helper',
      '40:15-20 inner',
      '43:24-29 print',
    ]);
    expect(symbols.calls.every((c) => !c.viaPath), isTrue);
  });

  test('highlights', () async {
    const source = 'def f(x):\n    return "s"  # c\n';
    final highlights = (await analyzer.highlights('a.py', source))!;
    expect(describeLine(highlights, source, 1), [
      'def@keyword',
      'f@function',
      'x@variable',
    ]);
    expect(describeLine(highlights, source, 2), [
      'return@keyword',
      '"s"@string',
      '# c@comment',
    ]);
  });
}
