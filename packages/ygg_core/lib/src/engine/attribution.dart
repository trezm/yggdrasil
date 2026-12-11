/// Attribution of changed lines to blocks (design §1.1).
library;

import '../model/change_graph.dart';
import '../model/diff.dart';
import '../model/symbols.dart';
import 'hunks.dart';
import 'test_code.dart';

/// The block id owning a changed line at [line] on [side], or null when the
/// definition that owns that line has no block (it is unchanged).
typedef BlockOwner = String? Function(DiffSide side, int line);

/// Whether [line] on [side] lies inside a callable definition that owns
/// lines (an outermost callable).
typedef CallableTest = bool Function(DiffSide side, int line);

/// The blocks of one file and the line → block mapping they came from.
final class FileAttribution {
  FileAttribution._(
    this.change,
    this.blocks,
    this.ownerOf,
    this.inCallable, {
    this.testCaseIds = const {},
    this.privateIds = const {},
  });

  final FileChange change;

  /// The file's blocks, in block order.
  final List<ChangeBlock> blocks;

  /// Owner of a line. For a whole-file attribution every line belongs to the
  /// single [BlockKind.file] block.
  final BlockOwner ownerOf;

  /// Whether a line is inside a callable definition. Always false for a
  /// whole-file attribution.
  final CallableTest inCallable;

  /// Ids of the blocks of test suites, cases and hooks that a call defines
  /// ([SymbolDef.isTestCase]): never call targets.
  final Set<String> testCaseIds;

  /// Ids of the blocks of definitions that cannot be reached from another
  /// file ([SymbolDef.isPrivate]).
  final Set<String> privateIds;

  /// Whether the file is a single [BlockKind.file] block.
  bool get isWholeFile =>
      blocks.length == 1 && blocks.single.kind == BlockKind.file;
}

/// The pairing key of a definition: `(kind class, qualifiedName,
/// qualifier)`, where the kind class is `callable` for every callable kind
/// and the symbol kind's name otherwise.
typedef PairingKey = (
  String kindClass,
  String qualifiedName,
  String? qualifier,
);

PairingKey pairingKeyOf(SymbolDef def) => (
  def.kind.isCallable ? 'callable' : def.kind.name,
  def.qualifiedName,
  def.qualifier,
);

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
    isTest: isTestPath(change.path),
  );
  return FileAttribution._(
    change,
    [block],
    (_, _) => block.id,
    (_, _) => false,
  );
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
/// Owners, in order of precedence: the outermost callable, the innermost
/// container, the top-level declaration (a constant, variable, type alias,
/// ... outside every callable and container; it becomes a
/// [BlockKind.container] block), file scope.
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

  final (baseToHead, headToBase) = _pair(base.defs, head.defs, change.hunks);

  final headBlank = _blankOwners(change.hunks, DiffSide.head, head);
  final baseBlank = _blankOwners(change.hunks, DiffSide.base, base);
  int headOwner(int line) => headBlank[line] ?? head.owner(line);
  int baseOwner(int line) => baseBlank[line] ?? base.owner(line);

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
          final h = headOwner(line.headLine!);
          if (h < 0) {
            scopeAdd++;
          } else {
            headAdd[h]++;
          }
        case DiffLineKind.removed:
          final b = baseOwner(line.baseLine!);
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
  final isTest = isTestPath(path);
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
    isTest: isTest || isTestScope([...def.scope, if (_isModule(def)) def.name]),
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

  final testCaseIds = <String>{};
  final privateIds = <String>{};
  // A modified definition takes the flags of its head side.
  void flag(String id, SymbolDef def) {
    if (def.isTestCase) testCaseIds.add(id);
    if (def.isPrivate) privateIds.add(id);
  }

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
      flag(id, def);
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
      flag(id, def);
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
        isTest: isTest,
      ),
    );
  }

  String? ownerOf(DiffSide side, int line) {
    if (side == DiffSide.head) {
      final h = headOwner(line);
      return h < 0 ? scopeId : headIds[h];
    }
    final b = baseOwner(line);
    if (b < 0) return scopeId;
    final h = baseToHead[b];
    return h >= 0 ? headIds[h] : removedIds[b];
  }

  return FileAttribution._(
    change,
    blocks,
    ownerOf,
    (side, line) => (side == DiffSide.head ? head : base).inCallable(line),
    testCaseIds: testCaseIds,
    privateIds: privateIds,
  );
}

/// Owners (indices into [index]'s definitions, -1 for file scope) of the
/// blank changed lines of [side] outside every callable that take the owner
/// of a neighbour: within a run of consecutive changed lines of [side], the
/// next non-blank line of the run, else the previous one. Otherwise a
/// separator line next to an added method would be a change of its class.
/// Blank lines of an all-blank run keep their own owner and are not listed.
Map<int, int> _blankOwners(List<Hunk> hunks, DiffSide side, _SideIndex index) {
  final kind = side == DiffSide.head
      ? DiffLineKind.added
      : DiffLineKind.removed;
  final owners = <int, int>{};
  // The current run: its (line, blank) entries, by line.
  final run = <(int, bool)>[];
  void flush() {
    int? next;
    for (var k = run.length - 1; k >= 0; k--) {
      final (line, blank) = run[k];
      if (!blank) {
        next = index.owner(line);
      } else if (next != null && !index.inCallable(line)) {
        owners[line] = next;
      }
    }
    int? previous;
    for (final (line, blank) in run) {
      if (!blank) {
        previous = index.owner(line);
      } else if (previous != null &&
          !owners.containsKey(line) &&
          !index.inCallable(line)) {
        owners[line] = previous;
      }
    }
    run.clear();
  }

  for (final hunk in hunks) {
    for (final line in hunk.lines) {
      if (line.kind != kind) continue;
      final number = (side == DiffSide.head ? line.headLine : line.baseLine)!;
      if (run.isNotEmpty && run.last.$1 + 1 != number) flush();
      run.add((number, line.text.trim().isEmpty));
    }
  }
  flush();
  return owners;
}

