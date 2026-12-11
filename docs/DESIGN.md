# Yggdrasil — design

Yggdrasil is a desktop code-review tool for large pull requests. Instead of
walking a PR file by file, it breaks the change into **call trees**: every
changed function is a node, and its children are the *changed* functions it
calls. A reviewer starts at the entry points of a change and reads downward,
commenting as they go, then submits one GitHub review.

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
- A block is **test code** (`isTest`) when its path looks like tests,
  benchmarks or fixtures (a `test`/`tests`/`__tests__`/`spec`/`benches`
  directory or a directory ending in `-test`/`_test`; `*_test.go`,
  `test_*.py`, `*_test.py`, `*.test.*`, `*.spec.*`, `*_test.dart`, …) or
  when one of its enclosing scopes is a module named `tests` or `test`.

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
`namespace`).

The evidence comes from three places besides the names themselves:

- **Bindings** (`FileSymbols.bindings`): the parameters, locals and receiver
  variables of `P`, plus the file-level variables of its file, with their
  declared type when the syntax shows one (`app: App`, `func (c *Context)`,
  `x = Foo()`, `let s = Server::new()`, `new Foo()`).
- **Supertypes** (`SymbolDef.supertypes`) of the parsed type definitions,
  followed transitively by simple name: base classes, implemented interfaces,
  mixins, Go embedded types.
- **Name affinity** between a receiver and a type name, for receivers whose
  type is not known: both are split into lower-case words (`app_ctx` →
  `app`,`ctx`; `BasicHyperContext` → `basic`,`hyper`,`context`). A receiver of
  one or two letters has affinity when it is the initials of the type's
  words, or the initial of its first or last word (`c` → `Context`, `rg` →
  `RouterGroup`, `w` → `responseWriter`). A longer receiver has affinity when
  each of its words abbreviates a different word of the type, in order; a
  word abbreviates another when they are equal, or it starts with the same
  letter and its letters appear in order in the other (`ctx` → `context`,
  `req` → `request`, `app_ctx` → `AppContext`, `server` → `SSLHyperServer`).

The receiver is normalised first: whitespace, leading `&`/`*`/`mut`, generic
arguments (`::<T>`, `<T>`) and trailing `(...)`/`?`/`!` are dropped, then it
is split into segments on `.`, `::`, `->` and `?.`. Each candidate is graded
by the first row that applies:

| # | Call shape | Candidate | Grade |
|---|---|---|---|
| 0 | any call from a block that is not test code | test code | rejected |
| 1 | bare `f()` where `f` is a parameter or local of `P`, or a function defined inside `P` | any | rejected |
| 2 | constructor call `Foo(…)`, `new Foo(…)`, `m.Foo(…)`: `name` equals `T`'s innermost scope name and `T` is a constructor | same file, or the receiver's last segment is a module name of `T`'s file / otherwise | strong / plausible |
| 3 | bare `f()` | free function, same file / other file | strong / plausible |
| 4 | bare `f()`, caller's language has an implicit receiver (Dart, Java, Kotlin, Swift, C++, C#, Scala) | method in the same scope as `P` / of another type | strong / weak |
| 5 | bare `f()`, any other language (Rust, Python, JS/TS, Go) | method | rejected |
| 6 | path call whose last segment is a path keyword: `self::f()` / `super::f()` / `crate::f()` | free function, same file / other file | strong / plausible |
| 7 | same | method | rejected |
| 8 | self-like receiver: `self.f()` / `this.f()` / `cls.f()` by member access, or `Self::f()` by path | method in the same scope as `P` | strong |
| 9 | self-like receiver, or `super.f()` / `super().f()` | method of a (transitive) supertype of `P`'s type | strong |
| 10 | self-like receiver | `T`'s innermost scope is `P`'s qualifier (a default method of the trait `P` implements) | plausible |
| 11 | self-like receiver | `T`'s qualifier is `P`'s innermost scope (an implementation of the trait whose default method `P` is), or `T`'s innermost scope is a parsed trait / interface | weak |
| 12 | self-like receiver or `super` | anything else | rejected |
| 13 | `X.f()` / `X::f()` / `m::f()` where the last segment equals `T`'s innermost scope name (a type, an inline module, or a JS object such as `app.init = function`) | any | strong |
| 14 | `m.f()` / `m::f()` where the last segment equals a module name of `T`'s file, and the receiver can be a module: reached by path in languages with a path syntax (Rust, C++), elsewhere not a parameter or local of `P` | free function | strong |
| 15 | `Tr::f(x)` where the last segment equals `T`'s qualifier (trait-qualified call) | method | plausible |
| 16 | any other receiver that **names a type or namespace**: reached through a path (`mem::swap()`, `Vec::new()`), or its last segment starts with an upper-case letter (`Foo.f()`) | any | rejected |
| 17 | a literal receiver (`"x".f()`, `[1, 2].f()`, `1.f()`) | any | rejected |
| 18 | **typed receiver**: a single identifier `x` bound with declared types `Ty, A, B…` (`x: Ty<A, B>`) | method whose innermost scope is `Ty` | strong |
| 19 | typed receiver | method whose innermost scope is a supertype of `Ty`, or one of the type arguments `A, B…` (`Arc<Foo>`, `Box<dyn Tr>`) | plausible |
| 20 | typed receiver | method whose qualifier is `Ty` (an implementation of the trait `x` is declared as), or whose type has `Ty` as a supertype (an override) | weak |
| 21 | typed receiver | anything else | rejected |
| 22 | **untyped receiver** (`a.b.f()`, `g().f()`, an untyped local or field): the last segment, lower-cased and with `_` removed, equals `T`'s innermost scope name treated the same way (`parser.parse()` → `Parser::parse`, `self.http_client.get()` → `HttpClient::get`) | method | plausible |
| 23 | untyped receiver whose last segment has name affinity with `T`'s innermost scope name | method | weak |
| 24 | untyped receiver, and `T`'s name is **distinctive**: two or more words (`use_middleware`, `findCaseInsensitivePath`), `T` implements no trait (no qualifier), and the name is not a universal protocol method (`to_string`, `toString`, `to_owned`, `as_ref`, `is_empty`, `hashCode`, `valueOf`, …) | method | weak |
| 25 | untyped receiver | anything else, including every free function | rejected |

