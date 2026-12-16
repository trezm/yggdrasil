# Yggdrasil

A desktop app for reviewing GitHub pull requests, Entire Changes and local
Git ranges as **call trees**.

A substantial change usually boils down to a handful of call trees: an entry
point changed, it calls helpers that also changed, and so on. Yggdrasil parses
the changed files with tree-sitter, turns every changed function into a node,
links the nodes by the calls between them and shows the result as a forest.
You read a change top-down, the way it executes, and comment and submit a
review on the service where you opened the change.

```
CALL TREES
├─ ƒ Server::handle_request      src/server.rs:41     +18 −6
│  ├─ ƒ Router::resolve          src/router.rs:88     +9  −2
│  │  └─ ƒ parse_path            src/router.rs:140    +12        [new]
│  └─ ƒ Response::not_found      src/response.rs:17   +4  −1
TESTS & EXAMPLES
├─ ƒ tests::resolves_nested      src/router.rs:201    +14        [new]
│  └─ ƒ Router::resolve          ↗ shown above
TYPES & DECLARATIONS
├─ ◇ type Route                  src/router.rs:12     +3
OTHER CHANGES
└─ ▤ Cargo.toml                                       +1  −1
```

- Every changed line belongs to exactly one node, so walking the forest
  reviews the whole change.
- A function that is reached from several places is expanded once; the other
  places link to it.
- Tests, benchmarks and examples get their own section, so production entry
  points come first.
- Edges that rest on a guess rather than on solid evidence are marked `?`.

Languages: Rust, Python, JavaScript, TypeScript, TSX, Go and Dart. Files in
other languages (and docs, config, binaries) are still shown, as plain diffs.

## Requirements

- Flutter 3.50 / Dart 3.14 or newer (the build uses Dart build hooks).
- `git` on `PATH`, and a C compiler (clang, gcc or MSVC): the tree-sitter
  runtime and grammars are compiled on the first build. Their sources are not
  vendored; the build fetches pinned, verified commits into
  `packages/ygg_treesitter/third_party/` (about 40 MB, needs network access
  once).
