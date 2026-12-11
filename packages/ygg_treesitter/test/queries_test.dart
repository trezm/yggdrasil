import 'dart:io';

import 'package:test/test.dart';
import 'package:ygg_treesitter/src/generated/queries.g.dart';
import 'package:ygg_treesitter/src/languages.dart';
import 'package:ygg_treesitter/src/predicates.dart';
import 'package:ygg_treesitter/src/query.dart';
import 'package:ygg_treesitter/src/symbols.dart';

import '../tool/embed_queries.dart';

void main() {
  group('every shipped query compiles for its grammar', () {
    for (final language in languages) {
      for (final key in [language.symbolsQuery, language.highlightsQuery]) {
        test('$key (${language.id})', () {
          final query = CompiledQuery(language.id, queries[key]!);
          addTearDown(query.dispose);
          if (key.endsWith('symbols.scm')) {
            expect(
              query.captureNames.where((n) => !isSymbolCapture(n)),
              isEmpty,
            );
          }
        });
      }
    }
  });

  test('every regex in the shipped queries translates and compiles', () {
    final match = RegExp(
      r'#(?:any-)?(?:not-)?match\?\s+@[\w.]+\s+"((?:[^"\\]|\\.)*)"',
    );
    var count = 0;
    for (final source in queries.values) {
      for (final m in match.allMatches(source)) {
        // Unescape the query string literal (`\\` → `\`, `\"` → `"`).
        final pattern = m
            .group(1)!
            .replaceAllMapped(RegExp(r'\\(.)'), (e) => e.group(1)!);
        expect(() => rustRegExp(pattern), returnsNormally, reason: pattern);
        count++;
      }
    }
    expect(count, greaterThan(20));
  });

  test('the shipped queries use only supported predicates', () {
    final predicate = RegExp(r'\(#([\w-]+[?!])');
    final used = {
      for (final source in queries.values)
        for (final m in predicate.allMatches(source)) m.group(1)!,
    };
    expect(used, {
      'eq?',
      'not-eq?',
      'match?',
      'not-match?',
      'any-of?',
      'not-any-of?',
      'is-not?',
    });
  });

  test('lib/src/generated/queries.g.dart is up to date', () {
    final current = File(generatedPath).readAsStringSync();
    expect(
      current,
      generateQueries(Directory.current),
      reason: 'run `dart run tool/embed_queries.dart`',
    );
  });

  test('highlight sections are the pinned upstream files', () {
    final marker = RegExp(r'^; ==== (\w+):(\S+) .*$', multiLine: true);
    for (final language in languages) {
      final file = File('queries/${language.id}/highlights.scm');
      if (!file.existsSync()) continue;
      final text = file.readAsStringSync();
      final markers = marker.allMatches(text).toList();
      expect(markers, isNotEmpty, reason: file.path);
      for (var i = 0; i < markers.length; i++) {
        final m = markers[i];
        final body = text.substring(
          m.end + 1,
          i + 1 < markers.length ? markers[i + 1].start : text.length,
        );
        final upstream = File(
          'third_party/${m.group(1)}/${m.group(2)}',
        ).readAsStringSync();
        if (m.group(0)!.endsWith('[reordered]')) {
          List<String> sorted(String s) => s.split('\n')..sort();
          expect(sorted(body), sorted(upstream), reason: m.group(0));
        } else {
          expect(body, upstream, reason: m.group(0));
        }
      }
    }
  });
}
