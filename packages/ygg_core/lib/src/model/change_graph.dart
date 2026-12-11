/// The review units ("blocks"), the call graph between them, and the forest
/// that is shown to the reviewer.
library;

import 'diff.dart';
import 'symbols.dart';

enum BlockKind {
  /// A function / method / constructor that has changed lines.
  callable,

  /// A declaration with changed lines that are NOT inside any callable: a
  /// type / trait / impl / module (fields, signature, attributes, ...), or a
  /// top-level constant, variable or type alias.
  container,

  /// Changed lines of a parsed file that are not inside any definition
  /// (imports, top-level statements, ...). At most one per file.
  fileScope,

  /// A whole file that could not be broken down: unsupported language, binary,
  /// docs, config, or no usable patch. Exactly one per such file.
  file,
}

enum ChangeType { added, modified, removed }

/// One reviewable unit. Every changed line of the change set belongs to
/// exactly one block.
final class ChangeBlock {
  const ChangeBlock({
    required this.id,
    required this.kind,
    required this.changeType,
    required this.path,
    required this.name,
    required this.qualifiedName,
    this.previousPath,
    this.symbolKind,
    this.scope = const [],
    this.qualifier,
    this.headSpan,
    this.baseSpan,
    this.additions = 0,
    this.deletions = 0,
    this.language,
    this.isTest = false,
  });

  /// Unique within an analysis and stable across re-analysis of the same
  /// change set:
  /// - definitions: `<path>#<qualifiedName>`, then `@<qualifier>` when there
  ///   is one, then `~n` when several definitions would otherwise share the id,
  /// - file scope: `<path>#`,
  /// - whole file: `<path>`.
  final String id;

  final BlockKind kind;
  final ChangeType changeType;

  /// Path of the file at head (at base when the file was removed).
  final String path;
  final String? previousPath;

  /// Short display name: the definition name, or the file's base name.
  final String name;

  /// Display name with scope, e.g. `Server::handle_request`; the file path for
  /// [BlockKind.fileScope] and [BlockKind.file].
  final String qualifiedName;

  /// Null for [BlockKind.fileScope] and [BlockKind.file].
  final SymbolKind? symbolKind;
  final List<String> scope;
  final String? qualifier;

  /// Extent of the definition at head / base. Null on a side where the
  /// definition does not exist, and for fileScope / file blocks.
  final LineSpan? headSpan;
  final LineSpan? baseSpan;

  /// Changed lines attributed to this block.
  final int additions;
  final int deletions;

  final String? language;

  /// Code that exercises the code under review rather than being it: test,
  /// benchmark, example or fixture code, judged by the file path (`tests/`,
  /// `examples/`, `*_test.go`, `*.spec.ts`, ...) and by an enclosing `tests`
  /// module. Such callables are listed under [ChangeForest.tests] and are
  /// never the target of a call from other code.
  final bool isTest;
}

enum EdgeConfidence {
  /// Exactly one target, backed by solid evidence.
  resolved,

  /// Name matched, but the receiver type is unknown or several definitions
  /// qualify. Shown, but visually de-emphasised.
  ambiguous,
}

/// Where, inside the caller, a call happens.
final class CallSite {
  const CallSite({
    required this.side,
    required this.line,
    required this.column,
    required this.endColumn,
  });

  final DiffSide side;

  /// 1-based line on [side].
  final int line;

  /// 0-based UTF-16 column range of the callee name on that line.
  final int column;
  final int endColumn;
}

/// "[from] calls [to]", both being changed blocks.
final class CallEdge {
  const CallEdge({
    required this.from,
    required this.to,
    required this.sites,
    this.confidence = EdgeConfidence.resolved,
  });

  final String from;
  final String to;

  /// In source order. Never empty.
  final List<CallSite> sites;
  final EdgeConfidence confidence;
}

/// Changed blocks and the calls between them.
final class ChangeGraph {
  ChangeGraph({required this.blocks, required this.edges}) {
    for (final e in edges) {
      (_out[e.from] ??= []).add(e);
      (_in[e.to] ??= []).add(e);
    }
  }

  /// All blocks by id, in block order: the order of the files in the change
  /// set, then position in the file.
  final Map<String, ChangeBlock> blocks;

  /// At most one edge per ordered pair. No self edges.
  final List<CallEdge> edges;

  final Map<String, List<CallEdge>> _out = {};
  final Map<String, List<CallEdge>> _in = {};

  /// Edges to the changed blocks that [id] calls.
  List<CallEdge> outgoing(String id) => _out[id] ?? const [];

  /// Edges from the changed blocks that call [id].
  List<CallEdge> incoming(String id) => _in[id] ?? const [];
}

enum TreeNodeKind {
  /// The (single) place where this block is shown with its children.
  block,

  /// The block is already expanded elsewhere in the forest (it has more than
  /// one changed caller). A leaf that navigates to the primary occurrence.
  repeat,

  /// The block is an ancestor of this node (recursion). A leaf.
  cycle,
}

/// A node of the presentation forest. A block can appear several times, but
/// only once with [TreeNodeKind.block].
final class TreeNode {
  const TreeNode({
    required this.blockId,
    this.kind = TreeNodeKind.block,
    this.children = const [],
    this.via,
  });

  final String blockId;
  final TreeNodeKind kind;

  /// Changed blocks called from this one, in order of first call site.
  /// Always empty for [TreeNodeKind.repeat] and [TreeNodeKind.cycle].
  final List<TreeNode> children;

  /// The edge from the parent node to this one. Null for roots.
  final CallEdge? via;
}

/// What the reviewer walks through.
final class ChangeForest {
  const ChangeForest({
    this.callTrees = const [],
    this.tests = const [],
    this.declarations = const [],
    this.others = const [],
  });

  /// Trees of the [BlockKind.callable] blocks that are not test code, built
  /// from the edges between them. Roots are callables that no other changed
  /// non-test callable calls. Largest tree first.
  final List<TreeNode> callTrees;

  /// Trees rooted at test callables ([ChangeBlock.isTest]). Children follow
  /// every edge; a block already shown under [callTrees] (or an earlier test
  /// tree) appears as a [TreeNodeKind.repeat] leaf, so each block is still
  /// expanded exactly once in the whole forest.
  final List<TreeNode> tests;

  /// [BlockKind.container] blocks. Flat.
  final List<TreeNode> declarations;

  /// [BlockKind.fileScope] and [BlockKind.file] blocks. Flat.
  final List<TreeNode> others;

  Iterable<TreeNode> get roots => [
    ...callTrees,
    ...tests,
    ...declarations,
    ...others,
  ];
}
