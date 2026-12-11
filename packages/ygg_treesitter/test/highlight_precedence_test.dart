import 'package:test/test.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_treesitter/src/highlights.dart';
import 'package:ygg_treesitter/src/query.dart';
import 'package:ygg_treesitter/src/source_text.dart';

/// `text@scope` tokens of line 1 of [source] highlighted with [query] (Rust).
List<String> highlight(String query, String source) {
  final compiled = CompiledQuery('rust', query);
  addTearDown(compiled.dispose);
  final text = SourceText(source);
  final FileHighlights lines = extractHighlights(
    source: text,
    result: compiled.run(text),
    captureNames: compiled.captureNames,
  );
  return [
    for (final t in lines[0]) '${source.substring(t.start, t.end)}@${t.scope}',
  ];
}

void main() {
  const source = 'fn main() {}';

  test('same node: the later pattern wins', () {
    expect(
      highlight(
        '(identifier) @a\n(function_item name: (identifier) @b)',
        source,
      ),
      ['main@b'],
    );
    expect(
      highlight(
        '(function_item name: (identifier) @b)\n(identifier) @a',
        source,
      ),
      ['main@a'],
    );
  });

  test('nested nodes: the inner capture wins inside, the outer around it', () {
    expect(highlight('(function_item) @outer\n(identifier) @inner', source), [
      'fn @outer',
      'main@inner',
      '() {}@outer',
    ]);
    // Pattern order does not matter for nesting.
    expect(highlight('(identifier) @inner\n(function_item) @outer', source), [
      'fn @outer',
      'main@inner',
      '() {}@outer',
    ]);
  });

  test('captures starting with _ are not highlights', () {
    expect(highlight('((identifier) @_x @y (#eq? @_x "main"))', source), [
      'main@y',
    ]);
  });
}
