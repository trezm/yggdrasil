/// Output of syntax analysis for ONE version of ONE file, and the interface
/// the tree-sitter package implements.
library;

import 'diff.dart';

enum SymbolKind {
  function,
  method,
  constructor,

  /// class / struct / enum / union / record / object.
  type,

  /// interface / trait / protocol / abstract contract.
  interface,

  /// A block that attaches members to a type defined elsewhere:
  /// Rust `impl`, Swift/Dart/Kotlin `extension`.
  impl,

  /// module / namespace / package block.
  module,
  constant,
  variable,
  field,
  typeAlias,
  macro,
  other;

  /// Definitions that contain executable code and can be the target of a call.
  bool get isCallable =>
      this == function ||
      this == method ||
      this == constructor ||
      this == macro;

  /// Definitions that group other definitions and contribute to their scope.
  bool get isContainer =>
      this == type || this == interface || this == impl || this == module;
}

/// A named definition found in a file.
final class SymbolDef {
  const SymbolDef({
    required this.name,
    required this.kind,
    required this.span,
    required this.nameLine,
    this.scope = const [],
    this.qualifier,
    this.supertypes = const [],
    this.isTestCase = false,
    this.isPrivate = false,
    String? qualifiedName,
  }) : _qualifiedName = qualifiedName;

  /// Simple name, e.g. `handle_request`. This is what calls are matched on.
  final String name;

  final SymbolKind kind;

  /// Names of the enclosing containers, outermost first. For languages where
  /// methods are declared outside their type (Go receivers, Rust `impl`), this
  /// is the type the method belongs to, so `impl Foo { fn bar() }` and
  /// `func (f *Foo) Bar()` both yield `scope == ['Foo']`.
  final List<String> scope;

  /// Extra discriminator that is not part of the scope chain, e.g. the trait
  /// name in Rust `impl Display for Foo` (`'Display'`). Used to tell apart
  /// definitions that would otherwise share a qualified name.
  final String? qualifier;

  /// Simple names of the types this definition declares it extends,
  /// implements, mixes in or embeds: `class A(B, C)`, `class A extends B
  /// implements I`, Dart `with M`, a Go struct's embedded types. Empty for
  /// everything that is not a type or interface, and where the language has
  /// no such declaration (Rust: the trait of an `impl` is the [qualifier]).
  final List<String> supertypes;

  /// True for a test suite, case or hook that a call defines
  /// (`describe('…', fn)`, `it('…', fn)`, `beforeEach(fn)`). Its [name] is a
  /// description, not an identifier in scope: no call refers to it, and it
  /// shadows nothing.
  final bool isTestCase;

  /// True when the syntax shows that the definition cannot be reached from
  /// another file: a top-level function, class or variable of a JS/TS module
  /// (a file with at least one `import` or `export`) that is not exported.
  /// False when it can be, and wherever the language or the file gives no
  /// such guarantee (Rust privacy is per module, not per file; Go's is per
  /// package and already follows from the name).
  final bool isPrivate;

  /// Full extent of the definition, INCLUDING the contiguous doc comments,
  /// attributes, annotations and decorators directly above it.
  final LineSpan span;

  /// Line of the name identifier (the "declaration line").
  final int nameLine;

  final String? _qualifiedName;

  /// Human-readable qualified name in the language's own notation, e.g.
  /// `Server::handle_request` (Rust) or `Server.handleRequest` (TypeScript).
  /// Defaults to `scope + name` joined with `.`.
  String get qualifiedName => _qualifiedName ?? [...scope, name].join('.');

  @override
  String toString() => '${kind.name} $qualifiedName $span';
}

/// A call (or call-like reference such as a macro invocation or `new Foo()`)
/// found in a file.
final class CallRef {
  const CallRef({
    required this.name,
    required this.line,
    required this.column,
    required this.endColumn,
    this.receiver,
    this.viaPath = false,
    this.isMacro = false,
  });

  /// Simple name of the callee: `bar` for `foo.bar()`, `Foo::bar()`, `bar()`.
  final String name;

