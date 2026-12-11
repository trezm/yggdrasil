/// The human-readable output of `ygg tree`.
library;

import 'package:ygg_core/model.dart';

import 'stats.dart';

/// Renders a [ReviewAnalysis] as text. The output depends only on the
/// analysis and the options (and [StageTimings] when given), so it is
/// deterministic.
///
/// Markers are textual, colour only emphasises them: `[new]` / `[removed]`
/// for added / removed blocks, `?` for a node reached through an ambiguous
/// edge, `↗` for a repeat (expanded elsewhere) and `↻` for a cycle (an
/// ancestor of itself). A definition's qualifier is shown as `@qualifier`.
/// Call-site columns are 1-based.
final class TextRenderer {
  const TextRenderer({
    this.color = false,
    this.edges = false,
    this.counts,
    this.timings,
  });

  /// Whether to emit ANSI escape sequences.
  final bool color;

  /// Whether to list every edge after the forest.
  final bool edges;

  /// When set, a STATS section with these counts is printed.
  final AnalysisCounts? counts;

  /// Printed in the STATS section when [counts] is set.
  final StageTimings? timings;

  /// The full output, ending with a newline.
  String render(ReviewAnalysis analysis) {
    final out = StringBuffer();
    _header(out, analysis);
    final graph = analysis.graph;
    final forest = analysis.forest;
    var marks = false;

    if (forest.callTrees.isNotEmpty) {
      out.writeln(_bold('CALL TREES (${forest.callTrees.length})'));
      for (var i = 0; i < forest.callTrees.length; i++) {
        marks |= _tree(
          out,
          graph,
          forest.callTrees[i],
          '',
          i == forest.callTrees.length - 1,
        );
      }
    }
    for (final (title, nodes) in [
      ('TYPES & DECLARATIONS', forest.declarations),
      ('OTHER CHANGES', forest.others),
    ]) {
      if (nodes.isEmpty) continue;
      out.writeln(_bold('$title (${nodes.length})'));
      for (var i = 0; i < nodes.length; i++) {
        marks |= _tree(out, graph, nodes[i], '', i == nodes.length - 1);
      }
    }
    if (graph.blocks.isEmpty) out.writeln('No changes.');
    if (marks) {
      out.writeln(
        _dim('legend: ? ambiguous edge   ↗ shown above   ↻ calls an ancestor'),
      );
    }

    if (edges) _edges(out, graph);
    if (counts != null) _stats(out, counts!, timings);
    if (analysis.warnings.isNotEmpty) {
      out.writeln(_yellow('WARNINGS (${analysis.warnings.length})'));
      for (final w in analysis.warnings) {
        out.writeln('  $w');
      }
    }
    return out.toString();
  }

  void _header(StringBuffer out, ReviewAnalysis analysis) {
    final info = analysis.info;
    var additions = 0, deletions = 0;
    for (final f in analysis.files) {
      additions += f.additions;
      deletions += f.deletions;
    }
    final files = analysis.files.length;
    final labels = '${info.headLabel} ← ${info.baseLabel}';
    if (info.pullRequest != null) {
      out.writeln(_bold('${info.pullRequest}  ${info.title}'));
    }
    out.writeln(
      [
        _bold(labels),
        '(${_short(info.baseSha)}..${_short(info.headSha)})',
        '$files ${files == 1 ? 'file' : 'files'}',
        '${_green('+$additions')} ${_red('−$deletions')}',
      ].join('  '),
    );
    if (info.pullRequest == null && info.title != labels) {
      out.writeln(info.title);
    }
  }

  /// Writes [node] and its subtree; returns whether a legend marker was used.
  bool _tree(
    StringBuffer out,
    ChangeGraph graph,
    TreeNode node,
    String indent,
    bool last,
  ) {
    final block = graph.blocks[node.blockId]!;
    final ambiguous = node.via?.confidence == EdgeConfidence.ambiguous;
    final dimmed = ambiguous || node.kind != TreeNodeKind.block;
    // A dimmed line is dimmed as a whole, without colours inside it.
    final p = dimmed ? const TextRenderer() : this;
    final parts = <String>[p._label(block)];
    final location = _location(block);
    if (location != null) parts.add(location);
    if (node.kind == TreeNodeKind.block) {
      final c = p._counts(block);
      if (c.isNotEmpty) parts.add(c);
      switch (block.changeType) {
        case ChangeType.added:
          parts.add(p._green('[new]'));
        case ChangeType.removed:
          parts.add(p._red('[removed]'));
        case ChangeType.modified:
          break;
      }
    }
    if (ambiguous) parts.add('?');
    switch (node.kind) {
      case TreeNodeKind.repeat:
        parts.add('↗');
      case TreeNodeKind.cycle:
        parts.add('↻');
      case TreeNodeKind.block:
        break;
    }
    var marks = dimmed;
    final joined = parts.join('  ');
    final line = dimmed ? _dim(joined) : joined;
    out.writeln('$indent${last ? '└─ ' : '├─ '}$line');
    final childIndent = '$indent${last ? '   ' : '│  '}';
    for (var i = 0; i < node.children.length; i++) {
      marks |= _tree(
        out,
        graph,
        node.children[i],
        childIndent,
        i == node.children.length - 1,
      );
    }
    return marks;
  }

