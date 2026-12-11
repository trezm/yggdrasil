/// Prints the parse tree, package, imports, definitions (with supertypes),
/// bindings and calls (`!` marks macros) of a source file — the
/// starting point when writing or debugging a `symbols.scm` query.
///
/// ```
/// dart run tool/inspect.dart path/to/file.rs [--tree]
/// ```
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:ygg_treesitter/src/native.dart';
import 'package:ygg_treesitter/src/source_text.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

Future<void> main(List<String> args) async {
  final paths = args.where((a) => !a.startsWith('--')).toList();
  if (paths.length != 1) {
    stderr.writeln('usage: dart run tool/inspect.dart <file> [--tree]');
    exit(64);
  }
  final path = paths.single;
  final analyzer = TreeSitterAnalyzer();
  final language = analyzer.languageOf(path);
  if (language == null) {
    stderr.writeln('unsupported file type: $path');
    exit(1);
  }
  final source = File(path).readAsStringSync();

  if (args.contains('--tree')) stdout.writeln(_tree(language, source));

  final symbols = (await analyzer.symbols(path, source))!;
  stdout.writeln(
    'language: $language  hasErrors: ${symbols.hasErrors}'
    '${symbols.package == null ? '' : '  package: ${symbols.package}'}',
  );
  stdout.writeln('imports:');
  for (final import in symbols.imports) {
    final original = import.original == null ? '' : '  (${import.original})';
    stdout.writeln(
      '  L${import.line}  ${import.name} ← ${import.source}$original',
    );
  }
  stdout.writeln('definitions:');
  for (final def in symbols.defs) {
    final qualifier = def.qualifier == null ? '' : '  [${def.qualifier}]';
    final supertypes = def.supertypes.isEmpty
        ? ''
        : '  : ${def.supertypes.join(', ')}';
    stdout.writeln(
      '  ${def.span}  ${def.kind.name.padRight(11)} ${def.qualifiedName}'
      '$qualifier$supertypes  (name L${def.nameLine})'
      '${def.isTestCase ? '  [test]' : ''}${def.isPrivate ? '  [private]' : ''}',
    );
  }
  stdout.writeln('bindings:');
  for (final binding in symbols.bindings) {
    final types = binding.types.isEmpty ? '' : ': ${binding.types.join(', ')}';
    stdout.writeln('  L${binding.line}  ${binding.name}$types');
  }
  stdout.writeln('calls:');
  for (final call in symbols.calls) {
    final path = call.viaPath ? ' (path)' : '';
    stdout.writeln(
      '  L${call.line}:${call.column}-${call.endColumn}  '
      '${call.receiver == null ? '' : '${call.receiver}$path → '}${call.name}'
      '${call.isMacro ? '!' : ''}',
    );
  }
  analyzer.dispose();
}

/// The indented S-expression of the parse tree.
String _tree(String language, String source) {
  final text = SourceText(source);
  final sexp = using((arena) {
    final buffer = arena<Uint8>(text.utf8.length + 1);
    buffer.asTypedList(text.utf8.length).setAll(0, text.utf8);
    final result = yggSexp(
      language.toNativeUtf8(allocator: arena),
      buffer,
      text.utf8.length,
    );
    if (result == nullptr) return '(parse failed)';
    final string = result.toDartString();
    yggFree(result.cast());
    return string;
  });
  final out = StringBuffer();
  var depth = 0;
  for (final token in RegExp(r'\(|\)|[^\s()]+').allMatches(sexp)) {
    final t = token.group(0)!;
    if (t == '(') {
      out.write('\n${'  ' * depth}(');
      depth++;
    } else if (t == ')') {
      depth--;
      out.write(')');
    } else {
      out.write(out.isEmpty || sexp[token.start - 1] == '(' ? t : ' $t');
    }
  }
  return out.toString().trimLeft();
}
