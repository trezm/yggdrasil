/// Linking changed blocks by the calls between them (design §1, step 3).
library;

import '../model/change_graph.dart';
import '../model/diff.dart';
import '../model/symbols.dart';
import 'attribution.dart';
import 'call_resolver.dart';

/// The symbols of one file on both sides and the owner of each line.
final class FileCalls {
  const FileCalls({
    required this.ownerOf,
    this.inCallable,
    this.base,
    this.head,
  });

  /// The calls, bindings and definitions of [attribution]'s file.
  FileCalls.of(FileAttribution attribution, {this.base, this.head})
    : ownerOf = attribution.ownerOf,
      inCallable = attribution.inCallable;

  final BlockOwner ownerOf;

  /// Whether a line lies inside a callable definition; bindings outside every
  /// callable are file-level. Null: no binding is file-level.
  final CallableTest? inCallable;

  final FileSymbols? base;
  final FileSymbols? head;

  FileSymbols? on(DiffSide side) => side == DiffSide.base ? base : head;
}

/// The call edges between [blocks] (all blocks of the analysis, in block
/// order).
///
/// A call belongs to the block owning its line; only callable blocks are
/// callers. Head-side calls link to blocks that exist at head; base-side
/// calls link only to `removed` blocks, and only from blocks with a base
/// span. All sites between an ordered pair form one edge, which is
/// `resolved` when any of its sites is. Edges are ordered by caller (block
/// order), then by first site.
///
/// [types] defaults to the index of the symbols of [files].
List<CallEdge> resolveCalls({
  required List<ChangeBlock> blocks,
  required List<FileCalls> files,
  TypeIndex? types,
  CallResolverFactory resolverFactory = NameCallResolver.new,
}) {
  final index =
      types ??
      TypeIndex.of([
        for (final f in files) ...[?f.base, ?f.head],
      ]);
  final byId = {for (final b in blocks) b.id: b};
  final callables = blocks.where((b) => b.kind == BlockKind.callable);
  final headResolver = resolverFactory(
    callables.where((b) => b.headSpan != null),
    index,
  );
  final baseResolver = resolverFactory(
    callables.where((b) => b.baseSpan != null),
    index,
  );

  final sites = <(String, String), List<(CallSite, EdgeConfidence)>>{};
  void collect(FileCalls file, DiffSide side) {
    final symbols = file.on(side);
    if (symbols == null) return;
    // One pass over the bindings and one over the definitions per file and
    // side; a caller's scope is then a lookup.
    final localsByOwner = <String, List<LocalBinding>>{};
    final fileLevel = <LocalBinding>[];
    for (final b in symbols.bindings) {
      final inCallable = file.inCallable?.call(side, b.line);
      if (inCallable == false) {
        fileLevel.add(b);
      } else if (file.ownerOf(side, b.line) case final owner?) {
        (localsByOwner[owner] ??= []).add(b);
      }
    }
    final fileTypes = bindingTypes(fileLevel);
    final nestedByOwner = <String, Set<String>>{};
    for (final d in symbols.defs) {
      if (!d.kind.isCallable) continue;
      final owner = byId[file.ownerOf(side, d.span.start)];
      if (owner == null || owner.kind != BlockKind.callable) continue;
      final span = side == DiffSide.head ? owner.headSpan : owner.baseSpan;
      if (span != null && span.containsSpan(d.span) && d.span != span) {
        (nestedByOwner[owner.id] ??= {}).add(d.name);
      }
    }
    final scopes = <String, CallerScope>{};
    CallerScope scopeOf(ChangeBlock caller) => scopes.putIfAbsent(
      caller.id,
      () => CallerScope(
        locals: localsByOwner[caller.id] ?? const [],
        fileTypes: fileTypes,
        nestedFunctions: nestedByOwner[caller.id] ?? const {},
      ),
    );

    for (final call in symbols.calls) {
      final caller = byId[file.ownerOf(side, call.line)];
      if (caller == null || caller.kind != BlockKind.callable) continue;
      if (side == DiffSide.base && caller.baseSpan == null) continue;
      final resolver = side == DiffSide.head ? headResolver : baseResolver;
      final resolution = resolver.resolve(caller, call, scopeOf(caller));
      for (final target in resolution.targets) {
        if (target == caller.id) continue;
        if (side == DiffSide.base &&
            byId[target]?.changeType != ChangeType.removed) {
          continue;
        }
        final site = CallSite(
          side: side,
          line: call.line,
          column: call.column,
          endColumn: call.endColumn,
        );
        (sites[(caller.id, target)] ??= []).add((site, resolution.confidence));
      }
    }
  }

  for (final file in files) {
    collect(file, DiffSide.head);
    collect(file, DiffSide.base);
  }

  final order = {for (var i = 0; i < blocks.length; i++) blocks[i].id: i};
  final edges = [
    for (final MapEntry(key: (from, to), value: list) in sites.entries)
      CallEdge(
        from: from,
        to: to,
        sites: [for (final (s, _) in list) s]..sort(compareSites),
        confidence: list.any((e) => e.$2 == EdgeConfidence.resolved)
            ? EdgeConfidence.resolved
            : EdgeConfidence.ambiguous,
      ),
  ];
  edges.sort((a, b) {
    final c = order[a.from]!.compareTo(order[b.from]!);
    if (c != 0) return c;
    final s = compareSites(a.sites.first, b.sites.first);
    return s != 0 ? s : order[a.to]!.compareTo(order[b.to]!);
  });
  return edges;
}

/// Source order of call sites: head before base, then line, then column.
int compareSites(CallSite a, CallSite b) {
  if (a.side != b.side) return a.side == DiffSide.head ? -1 : 1;
  if (a.line != b.line) return a.line.compareTo(b.line);
  return a.column.compareTo(b.column);
}
