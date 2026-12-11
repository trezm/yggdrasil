/// Turns the captures of a `symbols.scm` query into `FileSymbols`.
///
/// The capture convention (README.md, "Capture convention") is the same for
/// every language, so nothing here depends on the language beyond its
/// [LanguageSpec].
library;

import 'package:ygg_core/model.dart';

import 'languages.dart';
import 'query.dart';
import 'source_text.dart';

/// Whether a `symbols.scm` query may use the capture [name]: one of
/// [symbolCaptureNames], or a helper named `_…` that only predicates read.
bool isSymbolCapture(String name) =>
    name.startsWith('_') || symbolCaptureNames.contains(name);

/// Capture names with a meaning in a `symbols.scm` query.
final symbolCaptureNames = {
  'leading',
  'definition.name',
  'definition.name.type',
  'definition.scope',
  'definition.qualifier',
  'definition.extent',
  'call.name',
  'call.receiver',
  'call.receiver.path',
  for (final kind in definitionKinds.keys) 'definition.$kind',
};

/// `@definition.<kind>` suffixes and the kinds they map to.
const definitionKinds = {
  'function': SymbolKind.function,
  'method': SymbolKind.method,
  'constructor': SymbolKind.constructor,
  'type': SymbolKind.type,
  'interface': SymbolKind.interface,
  'impl': SymbolKind.impl,
  'module': SymbolKind.module,
  'constant': SymbolKind.constant,
  'variable': SymbolKind.variable,
  'field': SymbolKind.field,
  'type_alias': SymbolKind.typeAlias,
  'macro': SymbolKind.macro,
};

/// Extracts definitions and calls from the matches of a symbols query.
FileSymbols extractSymbols({
  required LanguageSpec language,
  required SourceText source,
  required QueryResult result,
  required List<String> captureNames,
}) {
  final roles = [for (final name in captureNames) _Role.of(name)];
  final defs = <int, _Def>{};
  final calls = <int, _Call>{};
  final leading = <(int, int)>[];

  for (final match in result.matches) {
    Capture? name;
    var nameIsType = false;
    Capture? kindNode;
    SymbolKind? kind;
    Capture? scope;
    Capture? qualifier;
    Capture? callName;
    final extents = <Capture>[];
    final receivers = <Capture>[];
    var viaPath = false;
    for (final capture in match.captures) {
      final role = roles[capture.id];
      switch (role.type) {
        case _RoleType.leading:
          leading.add((capture.startByte, capture.endByte));
        case _RoleType.kind:
          kindNode = capture;
          kind = role.kind;
        case _RoleType.name:
          name = capture;
        case _RoleType.typeName:
          name = capture;
          nameIsType = true;
        case _RoleType.scope:
          scope = capture;
        case _RoleType.qualifier:
          qualifier = capture;
        case _RoleType.extent:
          extents.add(capture);
        case _RoleType.callName:
          callName = capture;
        case _RoleType.receiver:
          receivers.add(capture);
        case _RoleType.pathReceiver:
          receivers.add(capture);
          viaPath = true;
        case _RoleType.helper:
      }
    }

    if (name != null) {
      final def = defs.putIfAbsent(
        name.startByte,
        () => _Def(name!, isType: nameIsType),
      );
      for (final node in [?kindNode, ...extents]) {
        def.widen(node.startByte, node.endByte);
      }
      if (kind != null && match.pattern >= def.kindPattern) {
        def.kind = kind;
        def.kindPattern = match.pattern;
      }
      def.scope ??= scope;
      def.qualifier ??= qualifier;
    }

    if (callName != null) {
      final call = _Call(callName, match.pattern, receivers, viaPath: viaPath);
      final existing = calls[callName.startByte];
      if (existing == null || call.preferredOver(existing)) {
        calls[callName.startByte] = call;
      }
    }
  }

  final symbols = _resolveDefinitions(
    language,
    source,
    defs.values.where((d) => d.kind != null).toList(),
    _LeadingRows(source, leading),
  );
  final callRefs = calls.values.toList()
    ..sort((a, b) => a.name.startByte.compareTo(b.name.startByte));

  return FileSymbols(
    language: language.id,
    defs: symbols,
    calls: [for (final call in callRefs) call.toCallRef(source)],
    hasErrors: result.incomplete,
  );
}