  /// Kind glyph and qualified name, plus `@qualifier` (e.g. the trait of a
  /// Rust trait impl) so that `W::status` and `W::status @Ctx` differ.
  String _label(ChangeBlock block) {
    final qualified = block.qualifier == null
        ? block.qualifiedName
        : '${block.qualifiedName} @${block.qualifier}';
    final name = block.changeType == ChangeType.removed
        ? _red(qualified)
        : qualified;
    return switch (block.kind) {
      BlockKind.callable => 'ƒ $name',
      BlockKind.container => '◇ ${block.symbolKind?.name ?? 'type'} $name',
      BlockKind.fileScope => '▤ $name (file scope)',
      BlockKind.file => '▤ $name',
    };
  }

  /// `path:line` for definitions (the base line for removed ones); null for
  /// file-level blocks, whose label already is the path.
  String? _location(ChangeBlock block) {
    if (block.kind == BlockKind.fileScope || block.kind == BlockKind.file) {
      return null;
    }
    final span = block.headSpan ?? block.baseSpan;
    return span == null ? block.path : '${block.path}:${span.start}';
  }

  String _counts(ChangeBlock block) => [
    if (block.additions > 0) _green('+${block.additions}'),
    if (block.deletions > 0) _red('−${block.deletions}'),
  ].join(' ');

  void _edges(StringBuffer out, ChangeGraph graph) {
    out.writeln(_bold('EDGES (${graph.edges.length})'));
    for (final e in graph.edges) {
      final sites = [
        for (final s in e.sites) '${s.side.name}:${s.line}:${s.column + 1}',
      ].join(' ');
      final line = '  ${e.from} → ${e.to}  ${e.confidence.name}  $sites';
      out.writeln(e.confidence == EdgeConfidence.ambiguous ? _dim(line) : line);
    }
  }

  void _stats(StringBuffer out, AnalysisCounts c, StageTimings? timings) {
    String list<T extends Enum>(Map<T, int> m) => [
      for (final MapEntry(:key, :value) in m.entries) '${key.name} $value',
    ].join(', ');
    out.writeln(_bold('STATS'));
    final rows = [
      ('files', '${c.files}'),
      ('blocks', '${c.blocks}  (${list(c.blocksByKind)})'),
      ('change types', list(c.blocksByChange)),
      (
        'edges',
        '${c.resolvedEdges + c.ambiguousEdges}  (resolved ${c.resolvedEdges}, '
            'ambiguous ${c.ambiguousEdges})',
      ),
      (
        'call trees',
        '${c.trees}  (single node ${c.singleNodeTrees}, max depth '
            '${c.maxDepth}, repeats ${c.repeatNodes}, cycles ${c.cycleNodes})',
      ),
      if (timings != null)
        for (final MapEntry(:key, :value) in timings.stages.entries)
          ('time ${key.name}', _ms(value)),
      if (timings != null) ('time total', _ms(timings.total)),
    ];
    for (final (name, value) in rows) {
      out.writeln('  ${name.padRight(24)}$value');
    }
  }

  static String _ms(Duration d) => '${d.inMilliseconds} ms';

  static String _short(String sha) =>
      sha.length > 7 ? sha.substring(0, 7) : sha;

  String _sgr(String code, String text) =>
      color ? '\x1B[${code}m$text\x1B[0m' : text;
  String _bold(String text) => _sgr('1', text);
  String _dim(String text) => _sgr('2', text);
  String _red(String text) => _sgr('31', text);
  String _green(String text) => _sgr('32', text);
  String _yellow(String text) => _sgr('33', text);
}
