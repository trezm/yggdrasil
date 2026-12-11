import 'dart:convert';

import 'package:test/test.dart';
import 'package:ygg_cli/ygg_cli.dart';

import 'sample_analysis.dart';

void main() {
  test('top-level keys and their order', () {
    final analysis = sampleAnalysis();
    expect(analysisToJson(analysis).keys, [
      'info',
      'files',
      'blocks',
      'edges',
      'forest',
      'warnings',
    ]);
    expect(
      analysisToJson(analysis, counts: AnalysisCounts.of(analysis)).keys.last,
      'stats',
    );
  });

  test('blocks, edges and forest', () {
    final json =
        jsonDecode(renderJson(sampleAnalysis())) as Map<String, Object?>;
    final blocks = (json['blocks']! as List).cast<Map<String, Object?>>();
    expect(blocks, hasLength(8));
    expect(blocks.first.keys, [
      'id',
      'kind',
      'changeType',
      'path',
      'previousPath',
      'name',
      'qualifiedName',
      'symbolKind',
      'scope',
      'qualifier',
      'headSpan',
      'baseSpan',
      'additions',
      'deletions',
      'language',
    ]);
    expect(blocks[2], containsPair('changeType', 'removed'));
    expect(blocks[2], containsPair('headSpan', null));
    expect(blocks[2], containsPair('baseSpan', {'start': 10, 'end': 13}));

    final edges = (json['edges']! as List).cast<Map<String, Object?>>();
    expect(edges[2], {
      'from': 'src/a.rs#main',
      'to': 'src/a.rs#old',
      'confidence': 'resolved',
      'sites': [
        {'side': 'head', 'line': 4, 'column': 4, 'endColumn': 7},
        {'side': 'base', 'line': 4, 'column': 4, 'endColumn': 7},
      ],
    });

    final forest = json['forest']! as Map<String, Object?>;
    expect(forest['declarations'], ['src/a.rs#Config@Display']);
    expect(forest['others'], ['src/a.rs#', 'README.md']);
    final trees = (forest['callTrees']! as List).cast<Map<String, Object?>>();
    expect(trees[1], {
      'block': 'tools/b.py#run',
      'kind': 'block',
      'viaConfidence': null,
      'children': [
        {
          'block': 'src/a.rs#Parser::parse',
          'kind': 'repeat',
          'viaConfidence': 'ambiguous',
          'children': <Object?>[],
        },
      ],
    });
  });

  test('is deterministic', () {
    expect(renderJson(sampleAnalysis()), renderJson(sampleAnalysis()));
  });
}