List<SymbolDef> _resolveDefinitions(
  LanguageSpec language,
  SourceText source,
  List<_Def> defs,
  _LeadingRows leading,
) {
  defs.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    final byEnd = b.end.compareTo(a.end);
    return byEnd != 0 ? byEnd : a.name.startByte.compareTo(b.name.startByte);
  });

  // Parent of each definition by extent containment, and the containers
  // enclosing it, outermost first. A container list is shared with the
  // parent's unless the parent itself is a container, so building them is
  // linear in the size of the scopes produced.
  final parents = List<int>.filled(defs.length, -1);
  final containers = List<List<_Def>>.filled(defs.length, const []);
  final stack = <int>[];
  for (var i = 0; i < defs.length; i++) {
    final def = defs[i];
    while (stack.isNotEmpty &&
        !(defs[stack.last].start <= def.start &&
            def.end <= defs[stack.last].end)) {
      stack.removeLast();
    }
    if (stack.isNotEmpty) {
      final parent = stack.last;
      parents[i] = parent;
      containers[i] = defs[parent].kind!.isContainer
          ? [...containers[parent], defs[parent]]
          : containers[parent];
    }
    stack.add(i);
  }

  // How many definitions cover each row (a difference array, then summed).
  final cover = List<int>.filled(source.lineCount + 1, 0);
  for (final def in defs) {
    def.startRow = source.rowOfByte(def.start);
    def.endRow = source.rowOfByte(
      def.end > def.start ? def.end - 1 : def.start,
    );
    cover[def.startRow]++;
    cover[def.endRow + 1]--;
  }
  for (var row = 1; row < cover.length; row++) {
    cover[row] += cover[row - 1];
  }
  final depths = List<int>.filled(defs.length, 0);
  for (var i = 0; i < defs.length; i++) {
    if (parents[i] >= 0) depths[i] = depths[parents[i]] + 1;
  }
  // Definitions that start on the same row under the same parent walk the
  // same leading rows; walk them once.
  final leadingStarts = <(int, int), int>{};
  final startRows = List<int>.filled(defs.length, 0);

  final result = <SymbolDef>[];
  for (var i = 0; i < defs.length; i++) {
    final def = defs[i];
    final parent = parents[i] < 0 ? null : defs[parents[i]];
    final scopeContainers = containers[i];

    var kind = def.kind!;
    if (kind == SymbolKind.function &&
        parent != null &&
        const {
          SymbolKind.type,
          SymbolKind.interface,
          SymbolKind.impl,
        }.contains(parent.kind)) {
      kind = SymbolKind.method;
    }

    final scope = [
      for (final c in scopeContainers) c.nameText(source),
      if (def.scope case final s?)
        typeName(source.slice(s.startByte, s.endByte)),
    ];
    final qualifier =
        def.qualifierText(source) ??
        (scopeContainers.isEmpty
            ? null
            : scopeContainers.last.qualifierText(source));

    // Leading lines never reach above the enclosing definition's own start.
    // Every candidate row lies below the parent's first row and above the
    // definition's own, so all ancestors cover it and nothing nested in the
    // definition does: the row belongs to someone else exactly when more
    // definitions than the ancestors cover it.
    // A definition with the same start as its parent (one link of a chained
    // assignment, say) shares the parent's leading lines.
    final startRow = startRows[i] = parent != null && parent.start == def.start
        ? startRows[parents[i]]
        : leadingStarts[(def.startRow, parents[i])] ??= () {
            final floor = parent == null ? 0 : parent.startRow + 1;
            var row = def.startRow;
            while (row > floor &&
                leading.isLeading(row - 1) &&
                cover[row - 1] == depths[i]) {
              row--;
            }
            return row;
          }();

    final name = def.nameText(source);
    result.add(
      SymbolDef(
        name: name,
        kind: kind,
        span: LineSpan(startRow + 1, def.endRow + 1),
        nameLine: def.name.startRow + 1,
        scope: scope,
        qualifier: qualifier,
        qualifiedName: [...scope, name].join(language.scopeSeparator),
      ),
    );
  }
  // Leading lines moved some starts: re-sort by span, outer before inner,
  // keeping the extent order on ties.
  final order = List<int>.generate(result.length, (i) => i);
  order.sort((a, b) {
    final byStart = result[a].span.start.compareTo(result[b].span.start);
    if (byStart != 0) return byStart;
    final byEnd = result[b].span.end.compareTo(result[a].span.end);
    return byEnd != 0 ? byEnd : a.compareTo(b);
  });
  return [for (final i in order) result[i]];
}

/// The simple name of a type expression: generics, references, pointers and
/// paths dropped, e.g. `&'a mut fmt::Foo<T>` → `Foo`, `*Server[T]` →
/// `Server`. Falls back to the text without whitespace.
String typeName(String text) {
  final stripped = StringBuffer();
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '<' || c == '[') {
      depth++;
    } else if ((c == '>' && (i == 0 || text[i - 1] != '-')) || c == ']') {
      if (depth > 0) depth--;
    } else if (depth == 0) {
      stripped.write(c);
    }
  }
  final identifiers = _identifier.allMatches(stripped.toString());
  return identifiers.isEmpty
      ? text.replaceAll(_whitespace, '')
      : identifiers.last.group(0)!;
}

final _identifier = RegExp(r'[\p{L}_$][\p{L}\p{N}_$]*', unicode: true);
final _whitespace = RegExp(r'\s+');

enum _RoleType {
  leading,
  kind,
  name,
  typeName,
  scope,
  qualifier,
  extent,
  callName,
  receiver,
  pathReceiver,
  helper,
}

final class _Role {
  const _Role(this.type, [this.kind]);

