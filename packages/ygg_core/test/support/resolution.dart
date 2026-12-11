/// Builders for resolution tests: blocks, calls, bindings, imports, symbols.
library;

import 'package:ygg_core/ygg_core.dart';

/// A callable block; a non-empty [scope] makes it a method unless [kind]
/// says otherwise.
ChangeBlock fn(
  String path,
  String name, {
  List<String> scope = const [],
  SymbolKind? kind,
  String? qualifier,
  String? language = 'rust',
  bool isTest = false,
}) => ChangeBlock(
  id: '$path#${[...scope, name].join('.')}${qualifier == null ? '' : '@$qualifier'}',
  kind: BlockKind.callable,
  changeType: ChangeType.modified,
  path: path,
  name: name,
  qualifiedName: [...scope, name].join('.'),
  symbolKind: kind ?? (scope.isEmpty ? SymbolKind.function : SymbolKind.method),
  scope: scope,
  qualifier: qualifier,
  headSpan: const LineSpan(1, 2),
  language: language,
  isTest: isTest,
);

ChangeBlock method(
  String path,
  String type,
  String name, {
  String? qualifier,
  String? language = 'rust',
}) => fn(path, name, scope: [type], qualifier: qualifier, language: language);

CallRef call(String name, [String? receiver, bool viaPath = false]) => CallRef(
  name: name,
  receiver: receiver,
  viaPath: viaPath,
  line: 1,
  column: 0,
  endColumn: 1,
);

CallRef path(String name, String receiver) => call(name, receiver, true);

LocalBinding bind(String name, [List<String> types = const []]) =>
    LocalBinding(name: name, line: 1, types: types);

ImportRef imp(String name, String source, {String? original}) =>
    ImportRef(name: name, source: source, line: 1, original: original);

/// A definition spanning [start]..[end] (default: one line).
SymbolDef def(
  String name, {
  SymbolKind kind = SymbolKind.function,
  List<String> scope = const [],
  List<String> supertypes = const [],
  String? qualifier,
  int start = 1,
  int? end,
}) => SymbolDef(
  name: name,
  kind: kind,
  span: LineSpan(start, end ?? start),
  nameLine: start,
  scope: scope,
  supertypes: supertypes,
  qualifier: qualifier,
);

/// The edges, as `to confidence`, of the calls in [files] (path → head
/// symbols): every call in [caller]'s file is made by [caller], and
/// [changed] are the other changed blocks.
List<String> edgesFrom(
  ChangeBlock caller,
  List<ChangeBlock> changed,
  Map<String, FileSymbols> files,
) => [
  for (final e in resolveCalls(
    blocks: [caller, ...changed],
    files: [
      for (final MapEntry(key: path, value: symbols) in files.entries)
        FileCalls(
          path: path,
          head: symbols,
          ownerOf: (_, _) => path == caller.path ? caller.id : null,
        ),
    ],
  ))
    '${e.to} ${e.confidence.name}',
];
