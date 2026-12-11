# ygg_treesitter

`TreeSitterAnalyzer`, the `SyntaxAnalyzer` of yggdrasil (see
`docs/DESIGN.md` §2.2): definitions, calls and syntax highlighting for Rust,
Python, JavaScript, TypeScript, TSX, Go and Dart.

## Getting the grammar sources

```
dart run tool/fetch_grammars.dart          # idempotent; --force refetches
```

This shallow-fetches every pin of `grammars.json`, checks that the ref still
resolves to the pinned commit, and copies only the C sources, headers, upstream
highlight queries and licences into `third_party/` (git-ignored, ~40 MB). It
needs `git` on `PATH`.

`dart run` builds this package's hook before running any script, so the hook
cannot refuse to build when `third_party/` is missing — that would also block
the fetch script. Instead the hook performs the same fetch itself when
`third_party/` is missing or stale, and fails with a single line naming the
problem and the fetch command if that fetch fails (e.g. offline). In practice
`dart test` from a clean checkout just works.

## How the pieces fit

```
grammars.json ──fetch──▶ third_party/<pin>/…           (+ generated ygg_<lang>_parser.c
                                                          wrappers, ygg_languages.h)
hook/build.dart ──native_toolchain_c──▶ one dynamic library = code asset of
                                        lib/src/native.dart (@Native bindings)
src/ygg_ts.c       C shim: compile a query; parse + run a query in ONE call,
                   returning all captures as a flat uint32 array
queries/<lang>/    symbols.scm (ours), highlights.scm (upstream)
  └─tool/embed_queries.dart──▶ lib/src/generated/queries.g.dart (committed)
lib/src/query.dart       CompiledQuery: FFI + text predicates (predicates.dart)
lib/src/symbols.dart     captures → FileSymbols, language-agnostic
lib/src/highlights.dart  captures → FileHighlights
lib/src/languages.dart   the per-language table
```

Every grammar source is compiled through a generated wrapper translation unit
with a unique name (`ygg_rust_parser.c` …): all grammars ship a `parser.c`, and
MSVC names object files after the source file.

Debugging aid: `dart run tool/inspect.dart <file> [--tree]` prints the parse
tree, the definitions and the calls of a file.

## Capture convention of `symbols.scm`

