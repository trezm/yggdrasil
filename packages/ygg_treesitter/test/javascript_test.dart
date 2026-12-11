import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols('web/widget.js', fixture('sample.js')))!;
  });

  test('language', () {
    for (final ext in ['js', 'mjs', 'cjs', 'jsx']) {
      expect(analyzer.languageOf('a.$ext'), 'javascript');
    }
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions: bound callables, class fields, object literals', () {
    expect(describeDefs(symbols), [
      'L3-8 function add @6',
      'L10 function double @10',
      'L11-13 function triple @11',
      'L14 variable first @14',
      'L14 function second @14',
      'L16-35 type Widget @17',
      'L18 field Widget.count @18',
      'L19-21 method Widget.onClick @19',
      'L23-26 constructor Widget.constructor @23',
      'L28-30 method Widget.items @28',
      'L32-34 method Widget.size @32',
      'L37-44 constant api @37',
      'L38-40 method api.fetch @38',
      'L41-43 method api.save-all @41',
      'L46-49 function outer @46',
      'L47 function inner @47',
    ]);
  });

  test('calls: new expressions are calls named after the type', () {
    expect(describeCalls(symbols), [
      '7:9-12 sum',
      '10:29-32 mul',
      '20:9-13 this → emit',
      '25:21-26 State',
      '29:23-27 this.store → list',
      '39:16-19 http → get',
      '39:26-30 http.get("/x") → then',
      '42:17-22 db → Batch',
      '42:25-31 new db.Batch() → commit',
      '48:2-7 inner',
    ]);
  });

  test('highlights', () async {
    const source = 'const f = () => g("s"); // c\n';
    final highlights = (await analyzer.highlights('a.js', source))!;
    expect(describeLine(highlights, source, 1), [
      'const@keyword',
      'f@function',
      '=@operator',
      '(@punctuation.bracket',
      ')@punctuation.bracket',
      '=>@operator',
      'g@function',
      '(@punctuation.bracket',
      '"s"@string',
      ')@punctuation.bracket',
      ';@punctuation.delimiter',
      '// c@comment',
    ]);
  });
}
