/// Attribution of changed lines to blocks (design §1.1).
library;

import '../model/change_graph.dart';
import '../model/diff.dart';
import '../model/symbols.dart';
import 'hunks.dart';

/// The block id owning a changed line at [line] on [side], or null when the
/// definition that owns that line has no block (it is unchanged).
typedef BlockOwner = String? Function(DiffSide side, int line);

/// The blocks of one file and the line → block mapping they came from.
final class FileAttribution {
  FileAttribution._(this.change, this.blocks, this.ownerOf);

  final FileChange change;

  /// The file's blocks, in block order.
  final List<ChangeBlock> blocks;

  /// Owner of a line. For a whole-file attribution every line belongs to the
  /// single [BlockKind.file] block.
  final BlockOwner ownerOf;

  /// Whether the file is a single [BlockKind.file] block.
  bool get isWholeFile =>
      blocks.length == 1 && blocks.single.kind == BlockKind.file;
}

/// Whether [def] takes part in attribution.
bool isAttributable(SymbolDef def) =>
    def.kind.isCallable || def.kind.isContainer;

/// The pairing key of a definition: `(callable|container, qualifiedName,
/// qualifier)`.
typedef PairingKey = (bool callable, String qualifiedName, String? qualifier);

PairingKey pairingKeyOf(SymbolDef def) =>
    (def.kind.isCallable, def.qualifiedName, def.qualifier);

/// The natural id of a definition block. [ordinal] is the index of the
/// definition among the definitions of its file and side that share its
/// [PairingKey].
String definitionBlockId(String path, SymbolDef def, int ordinal) =>
    '$path#${def.qualifiedName}'
    '${def.qualifier == null ? '' : '@${def.qualifier}'}'
    '${ordinal > 0 ? '~$ordinal' : ''}';

/// [naturalId] made unique against [usedIds] (by appending `~n` with the
/// smallest free `n` above [ordinal]) and recorded there.
String _claimId(String naturalId, int ordinal, Set<String>? usedIds) {
  if (usedIds == null) return naturalId;
  var id = naturalId;
  for (var n = ordinal + 1; usedIds.contains(id); n++) {
    id = '$naturalId~$n';
  }
  usedIds.add(id);
  return id;
}

/// The single [BlockKind.file] block for [change].
///
/// Pass the same [usedIds] to every call of one analysis to keep block ids
/// unique across files.
FileAttribution attributeWholeFile(
  FileChange change, {
  String? language,
  Set<String>? usedIds,
}) {
  final counts = change.hunks.isEmpty
      ? (additions: change.additions, deletions: change.deletions)
      : countChanges(change.hunks);
  final slash = change.path.lastIndexOf('/');
  final block = ChangeBlock(
    id: _claimId(change.path, 0, usedIds),
    kind: BlockKind.file,
    changeType: _fileChangeType(change.status),
    path: change.path,
    previousPath: change.previousPath,
    name: change.path.substring(slash + 1),
    qualifiedName: change.path,
    additions: counts.additions,
    deletions: counts.deletions,
    language: language,
  );
  return FileAttribution._(change, [block], (_, _) => block.id);
}

ChangeType _fileChangeType(FileStatus status) => switch (status) {
  FileStatus.added => ChangeType.added,
  FileStatus.removed => ChangeType.removed,
  _ => ChangeType.modified,
};