| Capture | Meaning |
|---|---|
| `@definition.<kind>` | The definition node. `<kind>`: `function`, `method`, `constructor`, `type`, `interface`, `impl`, `module`, `constant`, `variable`, `field`, `type_alias`, `macro`. |
| `@definition.name` | Its name node, used verbatim (surrounding quotes stripped). |
| `@definition.name.type` | Instead of `.name`: a type expression reduced to its last identifier (`&'a mut fmt::Foo<T>` → `Foo`). |
| `@definition.scope` | An explicit scope, reduced like `.name.type` and appended after the enclosing containers (Go receivers; `obj` in JS `obj.f = function …`, `Foo` in `Foo.prototype.f = …`). |
| `@definition.qualifier` | The `SymbolDef.qualifier` (trait of a Rust impl, name of a Dart extension), reduced like `.name.type`. |
| `@definition.extent` | Widens the extent of the definition with the same name node (Python decorators, `export`, Dart's sibling function bodies). |
| `@definition.supertype` | A type the definition extends, implements, mixes in or embeds; several per definition, each reduced like `.name.type`. Reported for types and interfaces only. |
| `@definition.test` | Flag: a test suite, case or hook (JS `describe`/`it`/`beforeEach`): `isTestCase`, and its `qualifiedName` joins the levels with ` › ` (`req › .fresh › should return true`). |
| `@definition.exported` | Flag: the definition is exported by its own declaration (`export function f`, `exports.f = function …`). |
| `@export.name` | A name exported elsewhere (`export { a, b as c }`, `module.exports = { f }`, `exports.f = f`). |
| `@module` | Any node that makes the file a module (an import, export, `require(…)`, `module.exports`). In a module, a top-level function, type, constant or variable that is neither `@definition.exported` nor named by an `@export.name` gets `isPrivate`. |
| `@definition.overload` | Flag: a signature (TS overload) that a same-named definition directly below, separated only by blank and leading lines, absorbs: the implementation's span starts at the first signature. Without an implementation the signatures stay definitions. |
| `@leading` | Comments, attributes, annotations, decorators. A line made only of such nodes, directly above a definition, joins its span; a blank line stops it. |
| `@call.name` | Callee name node. |
| `@call.receiver` | Receiver node(s); several nodes span from the first to the last. |
| `@call.receiver.path` | Same, and sets `CallRef.viaPath` (Rust `a::b::f()`). |
| `@call.macro` | Flag: the call is a macro invocation (`CallRef.isMacro`). |
| `@call.excluded` | A callee name node that is not a call (a test framework call that defines a block). Calls with that name node are dropped. |
| `@call.arguments` | Optional: the argument group of a call found in unparsed tokens (Rust macro token trees). The call counts only if the group opens with `(` directly after the name and the name does not follow the keyword `fn`. Its receiver is read from the tokens leftwards over identifiers joined by `.` or `::` (`viaPath` from the last separator); an unreadable part before the chain (`)`, `]`, `?`, a literal) is written `_` (`make(x).params.get(…)` → `_.params`). |
| `@binding.name` | A name bound to a value: parameter, local, receiver, loop/pattern/catch variable, file-level variable. Merged by name node. |
| `@binding.type` | Its declared type, or the type an initialiser makes evident (`Foo(…)`, `new Foo()`, `Foo::new()`, `Foo{}`); several nodes span first to last. Reduced to the type names, outermost first, each keeping a written package or module qualifier joined with `.` (`&mut App<R, T>` → `App, R, T`; `fs::File` → `fs.File`); arrays, slices and function types give none. Only used when the match binds one name; of several matches the widest type wins. |
| `@binding.type.factory` | Instead of `.type`: a factory callee whose leading `New` is dropped, qualifier kept (Go `pkg.NewFoo()` → `pkg.Foo`). |
| `@type_parameter.name` / `@type_parameter.owner` | A type parameter and the node(s) of the definition declaring it. A binding type that is a type parameter of an enclosing owner is dropped; in the outermost position it empties the list. |
| `@import.name` | The name an import binds. With `@import.original` on the member it names in the module (the same node when not renamed). |
| `@import.name.default` | Instead of `.name`: the name bound to the module's default export (`original` = `default`). |
| `@import.source` | The module, quotes stripped. Without `@import.name`, the name is derived from the path: its last segment, or the one before a major version (`…/v10`), without a `.vN` suffix (Go). |
| `@import.wildcard` | The import binds every public name (`name` = `*`). |
| `@import.tree` | A path tree (`a::b::{self, c as d, *}`, `extern crate a as b`), read in Dart with the language's scope separator: each leaf is an import whose source is the path before it; `self` imports the path's last segment; `as _` binds nothing. |
| `@package` | The package the file declares (Go `package gin`). |
| `@_…` | Helper captures that only predicates read (`#eq? @_prototype "prototype"`); otherwise ignored. |

Rules applied in Dart, identical for every language:

- Matches are merged by name node. The pattern that appears LAST in the file
  decides the kind (so general patterns go first, specific ones such as
  `#eq? @definition.name "__init__"` later); extents are unioned. A name with
  extents but no kind is not a definition.
- A `function` whose innermost enclosing definition is a `type`, `interface`
  or `impl` becomes a `method`.
- `scope` = names of all enclosing containers (by extent), outermost first,
  plus `@definition.scope`. `qualifier` = own, else the innermost container's.
- Leading lines never cross into another definition or above the enclosing
  definition's first line; a definition starting where its parent starts
  (one link of a chained assignment) shares the parent's leading lines.
- Several matches for one call name: the widest receiver wins, then the later
  pattern. Receivers are the source text without whitespace, except one space
  after `new` and `await` (`new Foo(a)` must not read as `newFoo(a)`).

## Highlighting

Upstream `highlights.scm`, evaluated like tree-sitter's own highlighter: an
inner node's capture wins over an enclosing node's for its range, and of
several patterns capturing the same range the LAST wins. Captures named `_…`
are ignored. Predicates `#eq?`, `#not-eq?`, `#match?`, `#not-match?`,
`#any-of?`, `#not-any-of?` and their `any-` forms are evaluated in Dart
(regexes translated from Rust syntax by `rustRegExp`); `#set!`, `#is?`,
`#is-not?` and other `…!` directives are ignored; anything else is rejected
when the query is compiled.

## Adding a language

1. `grammars.json`: add the pin — `repo`, `ref`, the `commit` it resolves to
   (`git ls-remote <repo> <ref>`; use the peeled `^{}` SHA of annotated tags),
   `license`, `files` (parser.c, scanner.c if any, `src/tree_sitter`,
   `queries/highlights.scm`), and a `languages` entry with `id`, `function`
   (the `tree_sitter_<x>` entry point), `path` and `sources`. Add `includes`
   only if a header outside `src/` includes `tree_sitter/parser.h`.
2. `dart run tool/fetch_grammars.dart`.
3. `queries/<id>/highlights.scm`: the upstream file(s) under a
   `; ==== <pin>:<path> (…)` marker line each; check whether upstream orders
   its patterns for "last wins" (generic `(identifier) @variable` first).
4. `queries/<id>/symbols.scm`: write it with `dart run tool/inspect.dart
   <sample> --tree`, using only the captures above.
5. `dart run tool/embed_queries.dart`.
6. `lib/src/languages.dart`: a `LanguageSpec` row (id, extensions,
   `scopeSeparator`, shared query keys if any).
7. `test/<id>_test.dart` with a fixture covering every construct, and a
   group in `test/evidence_test.dart` with an `evidence.<ext>` fixture for
   bindings, supertypes and type parameters; add both fixtures to
   `test/robustness_test.dart`; update `THIRD_PARTY.md`.
8. `dart analyze`, `dart format .`, `dart test`.
