# Yggdrasil — design

Yggdrasil is a desktop code-review tool for large pull requests. Instead of
walking a PR file by file, it breaks the change into **call trees**: every
changed function is a node, and its children are the *changed* functions it
calls. A reviewer starts at the entry points of a change and reads downward,
commenting as they go, then submits a review on GitHub or Entire.

## 1. The idea, precisely

A PR is a set of changed lines. We want to regroup those lines from
"by file" into "by behaviour".

1. **Parse** both versions (merge base and head) of every changed file with
   tree-sitter and extract *definitions* (functions, methods, types, …) and
   *calls*.
2. **Attribute** every changed line to exactly one **block**:
   - a `callable` block — the outermost function/method containing the line;
   - else a `container` block — the innermost type/trait/impl/module
     containing it (field changes, signatures, attributes);
   - else the file's `fileScope` block (imports, top-level statements);
   - files we cannot parse (docs, config, binary, unsupported language) become
     one `file` block each.
3. **Link** blocks: there is an edge `P → C` when callable block `P` contains a
   call that resolves to callable block `C`. Both ends are changed by
   construction; the call site itself does not have to be.
4. **Present** the graph as a forest. Roots are changed callables that no other
   changed callable calls — the "top level" of the change. Each node's children
   are the changed callables it calls, recursively.

**Coverage invariant:** every changed line of the PR belongs to exactly one
block, and every block appears in the forest. Nothing in the PR can be missed
by reviewing every node. The "viewed" progress counter relies on this.

### 1.1 Attribution rules

For a file with symbols on at least one side:

- `owner(side, line)` = the **outermost callable** definition whose span
  contains the line; if none, the **innermost container**; if none, the
  **top-level declaration** (constant, variable, type alias) that contains it;
  if none, file scope.
  Nested functions and closures therefore fold into their outermost enclosing
  function — a change to a closure inside `foo` is a change to `foo`.
  Definitions nested inside a callable can never own a line and take no part
  in pairing.
- A definition's span includes the doc comments / attributes / decorators
  directly above it, so editing a doc comment is a change to that definition.
- Added lines are attributed through the head symbols.
- Removed lines are attributed through the base symbols, then mapped to the
  head by pairing base and head definitions on
  `(kind class, qualifiedName, qualifier)`, where the kind class is
  "callable" for functions, methods, constructors and macros and the exact
  symbol kind otherwise (so a new `struct Foo` never pairs with an existing
  `impl Foo`). When several definitions share a key on either side
  (overloads, closures assigned to the same property, `impl` blocks of one
  type), they are paired by **content**: the pair that shares the most
  unchanged lines in the file's line alignment first, and only the remainder
  in order of appearance.
  A removed line inside a base definition that has a head counterpart belongs
  to that (modified) block; without a counterpart it belongs to a `removed`
  block for the base definition.
- A changed **blank line** outside every callable follows its neighbour: it
  takes the owner of the nearest non-blank changed line in the same run of
  consecutive changed lines (the next one if there is one, else the previous).
  Otherwise the separator line that comes with every added method would be
  charged to the enclosing `impl` or class and show up as a block of its own.
- A block exists only if at least one changed line is attributed to it.
- `changeType`: `added` (exists at head only), `removed` (base only),
  `modified` (both).
- A block is **test code** (`isTest`) when it exercises the code under
  review rather than being it: its path looks like tests, benchmarks,
  examples or fixtures — a directory named `test`, `tests`, `__tests__`,
  `spec`, `specs`, `testing`, `testdata`, `testutil`, `testutils`,
  `fixtures`, `mocks`, `__mocks__`, `e2e`, `bench`, `benches`, `benchmark`,
  `benchmarks`, `example` or `examples`, or ending in `-test`/`_test`; a file
  named `test_*.py`, `*_test.*`, `*_tests.*`, `*.test.*`, `*.spec.*`,
  `*_spec.*`, `*_bench.*`, `conftest.py`, `testing.*`, `testing_*.*`,
  `test_utils.*`, `test_helpers.*`, `*Test.java`, … — or one of its
  enclosing scopes is a module named `tests` or `test`.

