/// Turns the captures of a `symbols.scm` query into `FileSymbols`.
///
/// The capture convention (README.md, "Capture convention") is the same for
/// every language, so nothing here depends on the language beyond its
/// [LanguageSpec].
library;

import 'package:ygg_core/model.dart';

import 'imports.dart';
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
  'definition.supertype',
  'definition.test',
  'definition.overload',
  'definition.exported',
  'export.name',
  'module',
  'binding.name',
  'binding.type',
  'binding.type.factory',
  'type_parameter.name',
  'type_parameter.owner',
  'call.name',
  'call.receiver',
  'call.receiver.path',
  'call.arguments',
  'call.macro',
  'call.excluded',
  'import.name',
  'import.name.default',
  'import.source',
  'import.original',
  'import.wildcard',
  'import.tree',
  'package',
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
  final bindings = <int, _Binding>{};
  final typeParameters = _TypeParameters();
  final imports = ImportCollector(source, language.scopeSeparator);
  final excludedCalls = <int>{};
  String? package;
  var isModule = false;
  final exportedNames = <String>{};

  for (final match in result.matches) {
    Capture? name;
    var nameIsType = false;
    Capture? kindNode;
    SymbolKind? kind;
    Capture? scope;
    Capture? qualifier;
    Capture? callName;
    Capture? callArguments;
    final extents = <Capture>[];
    final receivers = <Capture>[];
    var viaPath = false;
    final supertypes = <Capture>[];
    final bindingNames = <Capture>[];
    int? typeStart;
    int? typeEnd;
    var bindingTypeIsFactory = false;
    final parameterNames = <Capture>[];
    int? ownerStart;
    int? ownerEnd;
    var isTest = false;
    var isOverload = false;
    var isExported = false;
    var isMacro = false;
    final import = ImportCaptures();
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
        case _RoleType.callArguments:
          callArguments = capture;
        case _RoleType.supertype:
          supertypes.add(capture);
        case _RoleType.bindingName:
          bindingNames.add(capture);
        case _RoleType.bindingType || _RoleType.bindingFactory:
          // Several nodes span from the first to the last (Dart's
          // `Foo<Bar> x` is a type identifier and sibling type arguments).
          if (typeStart == null || capture.startByte < typeStart) {
            typeStart = capture.startByte;
          }
          if (typeEnd == null || capture.endByte > typeEnd) {
            typeEnd = capture.endByte;
          }
          if (role.type == _RoleType.bindingFactory) {
            bindingTypeIsFactory = true;
          }
        case _RoleType.typeParameter:
          parameterNames.add(capture);
        case _RoleType.typeParameterOwner:
          // Several nodes span, like a Dart signature and its sibling body.
          if (ownerStart == null || capture.startByte < ownerStart) {
            ownerStart = capture.startByte;
          }
          if (ownerEnd == null || capture.endByte > ownerEnd) {
            ownerEnd = capture.endByte;
          }
        case _RoleType.test:
          isTest = true;
        case _RoleType.overload:
          isOverload = true;
        case _RoleType.exported:
          isExported = true;
        case _RoleType.exportName:
          exportedNames.add(source.slice(capture.startByte, capture.endByte));
        case _RoleType.module:
          isModule = true;
        case _RoleType.callMacro:
          isMacro = true;
        case _RoleType.callExcluded:
          excludedCalls.add(capture.startByte);
        case _RoleType.importName:
          import.name = capture;
        case _RoleType.importDefault:
          import.name = capture;
          import.defaultMember = true;
        case _RoleType.importSource:
          import.module = capture;
        case _RoleType.importOriginal:
          import.original = capture;
        case _RoleType.importWildcard:
          import.wildcard = capture;
        case _RoleType.importTree:
          import.tree.add(capture);
        case _RoleType.package:
          package ??= source.slice(capture.startByte, capture.endByte);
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
      if (isTest) def.isTest = true;
      if (isOverload) def.isOverload = true;
      if (isExported) def.isExported = true;
      for (final supertype in supertypes) {
        def.supertypes[supertype.startByte] = supertype;
      }
    }

    for (final bindingName in bindingNames) {
      final binding = bindings.putIfAbsent(
        bindingName.startByte,
        () => _Binding(bindingName),
      );
      // Types only bind when the match names one binding: a type next to a
      // pattern of several names belongs to none of them in particular.
      // Of several matches typing one name, the widest type wins (`Foo<Bar>`
      // over `Foo`).
      if (typeStart != null &&
          bindingNames.length == 1 &&
          (binding.typeStart == null ||
              (typeStart <= binding.typeStart! &&
                  typeEnd! >= binding.typeEnd!))) {
        binding.typeStart = typeStart;
        binding.typeEnd = typeEnd;
        binding.typeIsFactory = bindingTypeIsFactory;
      }
    }

    if (ownerStart != null) {
      for (final parameter in parameterNames) {
        typeParameters.add(
          source.slice(parameter.startByte, parameter.endByte),
          ownerStart,
          ownerEnd!,
        );
      }
    }

    final tokenCall = callName != null && callArguments != null
        ? _readTokenCall(source, callName, callArguments)
        : null;
    if (callName != null && (callArguments == null || tokenCall != null)) {
      final call = tokenCall == null
          ? _Call(
              callName,
              match.pattern,
              receivers,
              viaPath: viaPath,
              isMacro: isMacro,
            )
          : _Call.read(callName, match.pattern, tokenCall);
      final existing = calls[callName.startByte];
      if (existing == null || call.preferredOver(existing)) {
        calls[callName.startByte] = call;
      }
    }

    if (!import.isEmpty) imports.add(import);
  }

  final symbols = _resolveDefinitions(
    language,
    source,
    defs.values.where((d) => d.kind != null).toList(),
    _LeadingRows(source, leading),
    exportedNames: isModule ? exportedNames : null,
  );
  final callRefs =
      calls.values
          .where((c) => !excludedCalls.contains(c.name.startByte))
          .toList()
        ..sort((a, b) => a.name.startByte.compareTo(b.name.startByte));
  final bindingList = bindings.values.toList()
    ..sort((a, b) => a.name.startByte.compareTo(b.name.startByte));
  typeParameters.index();

  return FileSymbols(
    language: language.id,
    defs: symbols,
    calls: [for (final call in callRefs) call.toCallRef(source)],
    bindings: [
      for (final binding in bindingList)
        binding.toLocalBinding(source, typeParameters),
    ],
    imports: imports.build(),
    package: package,
    hasErrors: result.incomplete,
  );
}

