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
  contains the line; if none, the **innermost container**; if none, file scope.
  Nested functions and closures therefore fold into their outermost enclosing
  function — a change to a closure inside `foo` is a change to `foo`.
  Definitions nested inside a callable can never own a line and take no part
  in pairing.
- A definition's span includes the doc comments / attributes / decorators
  directly above it, so editing a doc comment is a change to that definition.
- Added lines are attributed through the head symbols.
- Removed lines are attributed through the base symbols, then mapped to the
  head: base and head definitions are paired by
  `(callable|container, qualifiedName, qualifier)`, i-th occurrence with i-th.
  A removed line inside a base definition that has a head counterpart belongs
  to that (modified) block; without a counterpart it belongs to a `removed`
  block for the base definition.
- A block exists only if at least one changed line is attributed to it.
- `changeType`: `added` (exists at head only), `removed` (base only),
  `modified` (both).

Files with no symbols on either side, binary files, and files without hunks
yield a single `file` block.

### 1.2 Call resolution

Tree-sitter gives syntax, not types, so resolution is by **name plus
evidence**. For a call `c` (callee `name`, optional `receiver` text) inside
caller block `P`, the candidates are all callable blocks named `name` other
than `P` — plus, for constructor calls, the constructors of the type called
`name` (`Foo(…)` / `new Foo(…)` → Python `__init__`, JS `constructor`, …).

A candidate `T` is a **method** when its kind is `method` or `constructor`,
otherwise a **free function** (this includes functions inside a `mod` or
`namespace`). Each candidate is graded by the first row that applies:

| Call shape | Candidate | Grade |
|---|---|---|
| constructor call: `name` equals `T`'s innermost scope name and `T` is a constructor | same file / other file | strong / plausible |
| bare `f()` | free function, same file / other file | strong / plausible |
| bare `f()`, caller's language has an implicit receiver (Dart, Java, Kotlin, Swift, C++, C#, Scala) | method in the same scope as `P` / of another type | strong / weak |
| bare `f()`, any other language (Rust, Python, JS/TS, Go) | method | rejected |
| path call whose last segment is a path keyword: `self::f()` / `super::f()` / `crate::f()` (Rust module-relative paths) | free function, same file / other file | strong / plausible |
| same | method | rejected |
| self-like receiver: `self.f()` / `this.f()` / `super.f()` / `cls.f()` by member access, or `Self::f()` by path | method in the same scope as `P` / of another type (inheritance, traits) | strong / weak |
| same | free function | rejected |
| `X.f()` / `X::f()` / `m::f()` where the receiver's last segment equals `T`'s innermost scope name (a type, or an inline module) | any | strong |
| `m.f()` / `m::f()` where the last segment equals a module name of `T`'s file | free function | strong |
| `Tr::f(x)` where the last segment equals `T`'s qualifier (trait-qualified call) | method | plausible |
| `v.f()` where the last segment, lower-cased and with `_` removed, equals `T`'s innermost scope name treated the same way (`parser.parse()` → `Parser::parse`, `self.http_client.get()` → `HttpClient::get`) | method | plausible |
| any other receiver that **names a type or namespace**: reached through a path (`CallRef.viaPath`, e.g. `mem::swap()`, `Vec::new()`), or its last segment starts with an upper-case letter (`Foo.f()`) | any | rejected |
| any other receiver (a value of unknown type, `x.f()`) | method / free function | weak / rejected |

"Last segment" splits the receiver on `.`, `::`, `->` and `?.` after dropping
whitespace, leading `&`/`*`/`mut` and trailing `(...)`/`?`/`!`. The "module
names" of a block are its file stem and its parent directory name
(`util.rs`, `util/mod.rs`, `util/index.ts`, Go package directories). "Same
scope as `P`" means equal, non-empty scope lists.

Selection: rejected candidates are dropped; the best non-empty grade wins.
Ties within a grade are narrowed by locality (same file, else same directory).
More than three remaining `weak` candidates means the name is too generic
(`get`, `run`, `new`, …) and the call is left unresolved. An edge is `resolved`
when it has exactly one strong/plausible target, otherwise `ambiguous` (drawn
dimmed).

Calls on the **base** side are only used to attach `removed` blocks to the
blocks that used to call them.

Both failure modes are benign: a missed edge leaves the callee as its own
root, a wrong edge shows it under an extra parent — it is still reviewed.
The resolver is one strategy object and can later be replaced by something
type-aware (import graph, LSP, SCIP) without touching the rest.

### 1.3 Forest construction

Over callable blocks and edges (self-edges dropped, at most one edge per pair):

1. Tarjan SCCs. A root SCC has no incoming edge from another SCC; its entry
   node is its first member in file order.
2. Roots are ordered by the number of blocks reachable from them (largest tree
   first), then path, then line.
3. Depth-first expansion with children in call-site order. A block is expanded
   only once in the whole forest: later occurrences are `repeat` leaves that
   jump to the first; an occurrence that is its own ancestor is a `cycle` leaf.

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
