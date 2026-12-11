import 'dart:io';

import 'package:ygg_core/model.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

/// One analyzer for a whole test file.
final analyzer = TreeSitterAnalyzer();

/// Reads `test/fixtures/<name>`.
String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// `L<span> <kind> <qualifiedName>[ [<qualifier>]] @<nameLine>` per
/// definition, in the analyzer's order.
List<String> describeDefs(FileSymbols symbols) => [
  for (final d in symbols.defs)
    '${d.span} ${d.kind.name} ${d.qualifiedName}'
        '${d.qualifier == null ? '' : ' [${d.qualifier}]'} @${d.nameLine}',
];

/// `<line>:<column>-<endColumn> [<receiver> → |<receiver> ::→ ]<name>` per
/// call; `::→` marks `viaPath`.
List<String> describeCalls(FileSymbols symbols) => [
  for (final c in symbols.calls)
    '${c.line}:${c.column}-${c.endColumn} '
        '${c.receiver == null ? '' : '${c.receiver} ${c.viaPath ? '::→' : '→'} '}'
        '${c.name}',
];

/// The definition named [qualifiedName] (the first, if several).
SymbolDef def(FileSymbols symbols, String qualifiedName) =>
    symbols.defs.firstWhere((d) => d.qualifiedName == qualifiedName);

/// `text@scope` for the tokens of [line] (1-based) of [source].
List<String> describeLine(FileHighlights highlights, String source, int line) {
  final text = source.split('\n')[line - 1];
  return [
    for (final t in highlights[line - 1])
      '${text.substring(t.start, t.end)}@${t.scope}',
  ];
}

/// `<line> <name>[: <types>]` per binding, in the analyzer's order.
List<String> describeBindings(FileSymbols symbols) => [
  for (final b in symbols.bindings)
    '${b.line} ${b.name}${b.types.isEmpty ? '' : ': ${b.types.join(', ')}'}',
];

/// `<qualifiedName>: <supertypes>` for every definition that has any.
List<String> describeSupertypes(FileSymbols symbols) => [
  for (final d in symbols.defs)
    if (d.supertypes.isNotEmpty)
      '${d.qualifiedName}: ${d.supertypes.join(', ')}',
];

/// `<line> <name> ← <source>[ #<original>]` per import.
List<String> describeImports(FileSymbols symbols) => [
  for (final i in symbols.imports)
    '${i.line} ${i.name} ← ${i.source}'
        '${i.original == null ? '' : ' #${i.original}'}',
];
