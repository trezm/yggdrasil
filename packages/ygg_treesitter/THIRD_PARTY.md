# Third-party code

The tree-sitter runtime and grammars are fetched (not committed) into
`third_party/` by `tool/fetch_grammars.dart` at the commits pinned in
`grammars.json`; each fetched directory contains the project's `LICENSE`. They
are compiled into this package's native library.

The `highlights.scm` files in `queries/` contain upstream query files. Each
section is marked `; ==== <grammar>:<path> (<repo> <ref>, <commit>)` and is
byte-for-byte the upstream file (a test checks this), except where the file
header lists a local change (section order; Go's identifier block moved).

| Component | Repository | Pinned | Licence |
|---|---|---|---|
| tree-sitter runtime | https://github.com/tree-sitter/tree-sitter | v0.27.2 (`3fb7be4`) | MIT, Copyright (c) 2018 Max Brunsfeld |
| tree-sitter-rust | https://github.com/tree-sitter/tree-sitter-rust | v0.24.2 (`77a3747`) | MIT, Copyright (c) 2017 Maxim Sokolov |
| tree-sitter-python | https://github.com/tree-sitter/tree-sitter-python | v0.25.0 (`293fdc0`) | MIT, Copyright (c) 2016 Max Brunsfeld |
| tree-sitter-javascript | https://github.com/tree-sitter/tree-sitter-javascript | v0.25.0 (`44c892e`) | MIT, Copyright (c) 2014 Max Brunsfeld |
| tree-sitter-typescript | https://github.com/tree-sitter/tree-sitter-typescript | v0.23.2 (`f975a62`) | MIT, Copyright (c) 2017 Max Brunsfeld |
| tree-sitter-go | https://github.com/tree-sitter/tree-sitter-go | v0.25.0 (`1547678`) | MIT, Copyright (c) 2014 Max Brunsfeld |
| tree-sitter-dart | https://github.com/UserNobody14/tree-sitter-dart | `0038280` | MIT, Copyright (c) 2020-2023 UserNobody14 and others |

Applications that ship this package must reproduce these MIT notices.
