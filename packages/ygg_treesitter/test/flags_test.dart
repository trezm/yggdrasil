// Test-case and privacy flags, proc macros, and receivers read from macro
// tokens.
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

Future<FileSymbols> _symbols(String path, String source) async =>
    (await analyzer.symbols(path, source))!;

/// `<qualifiedName>[ test][ private]` per definition.
List<String> _flags(FileSymbols symbols) => [
  for (final d in symbols.defs)
    '${d.qualifiedName}${d.isTestCase ? ' test' : ''}'
        '${d.isPrivate ? ' private' : ''}',
];

void main() {
  group('test cases', () {
    for (final path in ['a.test.js', 'a.test.ts']) {
      test(
        'flag suites, cases and hooks, not ordinary functions ($path)',
        () async {
          final symbols = await _symbols(path, '''
function string() {}
describe('schema', () => {
  beforeEach(() => {});
  test('string', () => { string(); });
  it.only('number', () => {});
  function helper() {}
});
''');
          expect(_flags(symbols), [
            'string',
            'schema test',
            'schema › beforeEach test',
            'schema › string test',
            'schema › number test',
            'schema.helper',
          ]);
        },
      );
    }
  });

  test('Rust: #[proc_macro] functions are macros', () async {
    final symbols = await _symbols('lib.rs', '''
#[proc_macro]
/// Builds the middleware list.
#[allow(unused)]
pub fn m(input: TokenStream) -> TokenStream { input }

/// Doc first.
#[proc_macro]
pub fn other(input: TokenStream) -> TokenStream { input }

#[proc_macro_attribute]
pub fn attr(a: TokenStream, b: TokenStream) -> TokenStream { b }

#[proc_macro_derive(Foo)]
pub fn derive(input: TokenStream) -> TokenStream { input }

#[inline]
fn plain() {}
''');
    expect(describeDefs(symbols), [
      'L1-4 macro m @4',
      'L6-8 macro other @8',
      'L10-11 function attr @11',
      'L13-14 function derive @14',
      'L16-17 function plain @17',
    ]);
  });

  group('private top-level definitions of modules', () {
    for (final path in ['m.js', 'm.ts']) {
      test('ES modules ($path)', () async {
        final symbols = await _symbols(path, '''
import x from './x';
export function pub() {}
function priv() {}
export class PubC { m() {} }
class PrivC { m() {} }
export const PUB = 1;
const PRIV = 2;
let shared = 3;
const renamed = () => 1;
export { shared, renamed as alias };
export default function () {}
function viaDefault() {}
export { viaDefault as default };
export default class Named {}
function outer() { function inner() {} }
''');
        expect(_flags(symbols), [
          'pub',
          'priv private',
          'PubC',
          'PubC.m',
          'PrivC private',
          'PrivC.m',
          'PUB',
          'PRIV private',
          'shared',
          'renamed',
          'default',
          'viaDefault',
          'Named',
          'outer private',
          'inner',
        ]);
      });

      test('CommonJS ($path)', () async {
        final symbols = await _symbols(path, '''
const dep = require('dep');
function a() {}
function b() {}
function c() {}
function d() {}
function e() {}
const f = function () {};
module.exports = a;
module.exports.b = b;
exports.c = c;
module.exports = { d, renamed: e };
exports.g = function () {};
module.exports.h = () => {};
module.exports = { i() {}, j: function () {} };
exports = module.exports = createApp;
function createApp() {}
''');
        expect(_flags(symbols), [
          'dep private',
          'a',
          'b',
          'c',
          'd',
          'e',
          'f private',
          'g',
          'h',
          'i',
          'j',
          'createApp',
        ]);
      });

      test(
        'a script without imports or exports flags nothing ($path)',
        () async {
          final symbols = await _symbols(path, '''
function a() {}
class B {}
const C = 1;
''');
          expect(_flags(symbols), ['a', 'B', 'C']);
        },
      );
    }
  });

  test('Rust: receivers read from macro tokens', () async {
    final symbols = await _symbols('a.rs', '''
fn f() {
    format!("{}", context.query_params.get("name"));
    format!("{}", make(x).params.get("n"));
    assert_eq!(ctx.items[0].name.len(), 1);
    assert_eq!(self.a.b(), crate::x::y(1), plain(2), make(3).count());
}
''');
    expect(describeCalls(symbols), [
      '2:4-10 format',
      '2:39-42 context.query_params → get',
      '3:4-10 format',
      '3:18-22 make',
      '3:33-36 _.params → get',
      '4:4-13 assert_eq',
      '4:33-36 _.name → len',
      '5:4-13 assert_eq',
      '5:22-23 self.a → b',
      '5:37-38 crate::x ::→ y',
      '5:43-48 plain',
      '5:53-57 make',
      '5:61-66 _ → count',
    ]);
  });
}