Files with no symbols on either side, binary files, and files without hunks
yield a single `file` block. A file whose syntax tree has errors is still
analysed, and named in a warning.

### 1.2 Call resolution

Tree-sitter gives syntax, not types, so resolution is by **name plus
evidence**. For a call `c` (callee `name`, optional `receiver` text) inside
caller block `P`, the candidates are all callable blocks named `name` other
than `P` — plus, for constructor calls, the constructors of the type called
`name` (`Foo(…)` / `new Foo(…)` → Python `__init__`, JS `constructor`, …).

A candidate `T` is a **method** when its kind is `method` or `constructor`,
otherwise a **free function** (this includes functions inside a `mod` or
`namespace`). Test suites, cases and hooks that a call defines
(`describe('…', fn)`, `test('string', fn)`: `SymbolDef.isTestCase`) are never
candidates, and never count as a definition of their name: the name is a
description, not an identifier.

The evidence comes from five places besides the names themselves:

- **The caller's file** (`FileSymbols.defs`, changed or not): a name the
  file defines itself, in a scope that encloses the call, refers to that
  definition and to nothing else.
- **Imports** (`FileSymbols.imports`): the names the caller's file brings in
  from other modules, and the module each comes from. An import is both
  positive evidence (the candidate lives in the imported module) and negative
  evidence (it lives somewhere else, so the call goes to code outside the
  change).
- **Bindings** (`FileSymbols.bindings`): the parameters, locals and receiver
  variables of `P`, plus the file-level variables of its file, with their
  declared type when the syntax shows one (`app: App`, `func (c *Context)`,
  `x = Foo()`, `let s = Server::new()`, `new Foo()`).
- **Supertypes** (`SymbolDef.supertypes`) of the parsed type definitions,
  followed transitively by simple name: base classes, implemented interfaces,
  mixins, Go embedded types.
- **Name affinity** between a receiver and a type name, for receivers whose
  type is not known. Both are split into lower-case words (`app_ctx` →
  `app`,`ctx`; `BasicHyperContext` → `basic`,`hyper`,`context`); a word
  abbreviates another when they are equal, or it starts with the same letter
  and its letters appear in order in the other (`ctx` → `context`, `req` →
  `request`). The receiver has affinity with the type when it stands for the
  **whole** name: it has as many words as the type and each abbreviates the
  corresponding one (`ctx` → `Context`, `app_ctx` → `AppContext`); or it is
  the initials of the type's words (`rg` → `RouterGroup`, `hsc` →
  `HttpServerConfig`); or it is a single letter, the initial of the type's
  last word (`c` → `BasicContext`, `w` → `responseWriter`). A receiver that
  matches only part of the name (`request` and `ActixRequest`, `err` and
  `SliceValidationError`) has none.

**Preparing the call.** The receiver is normalised: whitespace, wrapping
parentheses, leading `&`/`*`/`mut`/`new`/`await`, generic arguments (`::<T>`,
`<T>`) and trailing `(...)`/`?`/`!` are dropped, then it is split into
segments on `.`, `::`, `->` and `?.`. Two things are settled before grading:

- **Aliases.** An identifier that `P`'s file imports under another name is
  replaced by its original name wherever it is compared with the name of a
  definition: the callee of a bare call, a receiver segment, a declared type
  (`use crate::errors::ThrusterError as Error` makes `Error::new()` a call to
  `ThrusterError::new`). A JS default import keeps its local name.
- **Constructed receivers.** A receiver that constructs its value has that
  type, exactly as if it were a binding declared with it: `new Foo(…).f()`,
  `Foo{…}.f()` / `(&Foo{…}).f()`, `Foo(…).f()` with an upper-case name,
  `Foo::new(…).f()` / `Foo::default().f()`.
- **Values.** Any other receiver that is the result of a call or of an index
  (`App::create(…).get()`, `make().run()`, `xs[0].f()`), or whose beginning
  could not be read (`_.params.get()`), is a value of unknown type. It names
  no module and no type, so rows 19–23 do not apply to it; it is an untyped
  receiver (rows 29–32), named by its last segment when that is an
  identifier.

