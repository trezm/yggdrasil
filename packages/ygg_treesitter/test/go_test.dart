import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols(
      'server/server.go',
      fixture('sample.go'),
    ))!;
  });

  test('language', () {
    expect(analyzer.languageOf('cmd/main.go'), 'go');
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions: receivers give methods their scope', () {
    expect(describeDefs(symbols), [
      'L6-7 constant Limit @7',
      'L10 variable count @10',
      'L11 variable verbose @11',
      'L14-19 type Server @15',
      'L16-17 field Server.Name @17',
      'L18 field Server.data @18',
      'L21-23 interface Handler @21',
      'L22 method Handler.Handle @22',
      'L25 typeAlias ID @25',
      'L27-34 method Server.Handle @28',
      'L36 method Server.name @36',
      'L38-42 function NewServer @38',
    ]);
    expect(def(symbols, 'Server.Handle').scope, ['Server']);
  });

  test('calls: selectors and generic instantiations', () {
    expect(describeCalls(symbols), [
      '29:11-16 parse',
      '30:10-15 s.router → Route',
      '30:24-30 s.router.Route(parsed) → Finish',
      '31:5-12 fmt → Println',
      '32:11-14 Map',
      '33:12-19 pkg → Generic',
      '39:19-25 helper',
      '40:1-6 inner',
    ]);
  });

  test('highlights', () async {
    const source = 'func f() string { return "x" } // c\n';
    final highlights = (await analyzer.highlights('a.go', source))!;
    expect(describeLine(highlights, source, 1), [
      'func@keyword',
      'f@function',
      'string@type',
      'return@keyword',
      '"x"@string',
      '// c@comment',
    ]);
  });
}
