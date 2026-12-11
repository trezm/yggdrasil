import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols('src/shape.ts', fixture('sample.ts')))!;
  });

  test('language', () {
    for (final ext in ['ts', 'mts', 'cts']) {
      expect(analyzer.languageOf('a.$ext'), 'typescript');
    }
    expect(analyzer.languageOf('a.tsx'), 'tsx');
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions', () {
    expect(describeDefs(symbols), [
      'L1-5 interface Shape @2',
      'L3 method Shape.area @3',
      'L4 field Shape.name @4',
      'L7 typeAlias Id @7',
      'L9-11 type Color @9',
      'L13-28 type Circle @14',
      'L15 field Circle.name @15',
      'L16-18 method Circle.onResize @16',
      'L20-22 constructor Circle.constructor @20',
      'L24-27 method Circle.area @25',
      'L30-32 type Base @30',
      'L31 method Base.render @31',
      'L34-38 module Geometry.Utils @34',
      'L35-37 function Geometry.Utils.scale @35',
      'L40 function external @40',
      'L42-44 function build @42',
    ]);
  });

  test('calls', () {
    expect(describeCalls(symbols), [
      '13:1-10 Component',
      '17:9-15 this → redraw',
      '26:21-27 square',
      '36:15-21 Scaled',
      '43:15-18 items → map',
      '43:26-30 make',
      '43:35-41 items.map((i)=>make(i)) → reduce',
    ]);
  });

  test('tsx', () async {
    final tsx = (await analyzer.symbols(
      'ui/button.tsx',
      fixture('sample.tsx'),
    ))!;
    expect(tsx.language, 'tsx');
    expect(tsx.hasErrors, isFalse);
    expect(describeDefs(tsx), [
      'L1-5 function Button @2',
      'L3 function onClick @3',
      'L7-11 type Panel @7',
      'L8-10 method Panel.render @8',
    ]);
    expect(describeCalls(tsx), ['3:24-29 track', '4:36-42 format']);
  });

  test('highlights', () async {
    const source = 'interface I { n: number }\n';
    final highlights = (await analyzer.highlights('a.ts', source))!;
    expect(describeLine(highlights, source, 1), [
      'interface@keyword',
      'I@type',
      '{@punctuation.bracket',
      'n@property',
      'number@type.builtin',
      '}@punctuation.bracket',
    ]);
    const jsx = 'const x = <div>{f()}</div>;\n';
    final tsxHighlights = (await analyzer.highlights('a.tsx', jsx))!;
    expect(describeLine(tsxHighlights, jsx, 1), contains('f@function'));
  });
}
