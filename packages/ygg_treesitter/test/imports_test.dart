// Imports, the package clause, macro calls, receivers as written, and the
// extraction defects fixed after measuring real repositories.
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

Future<FileSymbols> _symbols(String path, String source) async =>
    (await analyzer.symbols(path, source))!;

void main() {
  group('imports', () {
    test('JavaScript', () async {
      final symbols = await _symbols('a.js', '''
import {a, b as c} from './m';
import d from './d';
import * as ns from './ns';
import e, {f} from './ef';
import './side-effect';
const m = require('./req');
const {g, h: k} = require('./gh');
function lazy() {
  const inner = require('inner');
}
var member = require('./mm').b;
let debug = require('debug')('express:router');
''');
      expect(describeImports(symbols), [
        '1 a ← ./m #a',
        '1 c ← ./m #b',
        '2 d ← ./d #default',
        '3 ns ← ./ns',
        '4 e ← ./ef #default',
        '4 f ← ./ef #f',
        '6 m ← ./req',
        '7 g ← ./gh #g',
        '7 k ← ./gh #h',
        '9 inner ← inner',
        '11 member ← ./mm #b',
      ]);
      expect(symbols.package, isNull);
    });

    test('TypeScript and TSX', () async {
      const source = '''
import type {T} from './types';
import m = require('./req');
import {x as y} from "./xy";
const a = require('./m').b;
const log = require('debug')('x');
''';
      for (final path in ['a.ts', 'a.tsx']) {
        expect(describeImports(await _symbols(path, source)), [
          '1 T ← ./types #T',
          '2 m ← ./req',
          '3 y ← ./xy #x',
          '4 a ← ./m #b',
        ]);
      }
    });

    test('Python', () async {
      final symbols = await _symbols('a.py', '''
import os
import a.b
import a.b as m, json
from a.b import f, g as h
from . import x
from ..m import y
from z import *
def k():
    import inner
''');
      expect(describeImports(symbols), [
        '1 os ← os',
        '2 a ← a',
        '3 m ← a.b',
        '3 json ← json',
        '4 f ← a.b #f',
        '4 h ← a.b #g',
        '5 x ← . #x',
        '6 y ← ..m #y',
        '7 * ← z',
        '9 inner ← inner',
      ]);
      expect(symbols.imports[8].isWildcard, isTrue);
    });

    test('Go, with the package clause', () async {
      final symbols = await _symbols('a.go', '''
package gin

import (
	"net/http"
	h "net/http/httptest"
	. "x/y"
	_ "embed"
	"github.com/go-playground/validator/v10"
	"gopkg.in/yaml.v3"
)
import "fmt"
''');
      expect(symbols.package, 'gin');
      expect(describeImports(symbols), [
        '4 http ← net/http',
        '5 h ← net/http/httptest',
        '6 * ← x/y',
        '8 validator ← github.com/go-playground/validator/v10',
        '9 yaml ← gopkg.in/yaml.v3',
        '11 fmt ← fmt',
      ]);
    });

    test('Rust use trees and extern crates', () async {
      final symbols = await _symbols('a.rs', '''
use a::b::f;
use a::b::f as g;
use a::b::{f2, c::d};
use a::b::{self};
use a::b::*;
use a;
extern crate foo;
extern crate bar as baz;
pub use ::std::io;
use x::{
    y::{self as z, *},
    w as _,
};
fn run() {
    use inner::thing;
}
mod m {
    use super::helper;
}
''');
      expect(describeImports(symbols), [
        '1 f ← a::b #f',
        '2 g ← a::b #f',
        '3 f2 ← a::b #f2',
        '3 d ← a::b::c #d',
        '4 b ← a #b',
        '5 * ← a::b',
        '6 a ←  #a',
        '7 foo ←  #foo',
        '8 baz ←  #bar',
        '9 io ← ::std #io',
        '11 z ← x #y',
        '11 * ← x::y',
        '15 thing ← inner #thing',
        '18 helper ← super #helper',
      ]);
    });

    test('Dart: only prefixed imports bind a name', () async {
      final symbols = await _symbols('a.dart', '''
import 'package:p/x.dart' as x;
import 'dart:io';
import 'package:q/y.dart' deferred as y show A;
export 'src/z.dart';
''');
      expect(describeImports(symbols), [
        '1 x ← package:p/x.dart',
        '3 y ← package:q/y.dart',
      ]);
    });
  });

  group('Rust macros', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = await _symbols('a.rs', '''
fn generate() {
    let t = quote! { fn get(&self) -> X { helper(1) } };
    let q = quote::quote_spanned!(span=> other(2));
    let p = parse_quote!(third(3));
    println!("{}", fmt(x));
    tokio::select! { _ = run(a) => {} }
    mac! { fn defined(a: u8) {} }
    plain(1);
}
''');
    });

    test('invocations are flagged as macro calls', () {
      expect(
        [
          for (final c in symbols.calls)
            '${c.name}${c.isMacro ? '!' : ''}${c.viaPath ? ' (path)' : ''}',
        ],
        [
          'quote!',
          'quote_spanned! (path)',
          'parse_quote!',
          'println!',
          'fmt',
          'select! (path)',
          'run',
          'mac!',
          'plain',
        ],
      );
    });
  });

  group('JS/TS test callbacks', () {
    for (final path in ['req.test.js', 'req.test.ts']) {
      test('define blocks without calling the framework ($path)', () async {
        final symbols = await _symbols(path, '''
describe('req', () => {
  before(() => { setup(); });
  describe('.fresh', () => {
    it('should return true', () => { check(); });
    it.only('focused', () => {});
    test.each([1])('case %s', (n) => {});
  });
});
''');
        expect(describeDefs(symbols), [
          'L1-8 module req @1',
          'L2 function req › before @2',
          'L3-7 module req › .fresh @3',
          'L4 function req › .fresh › should return true @4',
          'L5 function req › .fresh › focused @5',
          'L6 function req › .fresh › case %s @6',
        ]);
        final fresh = def(symbols, 'req › .fresh › should return true');
        expect(fresh.name, 'should return true');
        expect(fresh.scope, ['req', '.fresh']);
        expect(describeCalls(symbols), ['2:17-22 setup', '4:37-42 check']);
      });
    }
  });

  test('Go: the blank identifier defines nothing', () async {
    final symbols = await _symbols('a.go', '''
package a

var _ Interface = (*T)(nil)

func _() {}

type S struct {
	_ int
	a int
}

func (s *S) _() {}

func run() {
	_ = x
}
''');
    expect(describeDefs(symbols), [
      'L7-10 type S @7',
      'L9 field S.a @9',
      'L14-16 function run @14',
    ]);
    expect(describeBindings(symbols), ['12 s: S']);
  });

  group('TypeScript overloads', () {
    for (final path in ['a.ts', 'a.tsx']) {
      test('signatures join the implementation below ($path)', () async {
        final symbols = await _symbols(path, '''
/** Parses. */
export function parse(a: string): number;
/** Also numbers. */
export function parse(a: number): number;

export function parse(a: any) {
  return a;
}
function lone(a: string): void;
declare function ambient(a: string): void;
declare function ambient(a: number): void;
class K {
  m(a: string): void;
  m(a: any) {}
  other(): void;
}
abstract class A {
  abstract n(): void;
}
interface I {
  f(a: string): void;
  f(a: number): void;
}
''');
        expect(describeDefs(symbols), [
          'L1-8 function parse @6',
          'L9 function lone @9',
          'L10 function ambient @10',
          'L11 function ambient @11',
          'L12-16 type K @12',
          'L13-14 method K.m @14',
          'L15 method K.other @15',
          'L17-19 type A @17',
          'L18 method A.n @18',
          'L20-23 interface I @20',
          'L21 method I.f @21',
          'L22 method I.f @22',
        ]);
      });
    }
  });

  test('qualified binding types keep their qualifier', () async {
    final rust = await _symbols('a.rs', '''
fn f(file: fs::File, app: crate::app::App, v: Vec<io::Result<T>>) {
    let m = std::sync::Mutex::new(1);
}
''');
    expect(describeBindings(rust), [
      '1 file: fs.File',
      '1 app: crate.app.App',
      '1 v: Vec, io.Result, T',
      '2 m: std.sync.Mutex',
    ]);
    final go = await _symbols('a.go', '''
package a

func f(fs http.FileSystem) {
	c := http.Client{}
	r := bufio.NewReader(fs)
}
''');
    expect(describeBindings(go), [
      '3 fs: http.FileSystem',
      '4 c: http.Client',
      '5 r: bufio.Reader',
    ]);
    final python = await _symbols('a.py', '''
def f(x: mod.Type):
    s = mod.Foo()
''');
    expect(describeBindings(python), ['1 x: mod.Type', '2 s: mod.Foo']);
    final ts = await _symbols('a.ts', '''
function f(x: ns.Type) {
  const r = new api.Remote();
}
''');
    expect(describeBindings(ts), ['1 x: ns.Type', '2 r: api.Remote']);
    final dart = await _symbols('a.dart', '''
void f(p.Type x, p.Gen<A>? y, Plain z) {
  final s = p.Session();
}
''');
    expect(describeBindings(dart), [
      '1 x: p.Type',
      '1 y: p.Gen, A',
      '1 z: Plain',
      '2 s: p.Session',
    ]);
  });

  test('receivers as written', () async {
    Future<List<String?>> receivers(String path, String source) async => [
      for (final c in (await _symbols(path, source)).calls)
        if (c.receiver != null) c.receiver,
    ];
    expect(
      await receivers('a.go', '''
package a

func f() {
	(SecureJSON{Prefix: p, Data: d}).WriteContentType(w)
	Foo{X: 1}.bar()
}
'''),
      ['(SecureJSON{Prefix:p,Data:d})', 'Foo{X:1}'],
    );
    for (final path in ['a.js', 'a.ts']) {
      expect(
        await receivers(path, '''
new Foo(a).bar();
(await load()).then();
new  db.Batch().commit();
'''),
        ['new Foo(a)', '(await load())', 'db', 'new db.Batch()'],
      );
    }
    expect(
      await receivers('a.dart', '''
void f() {
  new Foo(a).bar();
  Foo(a).bar();
}
'''),
      ['new Foo(a)', 'Foo(a)'],
    );
    expect(await receivers('a.py', 'Foo(a).bar()\n'), ['Foo(a)']);
    expect(
      await receivers('a.rs', '''
fn f() {
    Foo::new(a).bar();
    Foo { x }.bar();
}
'''),
      ['Foo', 'Foo::new(a)', 'Foo{x}'],
    );
  });
}