  factory _Role.of(String name) => switch (name) {
    _ when name.startsWith('_') => const _Role(_RoleType.helper),
    'leading' => const _Role(_RoleType.leading),
    'definition.name' => const _Role(_RoleType.name),
    'definition.name.type' => const _Role(_RoleType.typeName),
    'definition.scope' => const _Role(_RoleType.scope),
    'definition.qualifier' => const _Role(_RoleType.qualifier),
    'definition.extent' => const _Role(_RoleType.extent),
    'call.name' => const _Role(_RoleType.callName),
    'call.receiver' => const _Role(_RoleType.receiver),
    'call.receiver.path' => const _Role(_RoleType.pathReceiver),
    _ when name.startsWith('definition.') => _Role(
      _RoleType.kind,
      definitionKinds[name.substring('definition.'.length)] ??
          (throw ArgumentError.value(
            name,
            'capture',
            'unknown definition kind',
          )),
    ),
    _ => throw ArgumentError.value(name, 'capture', 'unknown symbols capture'),
  };

  final _RoleType type;
  final SymbolKind? kind;
}

final class _Def {
  _Def(this.name, {required this.isType})
    : start = name.startByte,
      end = name.endByte;

  final Capture name;
  final bool isType;
  int start;
  int end;
  SymbolKind? kind;
  int kindPattern = -1;
  Capture? scope;
  Capture? qualifier;
  int startRow = 0;
  int endRow = 0;

  void widen(int from, int to) {
    if (from < start) start = from;
    if (to > end) end = to;
  }

  String nameText(SourceText source) {
    final text = source.slice(name.startByte, name.endByte);
    if (isType) return typeName(text);
    if (text.length >= 2) {
      final quote = text[0];
      if ((quote == '"' || quote == "'" || quote == '`') &&
          text.endsWith(quote)) {
        return text.substring(1, text.length - 1);
      }
    }
    return text;
  }

  String? qualifierText(SourceText source) => qualifier == null
      ? null
      : typeName(source.slice(qualifier!.startByte, qualifier!.endByte));
}

final class _Call {
  _Call(
    this.name,
    this.pattern,
    List<Capture> receivers, {
    required this.viaPath,
  }) : receiverStart = receivers.isEmpty
           ? null
           : receivers.map((c) => c.startByte).reduce((a, b) => a < b ? a : b),
       receiverEnd = receivers.isEmpty
           ? null
           : receivers.map((c) => c.endByte).reduce((a, b) => a > b ? a : b);

  final Capture name;
  final int pattern;
  final bool viaPath;
  final int? receiverStart;
  final int? receiverEnd;

  /// Several matches can capture the same callee (e.g. receiver chains of
  /// different lengths): the widest receiver wins, then the later pattern.
  bool preferredOver(_Call other) {
    final a = receiverStart;
    final b = other.receiverStart;
    if (a != b) {
      if (a == null) return false;
      if (b == null) return true;
      return a < b;
    }
    final endA = receiverEnd ?? 0;
    final endB = other.receiverEnd ?? 0;
    if (endA != endB) return endA > endB;
    return pattern > other.pattern;
  }

  CallRef toCallRef(SourceText source) {
    final row = name.startRow;
    final end = name.endRow == row
        ? source.column(row, name.endColumn)
        : source.lineLength(row);
    return CallRef(
      name: source.slice(name.startByte, name.endByte),
      receiver: receiverStart == null
          ? null
          : source
                .slice(receiverStart!, receiverEnd!)
                .replaceAll(_whitespace, ''),
      viaPath: viaPath,
      line: row + 1,
      column: source.column(row, name.startColumn),
      endColumn: end,
    );
  }
}

/// Rows that consist only of `@leading` nodes (comments, attributes,
/// annotations, decorators) and whitespace.
final class _LeadingRows {
  _LeadingRows(this.source, List<(int, int)> nodes) {
    for (final (start, end) in nodes) {
      final first = source.rowOfByte(start);
      final last = source.rowOfByte(end > start ? end - 1 : start);
      for (var row = first; row <= last; row++) {
        (_byRow[row] ??= []).add((start, end));
      }
    }
  }

  final SourceText source;
  final _byRow = <int, List<(int, int)>>{};
  final _memo = <int, bool>{};

  bool isLeading(int row) => _memo[row] ??= _compute(row);

  bool _compute(int row) {
    final nodes = _byRow[row];
    if (nodes == null) return false;
    final bytes = source.utf8;
    final start = source.lineStartByte(row);
    final end = row + 1 < source.lineCount
        ? source.lineStartByte(row + 1)
        : bytes.length;
    // Nodes sorted by start: one pass over the row, however many nodes it has.
    nodes.sort((a, b) => a.$1.compareTo(b.$1));
    var next = 0;
    var coveredTo = start;
    var nonBlank = false;
    for (var b = start; b < end; b++) {
      while (next < nodes.length && nodes[next].$1 <= b) {
        if (nodes[next].$2 > coveredTo) coveredTo = nodes[next].$2;
        next++;
      }
      final c = bytes[b];
      if (c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A || c == 0x0C) {
        continue;
      }
      nonBlank = true;
      if (b >= coveredTo) return false;
    }
    return nonBlank;
  }
}
