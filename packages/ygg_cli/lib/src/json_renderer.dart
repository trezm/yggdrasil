/// The machine-readable output of `ygg tree --json`.
library;

import 'dart:convert';

import 'package:ygg_core/model.dart';

import 'stats.dart';

/// The JSON document for [analysis], as nested maps with a fixed key order.
///
/// Top-level keys: `info`, `files`, `blocks`, `edges`, `forest`, `warnings`,
/// and `stats` when [counts] is given. `forest` has `callTrees` and `tests`
/// (nested nodes), then `declarations` and `others` (block ids), in that
/// order; every block id occurs in exactly one of them as a node of kind
/// `block`. Every object always has all of its
/// keys (absent values are `null`). Lines are 1-based; call-site columns are
/// the model's 0-based UTF-16 `[column, endColumn)` range.
Map<String, Object?> analysisToJson(
  ReviewAnalysis analysis, {
  AnalysisCounts? counts,
  StageTimings? timings,
}) {
  final info = analysis.info;
  return {
    'info': {
      'title': info.title,
      'baseLabel': info.baseLabel,
      'headLabel': info.headLabel,
      'baseSha': info.baseSha,
      'headSha': info.headSha,
      'author': info.author,
      'url': info.url,
      'pullRequest': info.pullRequest?.toString(),
      'state': info.state,
      'isDraft': info.isDraft,
    },
    'files': [
      for (final f in analysis.files)
        {
          'path': f.path,
          'previousPath': f.previousPath,
          'status': f.status.name,
          'isBinary': f.isBinary,
          'additions': f.additions,
          'deletions': f.deletions,
        },
    ],
    'blocks': [
      for (final b in analysis.graph.blocks.values)
        {
          'id': b.id,
          'kind': b.kind.name,
          'changeType': b.changeType.name,
          'path': b.path,
          'previousPath': b.previousPath,
          'name': b.name,
          'qualifiedName': b.qualifiedName,
          'symbolKind': b.symbolKind?.name,
          'scope': b.scope,
          'qualifier': b.qualifier,
          'headSpan': _span(b.headSpan),
          'baseSpan': _span(b.baseSpan),
          'additions': b.additions,
          'deletions': b.deletions,
          'language': b.language,
          'isTest': b.isTest,
        },
    ],
    'edges': [
      for (final e in analysis.graph.edges)
        {
          'from': e.from,
          'to': e.to,
          'confidence': e.confidence.name,
          'sites': [
            for (final s in e.sites)
              {
                'side': s.side.name,
                'line': s.line,
                'column': s.column,
                'endColumn': s.endColumn,
              },
          ],
        },
    ],
    'forest': {
      'callTrees': [for (final t in analysis.forest.callTrees) _node(t)],
      'tests': [for (final t in analysis.forest.tests) _node(t)],
      'declarations': [for (final t in analysis.forest.declarations) t.blockId],
      'others': [for (final t in analysis.forest.others) t.blockId],
    },
    'warnings': analysis.warnings,
    if (counts != null) 'stats': _stats(counts, timings),
  };
}

/// [analysisToJson] encoded with two-space indentation and a final newline.
String renderJson(
  ReviewAnalysis analysis, {
  AnalysisCounts? counts,
  StageTimings? timings,
}) =>
    '${const JsonEncoder.withIndent('  ').convert(analysisToJson(analysis, counts: counts, timings: timings))}\n';

Map<String, Object?>? _span(LineSpan? span) =>
    span == null ? null : {'start': span.start, 'end': span.end};

Map<String, Object?> _node(TreeNode node) => {
  'block': node.blockId,
  'kind': node.kind.name,
  'viaConfidence': node.via?.confidence.name,
  'children': [for (final c in node.children) _node(c)],
};

Map<String, Object?> _stats(AnalysisCounts c, StageTimings? timings) => {
  'files': c.files,
  'blocks': c.blocks,
  'blocksByKind': {
    for (final MapEntry(:key, :value) in c.blocksByKind.entries)
      key.name: value,
  },
  'blocksByChange': {
    for (final MapEntry(:key, :value) in c.blocksByChange.entries)
      key.name: value,
  },
  'callables': {'code': c.codeCallables, 'test': c.testCallables},
  'edgesResolved': c.resolvedEdges,
  'edgesAmbiguous': c.ambiguousEdges,
  'callTrees': _trees(c.callTrees),
  'testTrees': _trees(c.testTrees),
  'timingsMs': timings == null
      ? null
      : {
          for (final MapEntry(:key, :value) in timings.stages.entries)
            key.name: value.inMilliseconds,
          'total': timings.total.inMilliseconds,
        },
};

Map<String, Object?> _trees(TreeCounts t) => {
  'trees': t.trees,
  'singleNodeTrees': t.singleNodeTrees,
  'maxDepth': t.maxDepth,
  'repeatNodes': t.repeatNodes,
  'cycleNodes': t.cycleNodes,
};