- Linux: `libgtk-3-dev` and `libsecret-1-dev`.
- Optional: the [GitHub CLI](https://cli.github.com) (`gh`), signed in. The
  app then needs no sign-in of its own for GitHub.
- For Entire Changes, install the [Entire CLI](https://docs.entire.com/cli-reference/auth)
  and run `entire login`. Tested with version 0.12.2.

## Run

```sh
cd app
flutter run -d linux            # or macos / windows
flutter build linux --release   # build/linux/x64/release/bundle/yggdrasil
```

```
yggdrasil                                   home screen
yggdrasil <pr-url | owner/repo#n>           review a pull request
yggdrasil <entire-change-url>               review an Entire Change
yggdrasil <pr-url> --repo <clone>           …reading files from a local clone
yggdrasil --repo <path> [--base <rev>] [--head <rev>]
                                            review a local range
yggdrasil --sample                          built-in demo review
```

With a local clone the file contents come from git instead of the GitHub API,
which is faster and avoids rate limits on big pull requests.

### Signing in to GitHub

Local ranges need no account. For pull requests the app looks for a token in
this order:

1. a sign-in saved earlier in the system keyring,
2. the GitHub CLI (`gh auth token`),
3. what you choose in the sign-in dialog: the GitHub CLI, a personal access
   token, or the OAuth device flow ("sign in with browser").

To pick up a different account after `gh auth switch`, open the account menu
and choose **Switch account… → Use gh login**. With CLI sign-in, Yggdrasil
reads the active github.com token on each launch and leaves credential storage to
the CLI. Signing out of Yggdrasil leaves the CLI signed in.

On macOS, the sandbox permits outgoing connections, user-selected files and
read-only access to the standard Homebrew and MacPorts `gh` installations
and the CLI's config files in `~/.config/gh`. If Finder's `PATH` omits
`gh`, Yggdrasil also checks `/opt/homebrew/bin`, `/usr/local/bin` and
`/opt/local/bin`. To check the CLI account, run
`gh auth status --hostname github.com`.

**Sign in with browser** uses Yggdrasil's public GitHub OAuth client ID.
Enter the code shown in the app at [github.com/login/device](https://github.com/login/device).
GitHub may require separate organization approval for private repositories.
If your CLI already has access, use **Use gh login**. The browser flow stores
expiring credentials together in the system keyring and renews them automatically.

For a separate build, override the public client ID with one from an OAuth
app with device flow enabled. No client secret is needed.

```sh
flutter build linux --release --dart-define=YGG_GITHUB_CLIENT_ID=<client id>
```

An explicit empty override disables browser sign-in. For private pull
requests the browser flow and classic tokens use the `repo` scope. For a
fine-grained token, select the repositories to review and grant **Contents**
read access and **Pull requests** read and write access to submit reviews.

### Reviewing Entire Changes

Open **Entire Changes** on the home screen to see open Changes grouped by
Trail. You can also paste a Change or Trail link into **Open a review**.
For example, `https://entire.com/et/acme/-/trails/7/changes/api/12`
opens Change #12 in the api repository. Paste the link up to `/trails/7`
to choose among its linked Changes. Each repository has its own call tree,
drafts, viewed marks and review.

Yggdrasil uses your active Entire CLI account. Native repositories and
GitHub mirrors both load directly from Entire without a local checkout.
Open the comments button in the review toolbar to see discussions and
agent findings, filter to agent findings, or jump to the corresponding function.
Outdated and file-level findings stay in that list. New inline comments
can target a line or range on the new side of a diff hunk.
When you submit, Yggdrasil includes the selected code from the reviewed
revision so Entire can anchor each comment. Choose a nonblank line or a
continuous range that includes code.

**Finish review** posts to Entire, including for GitHub mirrors. Open the
GitHub PR separately to review it on GitHub. Entire publishes inline comments
before recording an approval or change request. If the decision fails,
the summary stays in drafts and confirmed comments leave the queue.
You can still choose **Comment** on a draft or an already approved revision.

If the inbox cannot connect, run `entire auth status` and refresh.
On macOS the app also looks for `entire` in `~/.local/bin` and Homebrew.
It reads the CLI configuration and allows the CLI to use its context lock.
After changing your CLI account, reopen the Change.

### Reviewing

- The forest is on the left and the selected node's diff is on the right.
  **Unified** interleaves removed and added lines. **Side by side** aligns
  the old and new versions and scrolls them together. The layout stays
  selected as you move between nodes in the same review.
  "Called by" and "Calls" chips above the diff jump along the edges.
- **Expand up** and **Expand down** reveal 10 lines at a time from the
  corresponding edge of the visible code. Click the hidden line count to
  show the entire gap. **Reset context** restores the original view.
  Surrounding code outside the selected block is read-only and appears
  only when available in the reviewed revision.
- Hover a line and click the **+** in the gutter to comment. Drag from a
  **+**, or Shift-click a second one, to comment on a range. Ctrl/Cmd+Enter
  adds the comment, Esc cancels. On a pull request only the lines GitHub
  accepts comments on offer a **+** (lines inside a diff hunk). A local review
  accepts comments on every line in the selected block. In side-by-side
  mode, use the **After** column to comment on unchanged lines.
- Comments are drafts until you submit the review as a comment, an approval
  or a change request. Existing review threads are shown in place and can be
  answered.
- A local review has no one to submit to: **Export** turns the drafts into
  Markdown, copied to the clipboard or saved to a file.
- Mark nodes as viewed. Viewed marks and drafts are saved locally and survive
  restarts. After a reload (`r`) a mark is kept only if that node's diff is
  unchanged; a draft whose line no longer exists is flagged and left out of
  the review instead of being sent to the wrong place.

| Key | |
|---|---|
| `j` / `k` | next / previous node |
| `↑` `↓` `←` `→` | move in the forest, collapse and expand |
| `v` | toggle viewed and move on |
| `/` | filter the forest |
| `r` | reload |

## Command line

The same analysis as text or JSON, useful for scripts and for checking what
the app will show:

```sh
cd packages/ygg_cli
dart run bin/ygg.dart tree --repo ~/src/project main feature   # local range
dart run bin/ygg.dart tree --pr owner/repo#123 --edges --stats
dart run bin/ygg.dart tree --entire https://entire.com/et/acme/-/trails/7/changes/api/12 --stats
dart run bin/ygg.dart tree --json                              # machine-readable
```

For a standalone program, `dart build cli -o <dir>` produces
`<dir>/bundle/bin/ygg`; ship the whole `bundle/` directory, because the
tree-sitter library lives next to the executable in `bundle/lib/`.

For pull requests the CLI reads the token the way `gh` does: `GH_TOKEN` or
`GITHUB_TOKEN` for github.com, `GH_ENTERPRISE_TOKEN` or
`GITHUB_ENTERPRISE_TOKEN` for a GitHub Enterprise Server host, else `gh auth
token`.

## How it works

1. **Change set.** The engine compares the merge base with the reviewed head.
   It reads from GitHub, Entire or a local Git repository.
2. **Parse** the base and head versions of every changed file with
   tree-sitter. One query per language yields definitions, calls, imports,
   local variable bindings with their declared types, and supertypes.
3. **Attribute** every changed line to one block: the outermost function that
   contains it, else the innermost type/impl/module, else a top-level
   declaration, else the file.
4. **Resolve calls** between changed functions by name plus evidence: what
   the caller's file defines and imports, declared types of receivers,
   inheritance, scopes and naming conventions. An import counts both ways: it
   links a call to the module it names, and it rules out a same-named function
   somewhere else. There is no type checker, so an edge is either *resolved*
   (solid evidence, one target) or *ambiguous* (marked `?`).
5. **Build the forest**: strongly connected components, roots ordered by the
   size of their tree, every block expanded once.

The full design, including the resolution table, is in
[docs/DESIGN.md](docs/DESIGN.md).

## Repository layout

| Path | What |
|---|---|
| `app/` | Flutter desktop app (Linux, macOS, Windows) |
| `packages/ygg_core/` | Pure-Dart model and analysis engine |
| `packages/ygg_treesitter/` | tree-sitter runtime and grammars via a build hook, symbol and highlight queries |
| `packages/ygg_sources/` | GitHub and Entire clients, sign-in, local git |
| `packages/ygg_cli/` | `ygg` command-line tool |
| `docs/DESIGN.md` | Design and trade-offs |

Each package has its own tests: `dart test` in the packages, `flutter test` in
`app/`.

## Accuracy and limitations

Call resolution is syntactic: there is no type checker behind it. It was
measured on 15 commit ranges of five open-source projects (Rust, Go, Python,
JavaScript, TypeScript) by reading edges against the source. In the last
measurement all 203 resolved edges that were read were correct, and 60 of 63
ambiguous (`?`) edges were. The resolver prefers leaving an edge out, or
marking it `?`, over drawing a wrong one. What that costs:

- A call on a value whose type is not declared and whose name says nothing
  (`x.run()`, `self.client.get()`), dynamic dispatch and callbacks passed by
  name are not linked. The callee then shows up as its own root rather than
  under its caller. It is still in the forest and still reviewed.
- A name that a package re-exports (`from flask import Flask`, `import * as z
  from "zod"`) is linked as a guess (`?`): the file that does the re-exporting
  is usually unchanged, and only changed files are parsed.
- For the same reason, a changed function that is reached only through an
  unchanged intermediary is a separate root.
- Test-support modules (`testing.rs`, `test_helpers.go`) count as tests, even
  when they are part of the public API.

Other limits:

- For GitHub, pull requests on GitHub Enterprise hosts are refused by
  the app (the command-line tool accepts them). Resolving review threads and
  suggestions are not supported.
- Live macOS checks covered CLI sign-in, review requests, private pull
  request loading and public-profile device sign-in with token renewal.
  Entire checks covered the inbox, native and mirrored Changes, and existing findings.
  Tests for submitting reviews and replying to comments use a fake API.
- The Windows build has not been verified.