  /// Source text of the receiver / qualifier the callee is accessed through,
  /// with whitespace removed: `self`, `this.client`, `Foo`, `crate::util`,
  /// `(SecureJSON{Prefix:p})`, `Foo::new(a)`. One space is kept after the
  /// keywords `new` and `await` (`new Foo(a)`), which would otherwise run
  /// into the name that follows. Null for a bare call such as `bar()`.
  ///
  /// Always the whole expression the member is accessed on. Where only its
  /// end can be read (a call found among the tokens of a macro, after a
  /// call or an index), the unread part is written as `_`: `_.params` for
  /// `make(x).params.get(…)` inside `format!(…)`.
  final String? receiver;

  /// True when the callee is reached through a namespace path rather than by
  /// member access on a value: `a::b::f()`, `Foo::new()` (Rust `::`). The
  /// [receiver] then names a module or a type, never a value. Always false in
  /// languages that use `.` for both (there the resolver falls back to naming
  /// conventions).
  final bool viaPath;

  /// True for a macro invocation (Rust `name!(…)`). A macro invocation can
  /// only be resolved to a macro definition, and no other call can be.
  final bool isMacro;

  /// 1-based line of the callee NAME token.
  final int line;

  /// 0-based UTF-16 column range `[column, endColumn)` of the callee NAME
  /// token within its line.
  final int column;
  final int endColumn;

  @override
  String toString() =>
      '${receiver == null ? '' : '$receiver → '}$name${isMacro ? '!' : ''} '
      '@$line:$column';
}

/// A name bound to a value in a file: a parameter, a local variable, a method
/// receiver (Go `func (c *Context)`), a loop or pattern variable, or a
/// file-level variable.
///
/// The resolver uses bindings for two things: a bare call `f()` whose name is
/// a local binding calls a value, not a definition; and a receiver `x.f()`
/// whose declared type is known can be matched by type instead of by name.
final class LocalBinding {
  const LocalBinding({
    required this.name,
    required this.line,
    this.types = const [],
  });

  final String name;

  /// 1-based line of the bound NAME token. A binding belongs to the outermost
  /// callable definition whose span contains this line, or to the file when
  /// there is none.
  final int line;

  /// Simple names of the types in the binding's declared type, outermost
  /// first: `App` for `app: App`, `*App`, `&mut App`; `[Arc, Mutex, Foo]` for
  /// `Arc<Mutex<Foo>>`; `[Foo]` for `x = Foo(...)`, `new Foo()`,
  /// `Foo::new()`, `Foo{}` and Go `NewFoo()`, where the initialiser makes the
  /// type evident. Empty when the type is not syntactically evident, and for
  /// types that are type parameters of an enclosing definition (`T`, `C:
  /// Context`), which say nothing about the concrete type.
  ///
  /// A type written with a package or module qualifier keeps the qualifier,
  /// its segments joined with `.` whatever the language's separator: `fs
  /// http.FileSystem` → `http.FileSystem`, `f: fs::File` → `fs.File`, `x:
  /// crate::app::App` → `crate.app.App`. The simple name is the part after
  /// the last `.`.
  final List<String> types;

  @override
  String toString() =>
      '$name${types.isEmpty ? '' : ': ${types.join('<')}'} @$line';
}