/// A call read from unparsed tokens (Rust macro arguments): its receiver
/// range in bytes, whether an unread part precedes it (written `_`), and
/// whether the last separator is `::`.
typedef _TokenCall = ({int? start, int? end, bool unread, bool viaPath});

/// Reads a call among tokens: [arguments] must be a `(` group directly after
/// [name], and a name after the keyword `fn` is a definition, not a call.
/// The receiver extends leftwards over identifiers joined by `.` or `::`;
/// where the chain continues past something unreadable (`)`, `]`, `?`, a
/// literal), the unread part is `_`: `make(x).params.get(…)` → `_.params`.
_TokenCall? _readTokenCall(
  SourceText source,
  Capture name,
  Capture arguments,
) {
  final bytes = source.utf8;
  if (arguments.startByte >= bytes.length ||
      bytes[arguments.startByte] != 0x28) {
    return null;
  }
  for (var b = name.endByte; b < arguments.startByte; b++) {
    if (!_isSpaceByte(bytes[b])) return null;
  }

  // The separator before [end] (exclusive), as its start, or -1.
  int separatorBefore(int end) {
    var b = end - 1;
    while (b >= 0 && _isSpaceByte(bytes[b])) {
      b--;
    }
    if (b < 0) return -1;
    if (bytes[b] == 0x2E && (b == 0 || bytes[b - 1] != 0x2E)) return b;
    if (bytes[b] == 0x3A && b > 0 && bytes[b - 1] == 0x3A) return b - 1;
    return -1;
  }

  final first = separatorBefore(name.startByte);
  if (first < 0) {
    var b = name.startByte - 1;
    while (b >= 0 && _isSpaceByte(bytes[b])) {
      b--;
    }
    // `fn name(…)` defines `name`.
    if (b >= 1 &&
        bytes[b] == 0x6E &&
        bytes[b - 1] == 0x66 &&
        (b < 2 || !_isWordByte(bytes[b - 2]))) {
      return null;
    }
    return (start: null, end: null, unread: false, viaPath: false);
  }
  final viaPath = bytes[first] == 0x3A;
  var separator = first;
  while (true) {
    var b = separator - 1;
    while (b >= 0 && _isSpaceByte(bytes[b])) {
      b--;
    }
    var wordStart = b + 1;
    while (wordStart > 0 && _isWordByte(bytes[wordStart - 1])) {
      wordStart--;
    }
    final isIdentifier =
        wordStart <= b && !(bytes[wordStart] >= 0x30 && bytes[wordStart] <= 0x39);
    if (!isIdentifier) {
      // Something unreadable continues the chain: `_` stands for it.
      return (start: separator, end: first, unread: true, viaPath: viaPath);
    }
    final next = separatorBefore(wordStart);
    if (next < 0) {
      return (start: wordStart, end: first, unread: false, viaPath: viaPath);
    }
    separator = next;
  }
}

