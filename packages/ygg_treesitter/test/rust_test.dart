import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  late FileSymbols symbols;
  setUpAll(() async {
    symbols = (await analyzer.symbols('src/lib.rs', fixture('sample.rs')))!;
  });

  test('language and errors', () {
    expect(analyzer.languageOf('src/lib.rs'), 'rust');
    expect(symbols.language, 'rust');
    expect(symbols.hasErrors, isFalse);
  });

  test('definitions: kinds, scopes, spans with docs and attributes', () {
    expect(describeDefs(symbols), [
      'L5-11 type Server @7',
      'L8-9 field Server::name @9',
      'L10 field Server::inner @10',
      'L13-32 impl Server @13',
      'L14-18 method Server::new @15',
      'L20-31 method Server::handle @21',
      'L28 function Server::local @28',
      'L34-38 impl Server [Display] @34',
      'L35-37 method Server::fmt [Display] @35',
      'L40-46 interface Handler @40',
      'L41 method Handler::handle @41',
      'L43-45 method Handler::describe @43',
      'L50-64 module util @50',
      'L51-53 macro util::log @51',
      'L55 constant util::LIMIT @55',
      'L56 constant util::COUNTER @56',
      'L57 typeAlias util::Id @57',
      'L59 type util::Kind @59',
      'L61-63 function util::free @61',
    ]);
  });

  test('impl targets: generics, references and paths are stripped', () {
    final display = symbols.defs[7];
    expect(display.kind, SymbolKind.impl);
    expect(display.name, 'Server');
    expect(display.scope, isEmpty);
    expect(display.qualifier, 'Display');
    expect(def(symbols, 'Server::fmt').scope, ['Server']);
    expect(def(symbols, 'util::free').scope, ['util']);
    expect(def(symbols, 'util::free').kind, SymbolKind.function);
  });

  test('calls: receivers, paths, macros, turbofish, positions', () {
    expect(describeCalls(symbols), [
      '16:20-26 helper',
      '17:26-35 name → to_string',
      '22:21-26 parse',
      '23:20-25 self.router → route',
      '23:34-40 self.router.route(parsed) → finish',
      '24:21-24 crate::util ::→ log',
      '25:14-17 Self ::→ new',
      '26:8-15 println',
      '29:8-13 local',
      '30:8-11 add',
      '36:8-13 write',
      '44:16-19 String ::→ new',
      '62:10-11 x → y',
      '62:14-15 x.y() → z',
    ]);
  });

  test('highlights', () async {
    const source = '// héllo\nfn main() { let s = "ünï"; foo(1); }\n';
    final highlights = (await analyzer.highlights('a.rs', source))!;
    expect(describeLine(highlights, source, 1), ['// héllo@comment']);
    expect(describeLine(highlights, source, 2), [
      'fn@keyword',
      'main@function',
      '(@punctuation.bracket',
      ')@punctuation.bracket',
      '{@punctuation.bracket',
      'let@keyword',
      '"ünï"@string',
      ';@punctuation.delimiter',
      'foo@function',
      '(@punctuation.bracket',
      '1@constant.builtin',
      ')@punctuation.bracket',
      ';@punctuation.delimiter',
      '}@punctuation.bracket',
    ]);
  });
}