Rows 8–12 and 18–24 never match a method without a scope (a member of an
anonymous object literal): nothing names the object it belongs to.

The "module names" of a block are its file stem and its parent directory name
(`util.rs`, `util/mod.rs`, `util/index.ts`, Go package directories). "Same
scope as `P`" means equal, non-empty scope lists. A receiver that normalises
to nothing nameable (`(a + b).f()`) is an untyped receiver without a name:
only row 24 can match it.

In the implicit-receiver languages a same-scope method shadows a free
function of the same name: when row 4 grades some candidate strong, the free
functions of row 3 are dropped.

Selection: rejected candidates are dropped; the best non-empty grade wins.
Ties within a grade are narrowed by locality (same file, else same directory).
More than three remaining `weak` candidates means the name is too generic and
the call is left unresolved. An edge is `resolved` when it has exactly one
strong/plausible target, otherwise `ambiguous` (drawn dimmed, marked `?`).

Calls on the **base** side are only used to attach `removed` blocks to the
blocks that used to call them.

**Why these rows.** The first version graded every `x.f()` on a value of
unknown type as weak. Measured on Thruster, gin, flask, express and zod
(15 commit ranges, 190 edges read against the source), resolved edges were
right in 96 of 96 samples, but only 33 of 94 ambiguous edges were: the rest
were `HashMap::get`, `.into()`, `.clone()`, `os.environ.get` and the like
landing on whichever changed method happened to share the name. Rows 17–25
replace that single row: a declared type decides when there is one, and
without one an edge needs evidence in the names.

Both failure modes are benign: a missed edge leaves the callee as its own
root, a wrong edge shows it under an extra parent — it is still reviewed.
The resolver is one strategy object and can later be replaced by something
type-aware (import graph, LSP, SCIP) without touching the rest.

### 1.3 Forest construction

Callable blocks are split into **code** and **tests** (`isTest`), so that
production entry points lead and a test never becomes the parent under which
production code is first shown.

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
  ygg_sources/            Pure Dart. GitHub REST + auth, local git.
docs/DESIGN.md
```

```
 ChangeSource ──files()/read()──▶ ┌───────────────┐
 (GitHub API | local git)         │  ygg_core      │──▶ ReviewAnalysis ──▶ app
 SyntaxAnalyzer ──symbols()─────▶ │  analyzeChange │     (graph, forest,
 (ygg_treesitter)                 │  Set()         │      block diffs)
                                  └───────────────┘
 ReviewBackend ◀──submit()/reply()/listComments()────────────────────── app
 (GitHub)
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
  definitions with their kind, name and extent, and calls with their name and
  receiver;
- `highlights.scm` — the grammar's upstream highlight query.

Scope chains (`Foo::bar`), Go receivers, Rust `impl` targets, leading doc
comments and UTF-8 → UTF-16 column conversion are handled in Dart.

Supported in v1: Rust, Python, JavaScript, TypeScript, TSX, Go, Dart. Adding a
language is one `grammars.json` entry, two query files and a table row.

### 2.3 `ygg_sources` — GitHub and git

**Auth** (`GitHubAuth`), tried in this order:

1. `gh auth token` — zero configuration when the GitHub CLI is logged in;
2. OAuth **device flow** — needs only a public client id
   (`--dart-define=YGG_GITHUB_CLIENT_ID=…`), no client secret, no redirect
   server; the app shows the user code and opens the verification URL;
3. a pasted personal access token.

Tokens are kept in the OS keychain.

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
  your review, or open a local repository and two refs.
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
| Name-based call resolution | Language-agnostic, zero setup, instant. | Heuristic; ambiguous edges are marked, generic names are dropped. |
| C build hook rather than a Rust core | One toolchain, small FFI surface. | Grammar sources must be fetched once before the first build. |
| Our own `symbols.scm` queries | Upstream `tags.scm` lacks receivers and consistent extents. | We maintain one small query per language. |
| Drafts local until submit | One atomic `POST reviews`, works offline, no orphaned pending reviews. | Drafts are not visible on github.com until submitted. |
| Line comments only on hunk lines | GitHub rejects anything else. | Unchanged lines far from a hunk cannot be commented on directly. |
| Desktop first | Needs `git`/`gh` and a wide screen. | Mobile/web need an API-only path and a wasm parser. |

## 4. Not in v1

- Whole-repository indexing to bridge call paths through unchanged code and to
  show unchanged callers of a changed function (impact).
- Reference edges for types and constants.
- Type-aware resolution.
- Resolving threads, suggestions, pending reviews stored on GitHub (GraphQL).
- Web and mobile targets.
