// Bindings, supertypes and the definitions and calls added for call
// resolution, per language (DESIGN.md §1.2).
import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_treesitter/src/symbols.dart';

import 'support.dart';

void main() {
  group('lib/evidence.rs', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'lib/evidence.rs',
        fixture('evidence.rs'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L1-2 interface Handler @2',
        'L4-19 function route @4',
        'L21-23 macro twice @21',
        'L25-27 impl Wrapper @25',
        'L26 method Wrapper::get @26',
        'L29 constant REGISTRY @29',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), ['Handler: Send, Debug']);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '4 ctx',
        '4 app: App, R',
        '4 x',
        '4 y',
        '5 server: Server',
        '6 bytes: Vec, u8',
        '7 point: geo.Point',
        '8 built',
        '9 shared: Arc, Mutex, State',
        '10 boxed: Box, Handler',
        '11 conn: Conn',
        '12 item',
        '13 found',
        '14 add',
        '14 a',
        '14 b: u32',
        '26 key',
        '26 fmt: fmt.Formatter',
        '29 REGISTRY: Mutex, Registry',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '5:25-28 Server ::→ new',
        '6:36-49 Vec::<u8> ::→ with_capacity',
        '8:25-28 Builder ::→ new',
        '8:31-37 Builder::new() → finish',
        '9:36-40 make',
        '10:34-38 make',
        '11:21-29 Conn ::→ from_url',
        '13:25-31 lookup',
        '15:4-13 assert_eq',
        '15:15-20 parse',
        '16:4-11 provide',
        '16:55-62 FakeAuthenticator ::→ default',
        '17:4-11 map_try',
        '17:13-17 load',
        '17:21-24 Err',
        '17:38-53 Error ::→ not_found_error',
        '18:4-10 assert',
        '18:17-22 self → ready',
        '18:33-37 list → iter',
        '18:40-45 _ → count',
        '29:42-45 Mutex ::→ new',
      ]);
    });
  });

  group('pkg/evidence.py', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'pkg/evidence.py',
        fixture('evidence.py'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L3 variable registry @3',
        'L4 variable handler @4',
        'L7-23 type Service @7',
        'L8-23 method Service.handle @8',
        'L23 function Service.callback @23',
        'L26-27 function first_of @26',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), ['Service: Base, Mixin, Generic']);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '3 registry',
        '4 handler: mod.Handler',
        '8 request',
        '8 timeout: int',
        '8 args',
        '8 client: Optional, Client',
        '8 kw',
        '9 session: Session',
        '10 parser: mod.Parser',
        '11 result',
        '12 first',
        '12 second',
        '13 index',
        '13 item',
        '15 stream',
        '19 error',
        '21 typed: Response',
        '22 squares',
        '22 value',
        '23 callback',
        '23 event',
        '26 items: list',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '4:14-21 mod → Handler',
        '9:18-25 Session',
        '10:21-27 mod → Parser',
        '11:17-24 compute',
        '13:27-36 enumerate',
        '15:13-17 open',
        '21:26-33 respond',
      ]);
    });
  });

  group('server/evidence.go', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'server/evidence.go',
        fixture('evidence.go'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L3-9 type Engine @4',
        'L8 field Engine.name @8',
        'L11-15 interface ReadCloser @11',
        'L14 method ReadCloser.Close @14',
        'L17 variable defaultEngine @17',
        'L19-35 method Context.Handle @19',
        'L37 function Map @37',
        'L39 method Box.Get @39',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), [
        'Engine: RouterGroup, Logger, Base',
        'ReadCloser: Reader, Closer',
      ]);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '17 defaultEngine: Engine',
        '19 c: Context',
        '19 w: http.ResponseWriter',
        '19 r: http.Request',
        '19 done',
        '20 count',
        '21 server: Server',
        '22 plain: Server',
        '23 fresh: Buffer',
        '24 made: Writer',
        '25 remote: pkg.Client',
        '26 a: int',
        '26 b: int',
        '27 ctx: Context',
        '28 i',
        '28 item',
        '30 err',
        '32 handler',
        '32 code: int',
        '32 text: string',
        '33 value',
        '37 input',
        '37 keys',
        '37 thing: pkg.Thing',
        '39 b: Box',
        '39 key',
        '39 other: Other',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '17:20-29 NewEngine',
        '23:10-13 new',
        '24:9-18 NewWriter',
        '25:15-24 pkg → NewClient',
        '30:11-14 run',
      ]);
    });
  });

  group('src/evidence.ts', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'src/evidence.ts',
        fixture('evidence.ts'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L1-11 type Store @1',
        'L2-10 method Store.load @2',
        'L13-16 interface Shape @13',
        'L14 method Shape.area @14',
        'L15 field Shape.name @15',
        'L18 typeAlias Options @18',
        'L20 function default @20',
        r'L22-24 function $ZodString @22',
        'L26 function total @26',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), [
        'Store: Base, Readable, Writable',
        'Shape: Sized, Named',
      ]);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '2 key',
        '2 cache: Cache',
        '2 retries',
        '2 rest',
        '3 client: Client',
        '4 remote: api.Remote',
        '5 pending: Request',
        '6 entry',
        '7 error',
        '8 left',
        '8 other',
        '9 head',
        '9 tail',
        '18 message: string',
        r'22 $ZodString',
        '22 inst',
        '22 def',
        '26 total',
        '26 amount: number',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '3:23-29 Client',
        '4:27-33 api → Remote',
        r'22:26-38 $constructor',
      ]);
    });
  });

  group('src/evidence.tsx', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'src/evidence.tsx',
        fixture('evidence.ts'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L1-11 type Store @1',
        'L2-10 method Store.load @2',
        'L13-16 interface Shape @13',
        'L14 method Shape.area @14',
        'L15 field Shape.name @15',
        'L18 typeAlias Options @18',
        'L20 function default @20',
        r'L22-24 function $ZodString @22',
        'L26 function total @26',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), [
        'Store: Base, Readable, Writable',
        'Shape: Sized, Named',
      ]);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '2 key',
        '2 cache: Cache',
        '2 retries',
        '2 rest',
        '3 client: Client',
        '4 remote: api.Remote',
        '5 pending: Request',
        '6 entry',
        '7 error',
        '8 left',
        '8 other',
        '9 head',
        '9 tail',
        '18 message: string',
        r'22 $ZodString',
        '22 inst',
        '22 def',
        '26 total',
        '26 amount: number',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '3:23-29 Client',
        '4:27-33 api → Remote',
        r'22:26-38 $constructor',
      ]);
    });
  });

  group('test/evidence.js', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'test/evidence.js',
        fixture('evidence.js'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L1 constant express @1',
        'L2 variable counter @2',
        'L3 variable legacy @3',
        'L4 constant LIMIT @4',
        r'L5-7 function $ZodString @5',
        'L8 function Memo @8',
        'L9 function query @9',
        'L10-13 constant wrappers @10',
        'L11 method wrappers.refine @11',
        'L12 method nested.deep @12',
        'L14 method locals.render @14',
        'L15 function start @15',
        'L15 function stop @15',
        'L16 method anonymous @16',
        'L17 type default @17',
        'L18 type Child @18',
        'L19 type Other @19',
        'L21-28 module GET /users @21',
        'L22 function GET /users › beforeEach @22',
        "L23 function GET /users › can't fail @23",
        r'L24 function GET /users › handles ${kind} @24',
        'L25-27 module GET /users › nested @25',
        'L26 function GET /users › nested › case %s @26',
        'L30-35 function run @30',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), ['Child: Parent', 'Other: Base']);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '1 express',
        '2 counter',
        '3 legacy',
        '4 LIMIT',
        r'5 $ZodString',
        '5 inst',
        '5 def',
        '8 Memo',
        '8 props',
        '8 ref',
        '10 wrappers',
        '11 schema',
        '26 n',
        '30 a',
        '30 b',
        '30 more',
        '31 client: Client',
        '32 x',
        '32 z',
        '33 item',
        '34 err',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '1:16-23 require',
        r'5:26-38 $constructor',
        '8:13-17 memo',
        '8:18-28 forwardRef',
        '9:0-12 defineGetter',
        '16:0-4 send',
        '31:21-27 Client',
      ]);
    });
  });

  group('lib/evidence.dart', () {
    late FileSymbols symbols;
    setUpAll(() async {
      symbols = (await analyzer.symbols(
        'lib/evidence.dart',
        fixture('evidence_dart.txt'),
      ))!;
    });

    test('definitions', () {
      expect(symbols.hasErrors, isFalse);
      expect(describeDefs(symbols), [
        'L1-16 type Store @1',
        'L2 field Store.cache @2',
        'L4-15 method Store.load @4',
        'L18 type Mixin @18',
        'L20 constant registry @20',
        'L21 constant factory @21',
        'L23 function identity @23',
      ]);
    });

    test('supertypes', () {
      expect(describeSupertypes(symbols), [
        'Store: Base, Mixin, Other, Readable, Writable',
        'Mixin: Base, Readable',
      ]);
    });

    test('bindings', () {
      expect(describeBindings(symbols), [
        '4 key: Key',
        '4 items: List, Item',
        '4 options: Options',
        '5 client: Client',
        '6 named: Client',
        '7 origin: Point',
        '8 widget: Widget',
        '9 created: Thing',
        '10 entry',
        '11 error',
        '11 stack',
        '12 element',
        '13 result',
        '14 value',
        '20 registry: Registry',
        '21 factory: Registry',
        '23 input',
      ]);
    });

    test('calls', () {
      expect(describeCalls(symbols), [
        '5:19-25 Client',
        '6:23-28 Client → named',
        '7:19-24 Point',
        '8:20-25 build',
        '9:24-29 Thing',
        '12:9-16 list → forEach',
        '12:38-43 element → visit',
        '13:24-29 repo → fetch',
        '20:17-25 Registry',
        '21:25-31 Registry → create',
      ]);
    });
  });

  test('simple type names of a declared type', () {
    expect(simpleTypeNames('&mut App<R, T>'), ['App', 'R', 'T']);
    expect(simpleTypeNames('*Context'), ['Context']);
    expect(simpleTypeNames('Arc<Mutex<Foo>>'), ['Arc', 'Mutex', 'Foo']);
    expect(simpleTypeNames('Box<dyn Tr>'), ['Box', 'Tr']);
    expect(simpleTypeNames("&'a mut fmt::Formatter<'_>"), ['fmt.Formatter']);
    expect(simpleTypeNames('Optional[Foo]'), ['Optional', 'Foo']);
    expect(simpleTypeNames('list[Foo]'), ['list', 'Foo']);
    expect(simpleTypeNames('http.ResponseWriter'), ['http.ResponseWriter']);
    expect(simpleTypeNames('crate::app::App'), ['crate.app.App']);
    expect(simpleTypeNames('Arc<std::sync::Mutex<Foo>>'), [
      'Arc',
      'std.sync.Mutex',
      'Foo',
    ]);
    expect(simpleTypeNames('Vec::<u8>'), ['Vec', 'u8']);
    expect(simpleTypeNames(': Request<T>'), ['Request', 'T']);
    expect(simpleTypeNames('impl Iterator<Item = Foo>'), [
      'Iterator',
      'Item',
      'Foo',
    ]);
    // Arrays, slices and function types name no receiver type.
    expect(simpleTypeNames('Foo[]'), isEmpty);
    expect(simpleTypeNames('[]Foo'), isEmpty);
    expect(simpleTypeNames('(a: A) => B'), isEmpty);
    expect(simpleTypeNames('func(int) error'), isEmpty);
  });

  test('a type parameter types nothing; an outer one does not leak', () async {
    const source = """
fn outer<T>(a: T, b: Vec<T>, c: Foo) {}
fn other(d: T) {}
""";
    final symbols = (await analyzer.symbols('a.rs', source))!;
    expect(describeBindings(symbols), [
      '1 a',
      '1 b: Vec',
      '1 c: Foo',
      '2 d: T',
    ]);
  });
}