**Matching an import against a file.** The `source` of an import either
names the candidate's file (*exact*), points into the directory tree it lies
in, so that the name may be re-exported from there (*near*), or neither:

| Source | exact | near |
|---|---|---|
| JS/TS relative (`./m`, `../a/m.js`) | resolved against `P`'s directory, without extension, it is the file's path without extension, or that path's directory (`…/index`) | the file lies under the directory that contains the resolved module |
| JS/TS package or alias (`zod`, `@scope/pkg/sub`, `@/lib/x`) | it has two or more segments and the file's path without extension (and without `/index`) ends with them | one of its segments (without `@`) is a directory, or the stem, of the file's path |
| Python relative (`.`, `.m`, `..a.b`) | resolved from `P`'s directory (one level up per extra dot), it is the file's path without extension or without `/__init__.py` | the file lies under the resolved path (a package) |
| Python absolute (`a.b.c`) | the file's module path ends with its segments, and it has two or more segments or the match starts at the repository root or directly after `src`, `lib` or `python` | its segments are consecutive directories of the file's path, anchored the same way |
| Go (`example.com/x/internal/fs`) | the last two components of the file's directory (or its only one) are the last components of the path; for a file in the repository root, its `package` clause is the path's last segment (ignoring `/vN`) | — |
| Rust (`crate::a::b`, `super::x`, `thruster::core`) | after dropping leading `crate`/`self`/`super`: the last segment is a module name of the file or one of the candidate's enclosing scopes | nothing is left (`use crate::f`, `use super::f`), or some segment is a directory or the stem of the file's path |
| Dart (`package:p/src/x.dart`, `../x.dart`) | the file's path ends with the URI's path (a relative one resolved against `P`'s directory) | `p` is a directory of the file's path, or the file lies under the resolved URI's directory |

The standard library never matches: a Go path whose first segment has no dot
(`net/http`, `io/fs`), a Rust path starting with `std`, `core` or `alloc`.
When the import is of a member that may itself be a module (`from . import
json`, `use crate::util;`), `source` extended by the member is tried first.
In JS/TS a member can be a namespace re-exported from a sibling file (`import
{util} from './core/index.js'` with `util.f()`): the module `./core/util` is
tried, and an exact match there is graded plausible.
When the module an import names exactly is one of the parsed files and
defines the name itself, only that definition qualifies; if it is unchanged
there, the call targets unchanged code and has no edge.

Rust macros are a special case: `#[macro_export]` puts a macro at the crate
root whatever file defines it, and macros are commonly re-exported from a
companion crate (`thruster::m` is `thruster_proc::m`), so the path of a macro
import says little about the file. For a macro invocation, `use crate::name`
is an exact match for a macro of that name anywhere, and any other path
outside the standard library is at least a near match.

A near match is a guess — nothing shows that the module really re-exports
the name — so it is never better than weak. A definition marked private (a
JS/TS top-level definition that its module does not export) cannot be reached
through an import at all: rows 5, 11 and 20 reject it.

Each candidate is graded by the first row that applies:

| # | Call shape | Candidate | Grade |
|---|---|---|---|
| 0 | any call from a block that is not test code | test code | rejected |
| 1 | macro invocation `f!(…)` / any other call | not a macro / a macro | rejected |
| 2 | bare `f()` where `f` is a parameter or local of `P`, or a function defined inside `P` | any | rejected |
| 3 | bare `f()` | free function in the same file | strong |
| 4 | bare `f()` and `P`'s file defines a free function `f` in a scope that encloses `P` (changed or not) | free function in another file | rejected |
| 5 | bare `f()` and `P`'s file imports `f` | free function in another file whose file matches the import: exact / near / not at all | strong / weak / rejected |
| 6 | bare `f()`, neither defined nor imported in `P`'s file — **Go** | free function in the same package (same directory and `package` clause) / elsewhere | plausible / rejected |
| 7 | same — **Python, Rust, JS/TS** (JS/TS only when the file has at least one import, i.e. is a module) | free function in another file: the file has a wildcard import / it has none | plausible / rejected |
| 8 | same — any other language, or a JS/TS script without imports | free function in another file | plausible |
| 9 | bare `f()`, caller's language has an implicit receiver (Dart, Java, Kotlin, Swift, C++, C#, Scala) | method in the same scope as `P` / of another type | strong / weak |
| 10 | bare `f()`, any other language (Rust, Python, JS/TS, Go) | method | rejected |
| 11 | constructor call `Foo(…)`, `new Foo(…)`, `m.Foo(…)`: `name` equals `T`'s innermost scope name and `T` is a constructor | graded as a bare call (rows 3–8) or a module call (rows 20–21) to a free function `Foo` defined where the type is | as there |
| 12 | path call whose last segment is a path keyword: `self::f()` / `super::f()` / `crate::f()` | free function, same file / other file | strong / plausible |
| 13 | same | method | rejected |
| 14 | self-like receiver: `self.f()` / `this.f()` / `cls.f()` by member access, or `Self::f()` by path | method in the same scope as `P` | strong |
| 15 | self-like receiver, or `super.f()` / `super().f()` | method of a (transitive) supertype of `P`'s type | strong |
| 16 | self-like receiver | `T`'s innermost scope is `P`'s qualifier (a default method of the trait `P` implements) | plausible |
| 17 | self-like receiver | `T`'s qualifier is `P`'s innermost scope (an implementation of the trait whose default method `P` is), or `T`'s innermost scope is a parsed trait / interface | weak |
| 18 | self-like receiver or `super` | anything else | rejected |
| 19 | `X.f()` / `X::f()` / `m::f()` where the last segment equals `T`'s innermost scope name (a type, an inline module, or a JS object such as `app.init = function`) | any | strong |
| 20 | `m.f()` / `m::f()` where the receiver's first segment is an import of `P`'s file (and not a parameter or local of `P`): the receiver names the module `source` + remaining segments | free function whose file matches that module: exact / near / not at all | strong / weak / rejected |
| 21 | `m.f()` / `m::f()` where the last segment equals a module name of `T`'s file, and the receiver can be a module without being imported: reached by path in languages with a path syntax (Rust, C++); in Dart and languages without import records, not a parameter or local of `P`. Never in Go, Python and JS/TS, where a module is only reachable through an import | free function | strong |
| 22 | `Tr::f(x)` where the last segment equals `T`'s qualifier (trait-qualified call; which implementation runs depends on the type of `x`) | method: `Tr` is a universal trait (`Default`, `Clone`, `From`, `Into`, `Display`, `Iterator`, …) implemented for another type than `P`'s / anything else | rejected / weak |
| 23 | any other receiver that **names a type or namespace**: reached through a path (`mem::swap()`, `Vec::new()`), or its last segment starts with an upper-case letter (`Foo.f()`) | any | rejected |
| 24 | a literal receiver (`"x".f()`, `[1, 2].f()`, `1.f()`) | any | rejected |
| 25 | **typed receiver**: a single identifier `x` bound with declared types `Ty, A, B…` (`x: Ty<A, B>`), or a constructed receiver of type `Ty` | method whose innermost scope is `Ty` | strong |
| 26 | typed receiver | method whose innermost scope is a supertype of `Ty`, or one of the type arguments `A, B…` (`Arc<Foo>`, `Box<dyn Tr>`) | plausible |
| 27 | typed receiver | method whose qualifier is `Ty` (an implementation of the trait `x` is declared as), or whose type has `Ty` as a supertype (an override) | weak |
| 28 | typed receiver | anything else | rejected |
| 29 | **untyped receiver** (`a.b.f()`, `g().f()`, an untyped local or field): the last segment, lower-cased and with `_` removed, equals `T`'s innermost scope name treated the same way (`parser.parse()` → `Parser::parse`, `self.http_client.get()` → `HttpClient::get`) | method | plausible |
| 30 | untyped receiver whose last segment has name affinity with `T`'s innermost scope name | method | weak |
| 31 | untyped receiver, and `T`'s name is **distinctive**: two or more words (`use_middleware`, `findCaseInsensitivePath`), `T` implements no trait (no qualifier), and the name is not a universal protocol method (`to_string`, `toString`, `to_owned`, `as_ref`, `is_empty`, `hashCode`, `valueOf`, …) | method | weak |
| 32 | untyped receiver | anything else, including every free function | rejected |

Rows 14–18 and 25–31 never match a method without a scope (a member of an
anonymous object literal): nothing names the object it belongs to.

**Where a type comes from.** Type names are compared by their simple name,
but the caller's file also says where a type lives, and a candidate in the
wrong place is rejected whatever rows 19 and 25–27 say:

- a type name that `P`'s file imports by name (`from werkzeug.wrappers import
  Response`, `import {ZodType} from './types'`, `use crate::app::App`) is the
  type of that module: a candidate whose own type has that name — row 19
  (`Response.f()`) and row 25 (`x: Response`) — must be in a file that matches
  the import (exact or near). A same-named type elsewhere is a different type;
- a type written with a qualifier that is an import of `P`'s file (`fs
  http.FileSystem`, `x: mod.Type`) must match that import (exact or near);
- in Go an unqualified type is a type of `P`'s own package, so the candidate
  must be in the same package;
- a Rust path qualifier (`x: fs::File`) must be a path keyword, a module name
  of the candidate's file, one of its enclosing scopes, or a directory of its
  path.

**Nearest definer.** For self-like, `super` and typed receivers the lookup
follows inheritance the way the language does. Starting at the receiver's
type (for `super`, at its supertypes) and going up one level of parsed
supertypes at a time, the first level at which a parsed type defines a method
called `name` — changed or not — decides: candidates defined at that level
keep their grade, candidates further up are rejected, and when the definition
found there is unchanged the call targets unchanged code, so every candidate
at or above that level is rejected. Overrides below the receiver's type (rows
17 and 27) are not affected. Within one type, a method the type defines
itself wins over a trait implementation of the same name (`App::get` over
`<App as Testable>::get`).

The "module names" of a block are its file stem and its parent directory name
(`util.rs`, `util/mod.rs`, `util/index.ts`). "Same scope as `P`" means equal,
non-empty scope lists. A receiver that normalises to nothing nameable
(`(a + b).f()`, `xs[0].f()`) is an untyped receiver without a name: only row
31 can match it.

In the implicit-receiver languages a same-scope method shadows a free
function of the same name: when row 9 grades some candidate strong, the free
functions of rows 3–8 are dropped.

Selection: rejected candidates are dropped; the best non-empty grade wins.
Ties within a grade are narrowed by locality (same file, else same directory).
More than three remaining `weak` candidates means the name is too generic and
the call is left unresolved. An edge is `resolved` when it has exactly one
strong/plausible target, otherwise `ambiguous` (drawn dimmed, marked `?`).

Calls on the **base** side are only used to attach `removed` blocks to the
blocks that used to call them; they are resolved with the base side's
definitions, imports and bindings.

**Why these rows.** The table was measured twice on Thruster, gin, flask,
express and zod (15 commit ranges, edges read against the source). The first
version graded every `x.f()` on a value of unknown type as weak: resolved
edges were right in 96 of 96 samples, but only 33 of 94 ambiguous edges
were — the rest were `HashMap::get`, `.into()`, `.clone()`, `os.environ.get`
and the like landing on whichever changed method shared the name. Declared
types and name evidence (rows 24–32) removed 54 of the 56 wrong ones. The
second measurement then went looking for wrong *resolved* edges and found 23,
nearly all of three kinds: a bare call landing on a same-named function in an
unrelated file while the real target was an unchanged function of the
caller's own file, an import from a package, or the caller itself; code
inside Rust macros read as calls; and a package qualifier being ignored
(`http.FileSystem` taken for the repository's own `FileSystem`). Rows 1 and
4–8, import matching, the rules on where a type comes from and the nearest
definer exist because of those.

A third measurement confirmed those fixes (22 of the 23 gone) and caught a
mistake made along the way: grading a near import match as plausible linked
`z.record()` to an unexported helper that happened to be called `record`, and
made every `test("string", …)` a target of `z.string()`. Hence near is weak,
test cases are never candidates, and unexported definitions are out of reach.

In the last measurement, 203 resolved edges read against the source in the
15 ranges were all correct (173 carried over from earlier rounds, 30 drawn at
random), and of 63 ambiguous edges 60 were correct, 2 trivially so and 1
wrong. (The Rust macro rule above was added afterwards; it changed one range
only, adding 26 guessed edges and making 14 guessed ones firm, all to macros
the measurement had already listed as the correct targets.) What remains is mostly under-grading: a name re-exported by a package
(`from flask import Flask`, defined in `flask/app.py`) is only a near match,
so those correct edges are drawn as guesses. Following re-exports through the
file that makes them would settle both that and the remaining false
candidates (§4).

Both failure modes are benign: a missed edge leaves the callee as its own
root, a wrong edge shows it under an extra parent — it is still reviewed.
The resolver is one strategy object and can later be replaced by something
type-aware (LSP, SCIP) without touching the rest.

### 1.3 Forest construction

Callable blocks are split into **code** and **tests** (`isTest`: tests,
benchmarks, examples and fixtures), so that production entry points lead and
a test or an example never becomes the parent under which production code is
first shown. The section is labelled **Tests & examples**.

Over the code blocks and the edges between them (self-edges dropped, at most
one edge per pair):

1. Tarjan SCCs. A root SCC has no incoming edge from another SCC; its entry
   node is its first member in file order.
2. Roots are ordered by the number of blocks reachable from them (largest tree
   first), then path, then line.
3. Depth-first expansion with children in call-site order. A block is expanded
   only once in the whole forest: later occurrences are `repeat` leaves that
   jump to the first; an occurrence that is its own ancestor is a `cycle` leaf.

Then the same over the test blocks, with roots taken from the edges between
tests, and expansion following **every** edge: a code block reached from a
test is a `repeat` leaf pointing at its place in the call trees.

`container` blocks are listed flat under **Types & declarations**, `fileScope`
and `file` blocks under **Other changes**.

### 1.4 Block diffs

The diff pane shows, per block:

- callable: the **whole function** at head with removed lines interleaved, so
  the change is read in context (the UI collapses long unchanged runs);
- container / fileScope: only the changed lines the block owns, with three
  lines of context and gap markers;
- file: the plain hunks.

Each row records whether it lies inside a hunk of the file diff, because
GitHub only accepts line comments on such lines.

## 2. Architecture

```
app/                      Flutter desktop app (macOS, Linux, Windows)
packages/
  ygg_core/               Pure Dart. Model + engine. No Flutter, no I/O.
  ygg_treesitter/         Dart FFI + build hook. tree-sitter → symbols, highlights.
  ygg_sources/            Pure Dart. GitHub, Entire and local Git.
docs/DESIGN.md
```

```
 ChangeSource ──files()/read()──▶ ┌───────────────┐
 (GitHub | Entire | local git)    │  ygg_core      │──▶ ReviewAnalysis ──▶ app
 SyntaxAnalyzer ──symbols()─────▶ │  analyzeChange │     (graph, forest,
 (ygg_treesitter)                 │  Set()         │      block diffs)
                                  └───────────────┘
 ReviewBackend ◀──submit()/reply()/listComments()────────────────────── app
 (GitHub | Entire)
```

`package:ygg_core/model.dart` is the contract between packages: plain
immutable data types plus three interfaces — `ChangeSource`, `SyntaxAnalyzer`,
`ReviewBackend`. The engine depends only on the interfaces, so it is unit
tested with fakes, and the app can be driven by a local git repository with no
network at all.

### 2.1 `ygg_core` — engine

- `package:ygg_core/diff.dart` — `parsePatch` / `parseGitDiff`: unified diff → `FileChange` / `Hunk` /
  `DiffLine` with explicit line numbers (handles renames, binary, quoted
  paths, "no newline at end of file").
- `diffLines`: Myers line diff, used when a host does not return a patch.
- `attributeChanges`, `resolveCalls`, `buildForest`, `buildBlockDiff`:
  sections 1.1–1.4.
- `analyzeChangeSet(source, analyzer, onProgress)`: orchestrates everything,
  reading and parsing files with bounded concurrency, and never fails on a
  single bad file (it degrades that file to a `file` block and records a
  warning).

### 2.2 `ygg_treesitter` — syntax

Tree-sitter is C. We compile the runtime and the grammars from source with a
**Dart build hook** (`hook/build.dart`, `package:native_toolchain_c`) into one
native code asset. This needs only a C compiler — which every Flutter desktop
toolchain already has — and works unchanged for `dart test`, `flutter test`
and `flutter build` on every native platform. No Rust, no prebuilt binaries.

Grammar sources are large generated C files, so they are **pinned, not
committed**: `tool/fetch_grammars.dart` shallow-clones the versions listed in
`grammars.json` into `third_party/` (git-ignored).

A small C shim (`src/ygg_ts.c`) keeps the FFI surface tiny and chatty-free:
one call parses a buffer and runs a query, returning all captures as a flat
`uint32` array. Dart never touches `TSNode` structs.

Per language we ship two query files:

- `symbols.scm` — our own query (not upstream `tags.scm`) capturing
  definitions with their kind, name, extent and supertypes; calls with their
  name and receiver; bindings (parameters, locals, receivers) with their
  declared types; and imports;
- `highlights.scm` — the grammar's upstream highlight query.

Scope chains (`Foo::bar`), Go receivers, Rust `impl` targets and `use`
trees, leading doc comments, TypeScript overload signatures and UTF-8 →
UTF-16 column conversion are handled in Dart.

Supported in v1: Rust, Python, JavaScript, TypeScript, TSX, Go, Dart. Adding a
language is one `grammars.json` entry, two query files and a table row.

### 2.3 `ygg_sources` — GitHub, Entire and Git

**Auth** (`AuthController`). The desktop app tries the OS keyring first,
then `gh auth token --hostname github.com`. The CLI manages its own token.
The sign-in dialog offers the CLI, OAuth device flow and a personal access
token. The default OAuth client ID is public and can be overridden with
`--dart-define=YGG_GITHUB_CLIENT_ID=…`. The device flow needs no client
secret or redirect server.

Yggdrasil stores a browser access token and its rotating refresh token in
the same keyring item. A refresh updates both the active review backend
and the credentials used to load the next diff. A rejected refresh at
startup falls through to the CLI. During a review, the user chooses the
next account explicitly.

**`GitHubChangeSource`** (REST v3):

- PR metadata, then `compare/{base}...{head}` for the **merge base** — base
  file contents and LEFT-side line numbers refer to the merge base, not the tip
  of the base branch;
- `pulls/{n}/files` (paginated) for patches;
- `contents/{path}?ref={sha}` (raw) for file text.

**`LocalGitChangeSource`**: `git merge-base`, `git diff`, `git show` in a local
clone. Used for (a) reviewing two local refs offline and (b) the fast path for
PRs when a clone is available: the PR head is fetched into
`refs/yggdrasil/pr/<n>` and all file I/O is local, only metadata and comments
use the API.

**`GitHubReviewBackend`**:

- `listComments` — existing review threads, shown inline;
- `submit` — `POST pulls/{n}/reviews` with `commit_id`, `event`
  (`COMMENT` / `APPROVE` / `REQUEST_CHANGES`), body and all draft comments
  (`path`, `line`, `side`, `start_line`, `start_side`) in one request;
- `reply` — `POST pulls/{n}/comments/{id}/replies`.

**Entire** uses a separate sign-in. The installed CLI returns the account,
project catalog and a short-lived credential. Each operation derives its
regional HTTPS host from the catalog's processing cell and refuses redirects.
The app gets Trail membership from that region and verifies the project,
repository and Change before accessing code. The Trail list and lookup use
the API because CLI Trail commands probe the local Git worktree even for a
remote URL. macOS sandboxed apps may be unable to run that probe.

- `EntireChangeSource` pins the saved merge base and head. For mirrors
  without a recorded base it resolves the merge base against the reviewed
  head. The Git diff and raw file endpoints use these immutable revisions.
- `EntireReviewBackend` maps opaque comment IDs to local thread handles.
  Current findings with line locations attach to the head side. The threads
  dialog also includes comments without a current line. Replies use the
  discussion ID returned with each root comment.
- A review starts on the inspected head and publishes an atomic comment
  batch. A decision uses a separate request with `expected_head_sha`. The
  session retires confirmed inline drafts if this second request fails.
  No write is automatically retried or copied to a mirrored GitHub PR.

### 2.4 `app` — UI

State is plain `ChangeNotifier` controllers; no state-management dependency.
Widgets come from `package:material_ui` (Material left the Flutter SDK in 3.47;
`package:flutter/material.dart` is deprecated and its types are distinct).

```
┌───────────────────────────────────────────────────────────────────────────┐
│ ← owner/repo #123  Title                       3 drafts  [ Finish review ]│
├────────────────────────┬──────────────────────────────────────────────────┤
│ Filter…         12/40 ✓│ ƒ Server::handle_request     src/server.rs:120   │
│ CALL TREES             │ called by  main ›     calls  parse ›  route ›    │
│ ▾ ƒ main         +12 −3│──────────────────────────────────────────────────│
│   ▾ ƒ Server::run      │ 120 120    fn handle_request(&self, req: Req) {  │
│     ▸ ƒ handle_request │ 121      -     let r = parse(req);               │
│     ƒ shutdown  ↺      │     121  +     let r = parse(req)?;              │
│ ▸ ƒ cli::parse_args    │            ┌ you · draft ─────────────────────┐  │
│ TYPES & DECLARATIONS   │            │ Should this map the error?       │  │
│   ◇ struct Config      │            └──────────────────────────────────┘  │
│ OTHER CHANGES          │ 122 122        route(r)                          │
│   ▤ Cargo.toml         │                                                  │
└────────────────────────┴──────────────────────────────────────────────────┘
```

- **Home**: sign in, open a PR by URL or `owner/repo#n`, list PRs awaiting
  your review, open Entire Changes by URL or Trail, or compare two local refs.
- **Tree pane**: the forest; per node kind icon, qualified name, +/−, draft
  and thread counts, viewed check; filter box; progress.
- **Diff pane**: the block diff with tree-sitter syntax highlighting; calls to
  changed children are links; hover a line for "+", drag for a multi-line
  comment; existing threads and drafts inline; reply in place.
- **Finish review**: body + Comment / Approve / Request changes.
- **Keyboard**: `j`/`k` next/previous node, `v` toggle viewed, `c` comment.

Drafts and viewed marks are persisted per PR on disk. A viewed mark stores the
block's fingerprint, so it is cleared automatically when a push changes that
block.

## 3. Decisions and trade-offs

| Decision | Why | Cost |
|---|---|---|
| Parse only changed files | Children must themselves be changed, so every edge's endpoints are in changed files. Fast, and works through the API without a clone. | No bridging through unchanged intermediaries (`A → unchanged → B` shows two roots). See §4. |
| Call resolution by name plus syntactic evidence (definitions, imports, declared types) | Language-agnostic, zero setup, instant. | Heuristic; ambiguous edges are marked, generic names are dropped, and a call on a value of unknown type with a one-word method name (`x.get()`) is not linked. |
| C build hook rather than a Rust core | One toolchain, small FFI surface. | Grammar sources must be fetched once before the first build. |
| Our own `symbols.scm` queries | Upstream `tags.scm` lacks receivers and consistent extents. | We maintain one small query per language. |
| Drafts local until submit | One atomic `POST reviews`, works offline, no orphaned pending reviews. | Drafts are not visible on github.com until submitted. |
| Line comments only on hunk lines | GitHub rejects anything else. | Unchanged lines far from a hunk cannot be commented on directly. |
| Desktop first | Needs `git`/`gh` and a wide screen. | Mobile/web need an API-only path and a wasm parser. |

## 4. Not in v1

- Whole-repository indexing to bridge call paths through unchanged code and to
  show unchanged callers of a changed function (impact).
- Reference edges for types and constants.
- Following re-exports: reading the (usually unchanged) module an import
  names — `index.ts`, `__init__.py`, `lib.rs` — to see whether it really
  re-exports the name, instead of guessing from the directory.
- Type-aware resolution: the types of fields and of expressions
  (`self.client.get()`, `make().run()`), type aliases, generic dispatch.
- Resolving threads, suggestions, pending reviews stored on GitHub (GraphQL).
- Web and mobile targets.