bool _isSpaceByte(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

bool _isWordByte(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c >= 0x80;

List<SymbolDef> _resolveDefinitions(
  LanguageSpec language,
  SourceText source,
  List<_Def> sorted,
  _LeadingRows leading, {
  required Set<String>? exportedNames,
}) {
  sorted.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    final byEnd = b.end.compareTo(a.end);
    return byEnd != 0 ? byEnd : a.name.startByte.compareTo(b.name.startByte);
  });
  for (final def in sorted) {
    def.startRow = source.rowOfByte(def.start);
    def.endRow = source.rowOfByte(
      def.end > def.start ? def.end - 1 : def.start,
    );
  }
  final defs = _absorbOverloads(source, sorted, leading);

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
    // In a module (`exportedNames` non-null), a top-level function, type or
    // variable that nothing exports cannot be reached from another file.
    final isPrivate =
        exportedNames != null &&
        parent == null &&
        !def.isTest &&
        !def.isExported &&
        _privateKinds.contains(kind) &&
        !exportedNames.contains(name);
    result.add(
      SymbolDef(
        name: name,
        kind: kind,
        span: LineSpan(startRow + 1, def.endRow + 1),
        nameLine: def.name.startRow + 1,
        scope: scope,
        qualifier: qualifier,
        supertypes: kind == SymbolKind.type || kind == SymbolKind.interface
            ? def.supertypeNames(source)
            : const [],
        isTestCase: def.isTest,
        isPrivate: isPrivate,
        qualifiedName: [
          ...scope,
          name,
        ].join(def.isTest ? testSeparator : language.scopeSeparator),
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

/// Kinds of top-level definitions that `isPrivate` applies to.
const _privateKinds = {
  SymbolKind.function,
  SymbolKind.type,
  SymbolKind.constant,
  SymbolKind.variable,
};

/// Removes the `@definition.overload` signatures that a same-named
/// definition directly below absorbs (TypeScript overloads above their
/// implementation), widening that definition up to the first signature.
/// Only blank and leading lines may separate them. A run of signatures
/// without an implementation stays as it is.
List<_Def> _absorbOverloads(
  SourceText source,
  List<_Def> defs,
  _LeadingRows leading,
) {
  if (!defs.any((d) => d.isOverload)) return defs;
  // Index of the implementation each definition is absorbed into, or -1.
  final target = List<int>.filled(defs.length, -1);
  for (var i = defs.length - 2; i >= 0; i--) {
    final def = defs[i];
    final next = defs[i + 1];
    if (!def.isOverload || next.start < def.end) continue;
    final implementation = next.isOverload ? target[i + 1] : i + 1;
    if (implementation < 0 ||
        def.nameText(source) != next.nameText(source) ||
        !leading.onlyBlankOrLeading(def.endRow + 1, next.startRow)) {
      continue;
    }
    target[i] = implementation;
  }
  final kept = <_Def>[];
  for (var i = 0; i < defs.length; i++) {
    final implementation = target[i];
    if (implementation < 0) {
      kept.add(defs[i]);
      continue;
    }
    // Signatures come first: the earliest one sets the start.
    final absorbing = defs[implementation];
    if (defs[i].start < absorbing.start) {
      absorbing.start = defs[i].start;
      absorbing.startRow = defs[i].startRow;
    }
  }
  return kept;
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
final _escape = RegExp(r'\\(.)');

/// The separator of the levels in a test definition's qualified name.
const testSeparator = ' › ';

/// A receiver's source text with whitespace removed, except one space after
/// `new` and `await`, so that `new Foo(a)` does not read as a call of
/// `newFoo`.
String receiverText(String text) => text.replaceAllMapped(
  _receiverSpace,
  (m) => m.group(1) == null ? '' : '${m.group(1)} ',
);

final _receiverSpace = RegExp(
  r'(\b(?:new|await)(?=\s+[\p{L}_$(]))?\s+',
  unicode: true,
);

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
  callArguments,
  supertype,
  bindingName,
  bindingType,
  bindingFactory,
  typeParameter,
  typeParameterOwner,
  test,
  overload,
  exported,
  exportName,
  module,
  callMacro,
  callExcluded,
  importName,
  importDefault,
  importSource,
  importOriginal,
  importWildcard,
  importTree,
  package,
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
    'call.arguments' => const _Role(_RoleType.callArguments),
    'definition.supertype' => const _Role(_RoleType.supertype),
    'binding.name' => const _Role(_RoleType.bindingName),
    'binding.type' => const _Role(_RoleType.bindingType),
    'binding.type.factory' => const _Role(_RoleType.bindingFactory),
    'type_parameter.name' => const _Role(_RoleType.typeParameter),
    'type_parameter.owner' => const _Role(_RoleType.typeParameterOwner),
    'definition.test' => const _Role(_RoleType.test),
    'definition.overload' => const _Role(_RoleType.overload),
    'definition.exported' => const _Role(_RoleType.exported),
    'export.name' => const _Role(_RoleType.exportName),
    'module' => const _Role(_RoleType.module),
    'call.macro' => const _Role(_RoleType.callMacro),
    'call.excluded' => const _Role(_RoleType.callExcluded),
    'import.name' => const _Role(_RoleType.importName),
    'import.name.default' => const _Role(_RoleType.importDefault),
    'import.source' => const _Role(_RoleType.importSource),
    'import.original' => const _Role(_RoleType.importOriginal),
    'import.wildcard' => const _Role(_RoleType.importWildcard),
    'import.tree' => const _Role(_RoleType.importTree),
    'package' => const _Role(_RoleType.package),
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

  /// A test suite, case or hook: its qualified name joins the levels with
  /// [testSeparator].
  bool isTest = false;

  /// A signature that a directly following same-named implementation absorbs.
  bool isOverload = false;

  /// Exported by its own declaration (`export function f`).
  bool isExported = false;

  /// `@definition.supertype` nodes by start byte.
  final supertypes = <int, Capture>{};

  List<String> supertypeNames(SourceText source) {
    final starts = supertypes.keys.toList()..sort();
    final names = <String>[];
    for (final start in starts) {
      final node = supertypes[start]!;
      final name = typeName(source.slice(node.startByte, node.endByte));
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    return names;
  }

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
        // A string used as a name (`it('can\'t fail')`): unescaped.
        return text
            .substring(1, text.length - 1)
            .replaceAllMapped(_escape, (m) => m.group(1)!);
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
    required this.isMacro,
  }) : receiverStart = receivers.isEmpty
           ? null
           : receivers.map((c) => c.startByte).reduce((a, b) => a < b ? a : b),
       receiverEnd = receivers.isEmpty
           ? null
           : receivers.map((c) => c.endByte).reduce((a, b) => a > b ? a : b);

  _Call.read(this.name, this.pattern, _TokenCall call)
    : viaPath = call.viaPath,
      isMacro = false,
      receiverStart = call.start,
      receiverEnd = call.end,
      unread = call.unread;

  final Capture name;
  final int pattern;
  final bool viaPath;
  final bool isMacro;
  final int? receiverStart;
  final int? receiverEnd;

  /// An unread part precedes the receiver range (it then starts with its
  /// separator): written `_`.
  bool unread = false;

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
          : '${unread ? '_' : ''}'
                '${receiverText(source.slice(receiverStart!, receiverEnd!))}',
      viaPath: viaPath,
      isMacro: isMacro,
      line: row + 1,
      column: source.column(row, name.startColumn),
      endColumn: end,
    );
  }
}

