import 'package:test/test.dart';
import 'package:ygg_treesitter/src/generated/queries.g.dart';
import 'package:ygg_treesitter/src/languages.dart';
import 'package:ygg_treesitter/src/query.dart';
import 'package:ygg_treesitter/src/symbols.dart';

void main() {
  for (final language in languages) {
    for (final key in [language.symbolsQuery, language.highlightsQuery]) {
      test('$key compiles for ${language.id}', () {
        final query = CompiledQuery(language.id, queries[key]!);
        addTearDown(query.dispose);
        if (key.endsWith('symbols.scm')) {
          expect(symbolCaptureNames, containsAll(query.captureNames));
        }
      });
    }
  }
}
