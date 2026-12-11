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

/// Capture names a `symbols.scm` query may use.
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

  // Ancestors of each definition, outermost first, by extent containment.
  final ancestors = <List<_Def>>[];
  final stack = <_Def>[];
  for (final def in defs) {
    while (stack.isNotEmpty &&
        !(stack.last.start <= def.start && def.end <= stack.last.end)) {
      stack.removeLast();
    }
    ancestors.add(List.of(stack));
    stack.add(def);
  }

  for (final def in defs) {
    def.startRow = source.rowOfByte(def.start);
    def.endRow = source.rowOfByte(def.end > def.start ? def.end - 1 : def.start);
  }

  final result = <SymbolDef>[];
  for (var i = 0; i < defs.length; i++) {
    final def = defs[i];
    final chain = ancestors[i];
    final containers = [
      for (final a in chain)
        if (a.kind!.isContainer) a,
    ];
    final parent = chain.isEmpty ? null : chain.last;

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
      for (final c in containers) c.nameText(source),
      if (def.scope case final s?) typeName(source.slice(s.startByte, s.endByte)),
    ];
    final qualifier =
        def.qualifierText(source) ??
        (containers.isEmpty ? null : containers.last.qualifierText(source));

    // Leading lines never reach above the enclosing definition's own start.
    final floor = parent == null ? 0 : parent.startRow + 1;
    var startRow = def.startRow;
    while (startRow > floor &&
        leading.isLeading(startRow - 1) &&
        !_insideOther(defs, chain, def, startRow - 1)) {
      startRow--;
    }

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
  // Leading lines can move a start above an earlier sibling's start only if
  // they overlap it, which _insideOther prevents, so the order is kept; the
  // stable sort settles equal starts of nested definitions (outer first).
  final order = List<int>.generate(result.length, (i) => i);
  order.sort((a, b) {
    final byStart = result[a].span.start.compareTo(result[b].span.start);
    if (byStart != 0) return byStart;
    final byEnd = result[b].span.end.compareTo(result[a].span.end);
    return byEnd != 0 ? byEnd : a.compareTo(b);
  });
  return [for (final i in order) result[i]];
}

/// Whether [row] lies in the extent of a definition other than [def] and its
/// ancestors, i.e. belongs to someone else (e.g. the end of a preceding
/// function).
bool _insideOther(List<_Def> defs, List<_Def> ancestors, _Def def, int row) {
  for (final other in defs) {
    if (identical(other, def) || ancestors.any((a) => identical(a, other))) {
      continue;
    }
    if (other.startRow <= row && row <= other.endRow) return true;
  }
  return false;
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
}

final class _Role {
  const _Role(this.type, [this.kind]);

  factory _Role.of(String name) => switch (name) {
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
          (throw ArgumentError.value(name, 'capture', 'unknown definition kind')),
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
  _Call(this.name, this.pattern, List<Capture> receivers, {required this.viaPath})
    : receiverStart = receivers.isEmpty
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
    var nonBlank = false;
    for (var b = start; b < end; b++) {
      final c = bytes[b];
      if (c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A || c == 0x0C) {
        continue;
      }
      nonBlank = true;
      if (!nodes.any((n) => n.$1 <= b && b < n.$2)) return false;
    }
    return nonBlank;
  }
}