final class _Binding {
  _Binding(this.name);

  final Capture name;
  int? typeStart;
  int? typeEnd;
  bool typeIsFactory = false;

  LocalBinding toLocalBinding(SourceText source, _TypeParameters parameters) {
    var types = const <String>[];
    if (typeStart case final start?) {
      final text = source.slice(start, typeEnd!);
      if (typeIsFactory) {
        // `pkg.NewFoo` → `pkg.Foo`.
        final names = simpleTypeNames(text);
        final name = names.isEmpty ? '' : names.first;
        final simple = unqualified(name);
        types =
            simple.startsWith(_factoryPrefix) &&
                simple.length > _factoryPrefix.length
            ? [
                name.substring(0, name.length - simple.length) +
                    simple.substring(_factoryPrefix.length),
              ]
            : const [];
      } else {
        types = simpleTypeNames(text);
      }
      // Type parameters say nothing about the concrete type: one in the
      // outermost position empties the list, others are dropped.
      // Only an unqualified name can be a type parameter.
      bool isParameter(String t) =>
          !t.contains('.') && parameters.covers(t, name.startByte);
      if (types.isNotEmpty && isParameter(types.first)) {
        types = const [];
      } else {
        types = [
          for (final t in types)
            if (!isParameter(t)) t,
        ];
      }
    }
    return LocalBinding(
      name: source.slice(name.startByte, name.endByte),
      line: name.startRow + 1,
      types: types,
    );
  }
}

/// The prefix a `@binding.type.factory` callee drops (`NewServer` → `Server`).
const _factoryPrefix = 'New';

