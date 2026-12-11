import 'dart:convert';

import 'package:test/test.dart';
import 'package:ygg_cli/ygg_cli.dart';
import 'package:ygg_core/model.dart';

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
    expect(blocks, hasLength(9));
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
      'isTest',
    ]);
    expect(blocks[7], containsPair('isTest', true));
    expect(blocks.first, containsPair('isTest', false));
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
    expect(forest.keys, ['callTrees', 'tests', 'declarations', 'others']);
    expect(forest['tests'], [
      {
        'block': 'tests/test_b.py#test_run',
        'kind': 'block',
        'viaConfidence': null,
        'children': [
          {
            'block': 'tools/b.py#run',
            'kind': 'repeat',
            'viaConfidence': 'resolved',
            'children': <Object?>[],
          },
        ],
      },
    ]);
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

  test('stats', () {
    final analysis = sampleAnalysis();
    final json = analysisToJson(
      analysis,
      counts: AnalysisCounts.of(analysis),
      timings: const StageTimings({
        AnalysisStage.parsing: Duration(milliseconds: 40),
      }, total: Duration(milliseconds: 50)),
    );
    expect(json['stats'], {
      'files': 4,
      'blocks': 9,
      'blocksByKind': {
        'callable': 6,
        'container': 1,
        'fileScope': 1,
        'file': 1,
      },
      'blocksByChange': {'added': 3, 'modified': 5, 'removed': 1},
      'callables': {'code': 5, 'test': 1},
      'edgesResolved': 4,
      'edgesAmbiguous': 2,
      'callTrees': {
        'trees': 2,
        'singleNodeTrees': 0,
        'maxDepth': 3,
        'repeatNodes': 1,
        'cycleNodes': 1,
      },
      'testTrees': {
        'trees': 1,
        'singleNodeTrees': 0,
        'maxDepth': 2,
        'repeatNodes': 1,
        'cycleNodes': 0,
      },
      'timingsMs': {'parsing': 40, 'total': 50},
    });
  });

  test('warnings', () {
    final json = analysisToJson(sampleAnalysis(warnings: ['x.rs: syntax']));
    expect(json['warnings'], ['x.rs: syntax']);
  });

  test('is deterministic', () {
    expect(renderJson(sampleAnalysis()), renderJson(sampleAnalysis()));
  });
}