/// Attributes every changed line of [change] to a block, using the
/// definitions of [baseSymbols] for removed lines and of [headSymbols] for
/// added lines (§1.1). A side without symbols has no definitions: its changed
/// lines belong to file scope.
///
/// Pass the same [usedIds] to every call of one analysis to keep block ids
/// unique across files.
FileAttribution attributeFile(
  FileChange change, {
  FileSymbols? baseSymbols,
  FileSymbols? headSymbols,
  Set<String>? usedIds,
}) {
  final base = _SideIndex(baseSymbols);
  final head = _SideIndex(headSymbols);

  // Pair base definitions with head definitions: i-th occurrence of a key
  // with the i-th.
  final headByKey = <PairingKey, List<int>>{};
  for (var i = 0; i < head.defs.length; i++) {
    (headByKey[pairingKeyOf(head.defs[i])] ??= []).add(i);
  }
  final baseToHead = List<int>.filled(base.defs.length, -1);
  final headToBase = List<int>.filled(head.defs.length, -1);
  for (var i = 0; i < base.defs.length; i++) {
    final candidates = headByKey[pairingKeyOf(base.defs[i])];
    final ordinal = base.ordinals[i];
    if (candidates != null && ordinal < candidates.length) {
      baseToHead[i] = candidates[ordinal];
      headToBase[candidates[ordinal]] = i;
    }
  }

  // Count changed lines per owner. Owners: head def index, removed base def
  // index, or file scope.
  final headAdd = List<int>.filled(head.defs.length, 0);
  final headDel = List<int>.filled(head.defs.length, 0);
  final removedDel = List<int>.filled(base.defs.length, 0);
  var scopeAdd = 0, scopeDel = 0;
  for (final hunk in change.hunks) {
    for (final line in hunk.lines) {
      switch (line.kind) {
        case DiffLineKind.context:
          break;
        case DiffLineKind.added:
          final h = head.owner(line.headLine!);
          if (h < 0) {
            scopeAdd++;
          } else {
            headAdd[h]++;
          }
        case DiffLineKind.removed:
          final b = base.owner(line.baseLine!);
          if (b < 0) {
            scopeDel++;
          } else if (baseToHead[b] >= 0) {
            headDel[baseToHead[b]]++;
          } else {
            removedDel[b]++;
          }
      }
    }
  }

  final path = change.path;
  final language = headSymbols?.language ?? baseSymbols?.language;
  ChangeBlock defBlock(
    String id,
    SymbolDef def,
    ChangeType type,
    LineSpan? headSpan,
    LineSpan? baseSpan,
    int additions,
    int deletions,
  ) => ChangeBlock(
    id: id,
    kind: def.kind.isCallable ? BlockKind.callable : BlockKind.container,
    changeType: type,
    path: path,
    previousPath: change.previousPath,
    name: def.name,
    qualifiedName: def.qualifiedName,
    symbolKind: def.kind,
    scope: def.scope,
    qualifier: def.qualifier,
    headSpan: headSpan,
    baseSpan: baseSpan,
    additions: additions,
    deletions: deletions,
    language: language,
  );

  // Blocks in block order: definitions by head position, then file scope. A
  // removed definition is positioned at the head line that follows the place
  // it was removed from, so it comes before a head definition starting there.
  // Rank 0: removed definition (index into base defs); 1: head definition.
  final entries = <(int pos, int rank, int index)>[];
  for (var i = 0; i < head.defs.length; i++) {
    if (headAdd[i] + headDel[i] > 0) {
      entries.add((head.defs[i].span.start, 1, i));
    }
  }
  for (var i = 0; i < base.defs.length; i++) {
    if (removedDel[i] > 0) {
      entries.add((
        headPositionOf(base.defs[i].span.start, change.hunks),
        0,
        i,
      ));
    }
  }
  entries.sort((x, y) {
    final c = x.$1.compareTo(y.$1);
    if (c != 0) return c;
    final s = x.$2.compareTo(y.$2);
    return s != 0 ? s : x.$3.compareTo(y.$3);
  });

  final headIds = List<String?>.filled(head.defs.length, null);
  final removedIds = List<String?>.filled(base.defs.length, null);
  final blocks = <ChangeBlock>[];
  for (final (_, rank, i) in entries) {
    if (rank == 1) {
      final def = head.defs[i];
      final ordinal = head.ordinals[i];
      final id = _claimId(
        definitionBlockId(path, def, ordinal),
        ordinal,
        usedIds,
      );
      headIds[i] = id;
      final b = headToBase[i];
      blocks.add(
        defBlock(
          id,
          def,
          b >= 0 ? ChangeType.modified : ChangeType.added,
          def.span,
          b >= 0 ? base.defs[b].span : null,
          headAdd[i],
          headDel[i],
        ),
      );
    } else {
      final def = base.defs[i];
      final ordinal = base.ordinals[i];
      final id = _claimId(
        definitionBlockId(path, def, ordinal),
        ordinal,
        usedIds,
      );
      removedIds[i] = id;
      blocks.add(
        defBlock(id, def, ChangeType.removed, null, def.span, 0, removedDel[i]),
      );
    }
  }
  String? scopeId;
  if (scopeAdd + scopeDel > 0) {
    scopeId = _claimId('$path#', 0, usedIds);
    blocks.add(
      ChangeBlock(
        id: scopeId,
        kind: BlockKind.fileScope,
        changeType: _fileChangeType(change.status),
        path: path,
        previousPath: change.previousPath,
        name: path.substring(path.lastIndexOf('/') + 1),
        qualifiedName: path,
        additions: scopeAdd,
        deletions: scopeDel,
        language: language,
      ),
    );
  }

  String? ownerOf(DiffSide side, int line) {
    if (side == DiffSide.head) {
      final h = head.owner(line);
      return h < 0 ? scopeId : headIds[h];
    }
    final b = base.owner(line);
    if (b < 0) return scopeId;
    final h = baseToHead[b];
    return h >= 0 ? headIds[h] : removedIds[b];
  }

  return FileAttribution._(change, blocks, ownerOf);
}