/// Type parameters (`<T>`, `[T any]`) with the extent of the definition that
/// declares them, answering "is `T` a type parameter at this position?".
final class _TypeParameters {
  final _byName = <String, List<(int, int)>>{};
  final _parents = <String, List<int>>{};

  void add(String name, int start, int end) =>
      (_byName[name] ??= []).add((start, end));

  /// Sorts the owners of each name and links each to the nearest owner that
  /// encloses it (owners are syntax nodes: they nest or are disjoint).
  void index() {
    for (final MapEntry(key: name, value: owners) in _byName.entries) {
      owners.sort((a, b) {
        final byStart = a.$1.compareTo(b.$1);
        return byStart != 0 ? byStart : b.$2.compareTo(a.$2);
      });
      final parents = List<int>.filled(owners.length, -1);
      final stack = <int>[];
      for (var i = 0; i < owners.length; i++) {
        while (stack.isNotEmpty && owners[stack.last].$2 <= owners[i].$1) {
          stack.removeLast();
        }
        if (stack.isNotEmpty) parents[i] = stack.last;
        stack.add(i);
      }
      _parents[name] = parents;
    }
  }

  bool covers(String name, int position) {
    final owners = _byName[name];
    if (owners == null) return false;
    // The last owner starting at or before [position], then outwards.
    var low = 0;
    var high = owners.length - 1;
    var candidate = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (owners[mid].$1 <= position) {
        candidate = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    final parents = _parents[name]!;
    while (candidate >= 0) {
      if (position < owners[candidate].$2) return true;
      candidate = parents[candidate];
    }
    return false;
  }
}

/// The type names in a type expression, outermost first, each keeping its
/// package or module qualifier joined with `.`; lifetimes and type-level
/// keywords dropped. `&'a mut App<R, T>` → `[App, R, T]`, `Box<dyn Tr>` →
/// `[Box, Tr]`, `http.ResponseWriter` → `[http.ResponseWriter]`,
/// `crate::app::App` → `[crate.app.App]`, `Optional[Foo]` →
/// `[Optional, Foo]`. Function types and arrays or slices (`Foo[]`, `[]Foo`)
/// name no receiver type: `[]`.
List<String> simpleTypeNames(String text) {
  if (_functionType.hasMatch(text) || text.contains('[]')) return const [];
  final names = <String>[];
  final qualifier = <String>[];
  for (final m in _identifier.allMatches(text)) {
    final start = m.start;
    final end = m.end;
    if (start > 0 && text[start - 1] == "'") continue;
    var next = end;
    while (next < text.length && _isSpace(text.codeUnitAt(next))) {
      next++;
    }
    final rest = text.substring(
      next,
      next + 2 > text.length ? text.length : next + 2,
    );
    // A path prefix (`fmt::`, `http.`), but not a turbofish (`Vec::<u8>`).
    final turbofish = rest == '::' && text.startsWith('<', next + 2);
    final name = m.group(0)!;
    if ((rest == '::' && !turbofish) ||
        (rest.startsWith('.') && !rest.startsWith('..'))) {
      qualifier.add(name);
      continue;
    }
    if (_typeKeywords.contains(name)) {
      qualifier.clear();
      continue;
    }
    names.add([...qualifier, name].join('.'));
    qualifier.clear();
  }
  return names;
}

/// The unqualified part of a type name from [simpleTypeNames].
String unqualified(String type) => type.substring(type.lastIndexOf('.') + 1);

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

final _functionType = RegExp(
  r'=>|\bfn\s*\(|\bfunc\s*\(|\bFunction\s*\(|^\s*\(',
);

const _typeKeywords = {
  'dyn',
  'impl',
  'mut',
  'const',
  'static',
  'final',
  'var',
  'late',
  'required',
  'covariant',
  'readonly',
  'unique',
  'keyof',
  'typeof',
  'infer',
  'map',
  'chan',
  'struct',
  'interface',
};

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

  /// Whether every row in `[from, to)` is blank or leading.
  bool onlyBlankOrLeading(int from, int to) {
    for (var row = from; row < to; row++) {
      if (!_isBlank(row) && !isLeading(row)) return false;
    }
    return true;
  }

  bool _isBlank(int row) {
    final bytes = source.utf8;
    final end = row + 1 < source.lineCount
        ? source.lineStartByte(row + 1)
        : bytes.length;
    for (var b = source.lineStartByte(row); b < end; b++) {
      final c = bytes[b];
      if (c != 0x20 && c != 0x09 && c != 0x0D && c != 0x0A && c != 0x0C) {
        return false;
      }
    }
    return true;
  }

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