/// A name that a file brings into scope from another module.
///
/// | Statement | [name] | [source] | [original] |
/// |---|---|---|---|
/// | JS/TS `import {a} from './m'` | `a` | `./m` | `a` |
/// | `import {a as b} from './m'` | `b` | `./m` | `a` |
/// | `import d from './m'` | `d` | `./m` | `default` |
/// | `import * as ns from './m'`, `import m = require('./m')` | `ns`, `m` | `./m` | null |
/// | `const m = require('./m')` | `m` | `./m` | null |
/// | `const {a, b: c} = require('./m')` | `a`, `c` | `./m` | `a`, `b` |
/// | Python `import a.b` | `a` | `a` | null |
/// | `import a.b as m` | `m` | `a.b` | null |
/// | `from a.b import f`, `from a.b import f as g` | `f`, `g` | `a.b` | `f` |
/// | `from . import x`, `from ..m import f` | `x`, `f` | `.`, `..m` | `x`, `f` |
/// | `from a import *` | `*` | `a` | null |
/// | Go `import "net/http"` | `http` | `net/http` | null |
/// | `import h "net/http"` | `h` | `net/http` | null |
/// | `import . "x/y"` | `*` | `x/y` | null |
/// | Rust `use a::b::f;`, `use a::b::f as g;` | `f`, `g` | `a::b` | `f` |
/// | `use a::b::{f, c::d};` | `f`, `d` | `a::b`, `a::b::c` | `f`, `d` |
/// | `use a::b::{self};` | `b` | `a` | `b` |
/// | `use a::b::*;` | `*` | `a::b` | null |
/// | `use a;`, `extern crate a;` | `a` | (empty) | `a` |
/// | Dart `import 'package:p/x.dart' as x;` | `x` | `package:p/x.dart` | null |
///
/// Imports that bind no name are not listed: `import './m'`, Go `import _
/// "x"`, Dart imports without a prefix. Re-exports that also bind the name
/// locally (Rust `pub use`) are. Imports anywhere in the file are listed,
/// including those inside functions and inline modules.
///
/// The default name of a Go import is the last segment of its path, or the
/// one before it when the last is a major version (`github.com/x/y/v2` →
/// `y`), without a `.vN` suffix (`gopkg.in/yaml.v3` → `yaml`).
final class ImportRef {
  const ImportRef({
    required this.name,
    required this.source,
    required this.line,
    this.original,
  });

  /// The wildcard [name] of an import that brings every public name of the
  /// module into scope.
  static const wildcard = '*';

  /// The name bound in this file, or [wildcard].
  final String name;

  /// The module the name comes from, as written, without quotes.
  final String source;

  /// For an import of one member of [source]: the member's name there
  /// (`default` for a JS default import). Null when [name] is bound to the
  /// module itself, and for a wildcard.
  final String? original;

  /// 1-based line of the import.
  final int line;

  /// Whether this import brings every public name of [source] into scope.
  bool get isWildcard => name == wildcard;

  @override
  String toString() {
    final member = original == null || original == name ? '' : '#$original';
    return '$name ← $source$member @$line';
  }
}

/// Everything the analyzer extracted from one version of one file.
final class FileSymbols {
  const FileSymbols({
    required this.language,
    required this.defs,
    required this.calls,
    this.bindings = const [],
    this.imports = const [],
    this.package,
    this.hasErrors = false,
  });

  /// Language id: `rust`, `python`, `javascript`, `typescript`, `tsx`, `go`,
  /// `dart`, ...
  final String language;

  /// In source order (by `span.start`, outer before inner).
  final List<SymbolDef> defs;

  /// In source order.
  final List<CallRef> calls;

  /// In source order. May list the same name several times.
  final List<LocalBinding> bindings;

  /// In source order.
  final List<ImportRef> imports;

  /// The package the file declares itself part of, where the language has
  /// such a clause: `gin` for Go `package gin`. Null otherwise.
  final String? package;

  /// True when the syntax tree contains ERROR / MISSING nodes. Results are
  /// still usable, just possibly incomplete.
  final bool hasErrors;
}

/// One highlighted token on one line.
final class HighlightToken {
  const HighlightToken(this.start, this.end, this.scope);

  /// UTF-16 column range `[start, end)` within the line.
  final int start;
  final int end;

  /// A tree-sitter highlight capture name without the leading `@`:
  /// `keyword`, `function`, `function.method`, `string`, `comment`, `type`,
  /// `variable.parameter`, ... Consumers match on the dotted prefix.
  final String scope;
}

/// Highlight tokens of a file: index `line - 1` → tokens on that line, sorted
/// by [HighlightToken.start] and non-overlapping. Multi-line tokens are split.
typedef FileHighlights = List<List<HighlightToken>>;

/// Syntax analysis. Implemented with tree-sitter by `package:ygg_treesitter`.
abstract interface class SyntaxAnalyzer {
  /// The language id for [path] (decided from its file name), or null when the
  /// file type is not supported.
  String? languageOf(String path);

  /// Definitions and calls of [source]. Null when the language of [path] is
  /// not supported. Must not throw on malformed source.
  Future<FileSymbols?> symbols(String path, String source);

  /// Syntax highlighting of [source]. Null when not supported for [path].
  Future<FileHighlights?> highlights(String path, String source);
}