/// The attributable definitions of one side and a per-line owner table.
final class _SideIndex {
  factory _SideIndex(FileSymbols? symbols) {
    final all = [...?symbols?.defs.where(isAttributable)];
    // Outer before inner (start ascending, end descending), whatever order the
    // analyzer listed them in.
    final order = [for (var i = 0; i < all.length; i++) i]
      ..sort((x, y) {
        final a = all[x].span, b = all[y].span;
        if (a.start != b.start) return a.start.compareTo(b.start);
        if (a.end != b.end) return b.end.compareTo(a.end);
        return x.compareTo(y);
      });
    // Definitions nested inside a callable can never own a line and take no
    // part in pairing (§1.1): drop them. In this order, a definition lies
    // inside an earlier callable iff it ends no later than the furthest
    // reaching callable seen so far.
    final keep = List<bool>.filled(all.length, false);
    var callableEnd = 0;
    for (final i in order) {
      if (all[i].span.end <= callableEnd) continue;
      keep[i] = true;
      if (all[i].kind.isCallable) callableEnd = all[i].span.end;
    }
    final newIndex = List<int>.filled(all.length, -1);
    final defs = <SymbolDef>[];
    for (var i = 0; i < all.length; i++) {
      if (keep[i]) {
        newIndex[i] = defs.length;
        defs.add(all[i]);
      }
    }

    final seen = <PairingKey, int>{};
    final ordinals = [
      for (final d in defs)
        seen.update(pairingKeyOf(d), (n) => n + 1, ifAbsent: () => 0),
    ];
    var maxLine = 0;
    for (final d in defs) {
      if (d.span.end > maxLine) maxLine = d.span.end;
    }
    final callable = List<int>.filled(maxLine + 1, -1);
    final container = List<int>.filled(maxLine + 1, -1);
    // Painted outer before inner, so the last container to claim a line is
    // the innermost one.
    for (final o in order) {
      final i = newIndex[o];
      if (i < 0) continue;
      final d = defs[i];
      for (var l = d.span.start; l <= d.span.end; l++) {
        if (d.kind.isCallable) {
          if (callable[l] < 0) callable[l] = i;
        } else {
          container[l] = i;
        }
      }
    }
    return _SideIndex._(defs, ordinals, callable, container);
  }

  _SideIndex._(this.defs, this.ordinals, this._callable, this._container);

  final List<SymbolDef> defs;
  final List<int> ordinals;
  final List<int> _callable;
  final List<int> _container;

  /// Index into [defs] of the owner of [line], or -1 for file scope.
  int owner(int line) {
    if (line < 0 || line >= _callable.length) return -1;
    final c = _callable[line];
    return c >= 0 ? c : _container[line];
  }
}
