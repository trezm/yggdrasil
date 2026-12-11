import 'package:test/test.dart';
import 'package:ygg_core/model.dart';

import 'support.dart';

void main() {
  // TypeScript and TSX share the JavaScript patterns for these forms.
  for (final path in ['lib/app.js', 'lib/app.ts', 'lib/app.tsx']) {
    group('functions assigned to properties ($path)', () {
      late FileSymbols symbols;
      setUpAll(() async {
        symbols = (await analyzer.symbols(path, fixture('assignments.js')))!;
      });

      test('definitions', () {
        expect(symbols.hasErrors, isFalse);
        expect(describeDefs(symbols), [
          'L3 variable app @3',
          'L3 function createApplication @3',
          'L5-10 method app.init @8',
          'L12-13 method app.handle @13',
          'L15-17 method Router.route @15',
          'L19 function json @19',
          'L20 function text @20',
          'L22-26 method res.contentType @23',
          'L22-26 method res.type @24',
          'L28-30 function View @28',
          'L32-34 method helpers.trim @32',
          'L38 function factory @38',
        ]);
      });

      test('scopes and kinds', () {
        final init = def(symbols, 'app.init');
        expect(init.name, 'init');
        expect(init.scope, ['app']);
        expect(init.qualifier, isNull);
        expect(def(symbols, 'Router.route').scope, ['Router']);
        expect(def(symbols, 'json').scope, isEmpty);
        expect(def(symbols, 'text').kind, SymbolKind.function);
        expect(
          symbols.defs.where((d) => d.name == 'render' || d.name == 'settings'),
          isEmpty,
        );
      });

      test('calls inside assigned functions', () {
        expect(describeCalls(symbols), [
          '9:7-27 this → defaultConfiguration',
          '13:31-35 app → init',
          '16:13-18 Route',
          '25:14-17 this → set',
          '33:11-15 s → trim',
        ]);
      });
    });
  }

  test('express-style file: every `app.x = function` is a definition', () async {
    const count = 200;
    final source = StringBuffer(
      "'use strict';\n\nvar app = exports = module.exports = {};\n",
    );
    for (var i = 0; i < count; i++) {
      source.write('\n/**\n * Method $i.\n * @public\n */\n\n');
      source.write(
        'app.m$i = function m$i(a, b) {\n  return this.m${i + 1}(a, b);\n};\n',
      );
    }
    final symbols = (await analyzer.symbols('lib/application.js', '$source'))!;
    // `var app = …` is a top-level variable.
    expect(describeDefs(symbols).first, 'L3 variable app @3');
    final methods = symbols.defs.skip(1).toList();
    expect(methods, hasLength(count));
    for (final (i, d) in methods.indexed) {
      expect(d.qualifiedName, 'app.m$i');
      expect(d.kind, SymbolKind.method);
      expect(d.scope, ['app']);
      // The blank line after each JSDoc block keeps it out of the span.
      final line = 4 + i * 9 + 6;
      expect(d.span, LineSpan(line, line + 2));
    }
    expect(symbols.calls, hasLength(count));
    expect(symbols.calls.every((c) => c.receiver == 'this'), isTrue);
  });
}
