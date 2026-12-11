/// A tiny line-based language for readable fixtures.
///
/// ```text
/// # doc comment (belongs to the definition below it)
/// class Server            type; `impl Name @Trait` and `mod name` also work
///   fn handle             method (function outside a class / impl / mod)
///     parse(x)            call; receivers: `self.f()`, `Foo::f()`, `a.b.f()`
///   end
///   const LIMIT           constant (ignored by attribution)
/// end
/// ```
library;

import 'package:ygg_core/ygg_core.dart';

final _open = RegExp(r'^(\s*)(fn|class|impl|mod)\s+(\w+)(?:\s+@(\w+))?\s*$');
final _end = RegExp(r'^\s*end\s*$');
final _const = RegExp(r'^\s*const\s+(\w+)');
final _comment = RegExp(r'^\s*#');
final _call = RegExp(r'((?:[\w&*]+(?:\.|::))*)(\w+)\(');

/// Parses toy-language [source].
FileSymbols parseToy(String source) {
  final lines = splitLines(source);
  final defs = <SymbolDef>[];
  final calls = <CallRef>[];
  final stack = <_Open>[];
  for (var i = 0; i < lines.length; i++) {
    final n = i + 1;
    final line = lines[i];
    final open = _open.firstMatch(line);
    if (open != null) {
      var start = n;
      while (start > 1 && _comment.hasMatch(lines[start - 2])) {
        start--;
      }
      final keyword = open.group(2)!;
      final inType = stack.isNotEmpty && stack.last.kind != SymbolKind.function;
      final kind = switch (keyword) {
        'class' => SymbolKind.type,
        'impl' => SymbolKind.impl,
        'mod' => SymbolKind.module,
        _ => inType ? SymbolKind.method : SymbolKind.function,
      };
      final qualifier =
          open.group(4) ??
          (kind.isCallable && stack.isNotEmpty ? stack.last.qualifier : null);
      stack.add(
        _Open(
          name: open.group(3)!,
          kind: kind,
          start: start,
          nameLine: n,
          qualifier: qualifier,
          scope: [
            for (final o in stack)
              if (o.kind.isContainer) o.name,
          ],
        ),
      );
      continue;
    }
    if (_end.hasMatch(line) && stack.isNotEmpty) {
      final o = stack.removeLast();
      defs.add(
        SymbolDef(
          name: o.name,
          kind: o.kind,
          span: LineSpan(o.start, n),
          nameLine: o.nameLine,
          scope: o.scope,
          qualifier: o.qualifier,
        ),
      );
      continue;
    }
    final constant = _const.firstMatch(line);
    if (constant != null) {
      defs.add(
        SymbolDef(
          name: constant.group(1)!,
          kind: SymbolKind.constant,
          span: LineSpan(n, n),
          nameLine: n,
          scope: [
            for (final o in stack)
              if (o.kind.isContainer) o.name,
          ],
        ),
      );
      continue;
    }
    if (_comment.hasMatch(line)) continue;
    for (final m in _call.allMatches(line)) {
      final receiver = m.group(1)!;
      calls.add(
        CallRef(
          name: m.group(2)!,
          receiver: receiver.isEmpty
              ? null
              : receiver.replaceFirst(RegExp(r'(\.|::)$'), ''),
          line: n,
          column: m.start + receiver.length,
          endColumn: m.start + receiver.length + m.group(2)!.length,
        ),
      );
    }
  }
  defs.sort((a, b) {
    final c = a.span.start.compareTo(b.span.start);
    return c != 0 ? c : b.span.end.compareTo(a.span.end);
  });
  return FileSymbols(language: 'toy', defs: defs, calls: calls);
}

final class _Open {
  _Open({
    required this.name,
    required this.kind,
    required this.start,
    required this.nameLine,
    required this.scope,
    this.qualifier,
  });

  final String name;
  final SymbolKind kind;
  final int start;
  final int nameLine;
  final List<String> scope;
  final String? qualifier;
}

/// [SyntaxAnalyzer] for `*.toy` files.
final class ToyAnalyzer implements SyntaxAnalyzer {
  ToyAnalyzer({this.failOn = const {}});

  /// Paths whose parsing throws.
  final Set<String> failOn;

  /// Paths parsed so far, in call order.
  final List<String> parsed = [];

  @override
  String? languageOf(String path) => path.endsWith('.toy') ? 'toy' : null;

  @override
  Future<FileSymbols?> symbols(String path, String source) async {
    parsed.add(path);
    await Future<void>.delayed(Duration.zero);
    if (failOn.contains(path)) throw StateError('boom in $path');
    return languageOf(path) == null ? null : parseToy(source);
  }

  @override
  Future<FileHighlights?> highlights(String path, String source) async => null;
}
