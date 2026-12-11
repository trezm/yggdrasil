import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols(
      'lib/shape.dart',
      fixture('sample_dart.txt'),
    ))!;
  });

  test('language', () {
    expect(analyzer.languageOf('lib/a.dart'), 'dart');
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions: signature and sibling body form one span', () {
    expect(describeDefs(symbols), [
      'L3-4 constant maxSize @4',
      'L6-30 type Shape @8',
      'L9-10 field Shape.name @10',
      'L12 constructor Shape.Shape @12',
      'L14 constructor Shape.unit @14',
      'L16 constructor Shape.circle @16',
      'L18-19 method Shape.area @19',
      'L21-25 method Shape.toString @22',
      'L27 method Shape.sides @27',
      'L29 method Shape.== @29',
      'L32-43 type Circle @32',
      'L33 constructor Circle.Circle @33',
      'L35 field Circle.r @35',
      'L37-42 method Circle.area @38',
      'L39 function Circle.square @39',
      'L40 function Circle.scale @40',
      'L45-47 type Logging @45',
      'L46 method Logging.log @46',
      'L49-52 impl Shape [ShapeX] @49',
      'L50 method Shape.isRound [ShapeX] @50',
      'L51 method Shape.copy [ShapeX] @51',
      'L54-59 type Kind @54',
      'L58 method Kind.isRound @58',
      'L61 typeAlias Factory @61',
      'L63-68 function main @64',
    ]);
  });

  test('calls: selector chains, cascades and constructor calls', () {
    expect(describeCalls(symbols), [
      '16:36-42 Circle',
      '23:18-26 describe',
      '24:17-21 label → trim',
      '24:24-35 label.trim() → toUpperCase',
      '41:11-16 scale',
      '41:17-23 square',
      '46:16-21 print',
      '51:24-28 Shape → unit',
      '51:32-35 Shape.unit() → log',
      '65:25-31 Circle',
      '65:42-48 Circle',
      '65:57-63 Circle',
      '66:15-19 Future → wait',
      '66:27-30 shapes → map',
      '66:40-44 s → area',
      '67:2-8 helper',
      '67:27-31 shapes.first → area',
    ]);
  });

  test('more syntax: extension types, modifiers, initializers', () async {
    const source = '''
extension type Meters(int v) {
  int twice() => v * 2;
}
class A {
  const A(this.x);
  const A.n() : x = 1;
  factory A.r() = B;
  late int y;
  external void ext();
  void m() => super.m();
}
''';
    final s = (await analyzer.symbols('a.dart', source))!;
    expect(s.hasErrors, isFalse);
    expect(describeDefs(s), [
      'L1-3 type Meters @1',
      'L2 method Meters.twice @2',
      'L4-11 type A @4',
      'L5 constructor A.A @5',
      'L6 constructor A.n @6',
      'L7 constructor A.r @7',
      'L8 field A.y @8',
      'L9 method A.ext @9',
      'L10 method A.m @10',
    ]);
    expect(describeCalls(s), ['10:20-21 super → m']);
  });

  test('highlights', () async {
    const source = "void f() { print('x'); } // c\n";
    final highlights = (await analyzer.highlights('a.dart', source))!;
    final tokens = describeLine(highlights, source, 1);
    expect(
      tokens,
      containsAllInOrder([
        'void@keyword',
        'f@function',
        'print@function',
        "'x'@string",
        '// c@comment',
      ]),
    );
  });
}