bool _isModule(SymbolDef def) => def.kind == SymbolKind.module;

/// Pairs base and head definitions with equal [PairingKey]s (§1.1). A key
/// with one definition on each side pairs them; otherwise pairs are taken by
/// the number of unchanged lines they share, most first, and the rest in
/// order of appearance. Returns the head index of each base definition and
/// the base index of each head definition (-1: unpaired).
(List<int>, List<int>) _pair(
  List<SymbolDef> base,
  List<SymbolDef> head,
  List<Hunk> hunks,
) {
  final baseToHead = List<int>.filled(base.length, -1);
  final headToBase = List<int>.filled(head.length, -1);
  final groups = <PairingKey, (List<int>, List<int>)>{};
  for (var i = 0; i < base.length; i++) {
    (groups[pairingKeyOf(base[i])] ??= ([], [])).$1.add(i);
  }
  for (var i = 0; i < head.length; i++) {
    (groups[pairingKeyOf(head[i])] ??= ([], [])).$2.add(i);
  }
  LineAlignment? alignment;
  void link(int b, int h) {
    baseToHead[b] = h;
    headToBase[h] = b;
  }

  for (final (bs, hs) in groups.values) {
    if (bs.isEmpty || hs.isEmpty) continue;
    if (bs.length == 1 && hs.length == 1) {
      link(bs.single, hs.single);
      continue;
    }
    alignment ??= LineAlignment(hunks);
    final candidates = <(int shared, int b, int h)>[];
    for (final b in bs) {
      final span = base[b].span;
      final mapped = <int>[
        for (var l = span.start; l <= span.end; l++) ?alignment.headOf(l),
      ];
      for (final h in hs) {
        final shared = _countWithin(mapped, head[h].span);
        if (shared > 0) candidates.add((shared, b, h));
      }
    }
    candidates.sort((x, y) {
      if (x.$1 != y.$1) return y.$1.compareTo(x.$1);
      if (x.$2 != y.$2) return x.$2.compareTo(y.$2);
      return x.$3.compareTo(y.$3);
    });
    for (final (_, b, h) in candidates) {
      if (baseToHead[b] < 0 && headToBase[h] < 0) link(b, h);
    }
    final restBase = bs.where((b) => baseToHead[b] < 0).toList();
    final restHead = hs.where((h) => headToBase[h] < 0).toList();
    for (var k = 0; k < restBase.length && k < restHead.length; k++) {
      link(restBase[k], restHead[k]);
    }
  }
  return (baseToHead, headToBase);
}

/// How many of the ascending [lines] lie in [span].
int _countWithin(List<int> lines, LineSpan span) {
  int lowerBound(int value) {
    var lo = 0, hi = lines.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid] < value) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  return lowerBound(span.end + 1) - lowerBound(span.start);
}

/// The definitions of one side that can own lines, and a per-line owner
/// table.
final class _SideIndex {
  factory _SideIndex(FileSymbols? symbols) {
    final all = [...?symbols?.defs];
    // Outer before inner (start ascending, end descending), whatever order the
    // analyzer listed them in.
    final order = [for (var i = 0; i < all.length; i++) i]
      ..sort((x, y) {
        final a = all[x].span, b = all[y].span;
        if (a.start != b.start) return a.start.compareTo(b.start);
        if (a.end != b.end) return b.end.compareTo(a.end);
        return x.compareTo(y);
      });
    // Keep callables and containers that are not inside a callable (§1.1:
    // nested definitions own nothing and take no part in pairing), and other
    // declarations only at top level. In this order, a definition lies inside
    // an earlier one iff it ends no later than the furthest reaching one seen
    // so far.
    final keep = List<bool>.filled(all.length, false);
    var callableEnd = 0, containerEnd = 0;
    for (final i in order) {
      final d = all[i];
      if (d.span.end <= callableEnd) continue;
      if (d.kind.isCallable) {
        callableEnd = d.span.end;
      } else if (d.kind.isContainer) {
        if (d.span.end > containerEnd) containerEnd = d.span.end;
      } else if (d.span.end <= containerEnd) {
        continue;
      }
      keep[i] = true;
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
    final declaration = List<int>.filled(maxLine + 1, -1);
    // Painted outer before inner, so the last container to claim a line is
    // the innermost one.
    for (final o in order) {
      final i = newIndex[o];
      if (i < 0) continue;
      final d = defs[i];
      final table = d.kind.isCallable
          ? callable
          : d.kind.isContainer
          ? container
          : declaration;
      for (var l = d.span.start; l <= d.span.end; l++) {
        if (!d.kind.isCallable || table[l] < 0) table[l] = i;
      }
    }
    return _SideIndex._(defs, ordinals, callable, container, declaration);
  }

  _SideIndex._(
    this.defs,
    this.ordinals,
    this._callable,
    this._container,
    this._declaration,
  );

  final List<SymbolDef> defs;
  final List<int> ordinals;
  final List<int> _callable;
  final List<int> _container;
  final List<int> _declaration;

  /// Index into [defs] of the owner of [line], or -1 for file scope.
  int owner(int line) {
    if (line < 0 || line >= _callable.length) return -1;
    if (_callable[line] >= 0) return _callable[line];
    if (_container[line] >= 0) return _container[line];
    return _declaration[line];
  }

  bool inCallable(int line) =>
      line >= 0 && line < _callable.length && _callable[line] >= 0;
}
