import 'dart:io';

import 'package:test/test.dart';
import 'package:ygg_treesitter/src/languages.dart';
import 'package:ygg_treesitter/src/manifest.dart';

void main() {
  final manifest = Manifest.load(Directory.current);

  test('third_party/ matches grammars.json', () {
    expect(manifest.problems(Directory.current), isEmpty);
  });

  test('every language has exactly one grammar and vice versa', () {
    final grammarLanguages = [
      for (final g in manifest.grammars)
        for (final l in g.languages) l.id,
    ];
    expect(grammarLanguages.toSet(), hasLength(grammarLanguages.length));
    expect(grammarLanguages.toSet(), {for (final l in languages) l.id});
  });

  test('wrapper translation units have unique names', () {
    final names = [
      for (final g in manifest.grammars)
        for (final path in g.wrappers.keys) path.split('/').last,
    ];
    expect(names.toSet(), hasLength(names.length));
  });

  test('the languages header lists every grammar entry point', () {
    for (final g in manifest.grammars) {
      for (final l in g.languages) {
        expect(
          manifest.languagesHeader,
          contains('X("${l.id}", ${l.function})'),
        );
      }
    }
  });
}
