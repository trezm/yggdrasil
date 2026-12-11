/// A hand-built, internally consistent review of a small Rust + TypeScript
/// pull request, used by tests and as the app's demo mode.
///
/// It contains three call trees (the largest five levels deep), a diamond
/// that produces a `repeat` node, mutual recursion that produces a `cycle`
/// node, an ambiguous edge, a removed function, container, file-scope and
/// whole-file blocks, a binary file, a long function with unchanged runs, and
/// existing review threads (one with replies, one multi-line, one on the base
/// side, one outdated).
library;

import 'package:ygg_core/model.dart';

import 'sample_builder.dart';
import 'sample_highlighter.dart';
import 'sample_sources.dart';

/// The sample review: the analysis plus what a session would add to it.
final class SampleReview {
  const SampleReview({
    required this.analysis,
    required this.comments,
    required this.drafts,
    required this.baseHighlights,
    required this.headHighlights,
  });

  final ReviewAnalysis analysis;

  /// Existing review comments, oldest first.
  final List<ReviewComment> comments;

  /// Pending comments of the current reviewer.
  final List<DraftComment> drafts;

  /// Highlights by path, per side. Absent for unsupported files.
  final Map<String, FileHighlights> baseHighlights;
  final Map<String, FileHighlights> headHighlights;

  ChangeGraph get graph => analysis.graph;

  /// The block with [id]; throws when there is none.
  ChangeBlock block(String id) => analysis.graph.blocks[id]!;

  /// The diff of block [id]; throws when there is none.
  BlockDiff diff(String id) => analysis.diffs[id]!;
}

const _rs = BlockKind.callable;

/// The sample's definitions. Ids are `<path>#<qualifiedName>`.
const _defs = [
  SampleDefSpec(
    'src/main.rs',
    'main',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'fn main()',
  ),
  SampleDefSpec(
    'src/config.rs',
    'load',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'pub fn load(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/config.rs',
    'parse_value',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'fn parse_value(',
  ),
  SampleDefSpec(
    'src/config.rs',
    'parse_array',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'fn parse_array(',
  ),
  SampleDefSpec(
    'src/auth.rs',
    'authorize',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'pub fn authorize(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/auth.rs',
    'validate_header',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'pub fn validate_header(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/parse.rs',
    'parse_request',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'pub fn parse_request(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/parse.rs',
    'parse_headers',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'fn parse_headers(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'Server',
    kind: BlockKind.container,
    symbolKind: SymbolKind.type,
    anchor: 'pub struct Server {',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'run',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['Server'],
    anchor: 'pub fn run(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'handle_request',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['Server'],
    anchor: 'fn handle_request(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'route',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['Server'],
    anchor: 'fn route(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'shutdown',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['Server'],
    anchor: 'fn shutdown(',
  ),
  SampleDefSpec(
    'src/server.rs',
    'legacy_dispatch',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'fn legacy_dispatch(',
  ),
  SampleDefSpec(
    'src/server.rs',
    'tests',
    kind: BlockKind.container,
    symbolKind: SymbolKind.module,
    anchor: 'mod tests {',
    leading: 1,
  ),
  SampleDefSpec(
    'src/server.rs',
    'slow_requests_time_out',
    kind: _rs,
    symbolKind: SymbolKind.function,
    scope: ['tests'],
    anchor: 'fn slow_requests_time_out(',
    leading: 1,
  ),
  SampleDefSpec(
    'src/static_files.rs',
    'handle',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['StaticFiles'],
    anchor: 'pub fn handle(',
    leading: 1,
  ),
  SampleDefSpec(
    'web/src/api/client.ts',
    'fetchJson',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['ApiClient'],
    separator: '.',
    anchor: 'async fetchJson',
  ),
  SampleDefSpec(
    'web/src/api/client.ts',
    'withTimeout',
    kind: _rs,
    symbolKind: SymbolKind.method,
    scope: ['ApiClient'],
    separator: '.',
    anchor: 'private withTimeout',
  ),
  SampleDefSpec(
    'web/src/api/client.ts',
    'retry',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'async function retry',
  ),
  SampleDefSpec(
    'web/src/api/types.ts',
    'RequestOptions',
    kind: BlockKind.container,
    symbolKind: SymbolKind.interface,
    anchor: 'export interface RequestOptions',
  ),
  SampleDefSpec(
    'web/src/views/requests.ts',
    'renderRequests',
    kind: _rs,
    symbolKind: SymbolKind.function,
    anchor: 'export async function renderRequests',
  ),
];

const _main = 'src/main.rs#main';
const _load = 'src/config.rs#load';
const _value = 'src/config.rs#parse_value';
const _array = 'src/config.rs#parse_array';
const _authorize = 'src/auth.rs#authorize';
const _validate = 'src/auth.rs#validate_header';
const _request = 'src/parse.rs#parse_request';
const _headers = 'src/parse.rs#parse_headers';
const _run = 'src/server.rs#Server::run';
const _handle = 'src/server.rs#Server::handle_request';
const _route = 'src/server.rs#Server::route';
const _shutdown = 'src/server.rs#Server::shutdown';
const _legacy = 'src/server.rs#legacy_dispatch';
const _test = 'src/server.rs#tests::slow_requests_time_out';
const _static = 'src/static_files.rs#StaticFiles::handle';
const _fetch = 'web/src/api/client.ts#ApiClient.fetchJson';
const _timeout = 'web/src/api/client.ts#ApiClient.withTimeout';
const _retry = 'web/src/api/client.ts#retry';
const _render = 'web/src/views/requests.ts#renderRequests';

const _edges = [
  SampleEdgeSpec(_main, _load, 'load'),
  SampleEdgeSpec(_main, _run, 'run'),
  SampleEdgeSpec(_load, _value, 'parse_value'),
  SampleEdgeSpec(_value, _array, 'parse_array'),
  SampleEdgeSpec(_array, _value, 'parse_value'),
  SampleEdgeSpec(_run, _handle, 'handle_request'),
  SampleEdgeSpec(_run, _shutdown, 'shutdown'),
  SampleEdgeSpec(_handle, _request, 'parse_request'),
  SampleEdgeSpec(_handle, _route, 'route'),
  SampleEdgeSpec(_handle, _legacy, 'legacy_dispatch'),
  SampleEdgeSpec(_request, _headers, 'parse_headers'),
  SampleEdgeSpec(_headers, _validate, 'validate_header'),
  SampleEdgeSpec(_route, _authorize, 'authorize'),
  SampleEdgeSpec(
    _route,
    _static,
    'handle',
    confidence: EdgeConfidence.ambiguous,
  ),
  SampleEdgeSpec(_authorize, _validate, 'validate_header'),
  SampleEdgeSpec(_test, _handle, 'handle_request'),
  SampleEdgeSpec(_render, _fetch, 'fetchJson'),
  SampleEdgeSpec(_fetch, _retry, 'retry'),
  SampleEdgeSpec(_fetch, _timeout, 'withTimeout'),
];

const _jlee = ReviewUser(login: 'jlee');
const _mara = ReviewUser(
  login: 'mara-k',
  avatarUrl: 'https://avatars.example.invalid/u/4242',
);
const _author = ReviewUser(login: 'alice-dev');

/// Builds the sample review. Cheap enough to call per test.
SampleReview buildSampleReview() {
  final builder = SampleBuilder(sampleFiles);
  final build = builder.build(
    defs: _defs,
    edges: _edges,
    roots: const [_main, _test, _render],
  );
  final analysis = ReviewAnalysis(
    info: const ChangeSetInfo(
      title: 'server: request timeouts and structured errors',
      description:
          'Adds a per-request timeout, replaces panics in the '
          'request path with `HttpError`, and retries dashboard requests.',
      author: 'alice-dev',
      baseLabel: 'main',
      headLabel: 'feature/timeouts',
      baseSha: '3f9c2e1a7b4d5c6e8f9a0b1c2d3e4f5a6b7c8d9e',
      headSha: 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678',
      url: 'https://github.com/example/tinyhttp/pull/231',
      pullRequest: PullRequestRef(
        owner: 'example',
        repo: 'tinyhttp',
        number: 231,
      ),
      state: 'open',
    ),
    files: build.files,
    graph: build.graph,
    forest: build.forest,
    diffs: build.diffs,
    texts: build.texts,
  );
  final languages = {for (final f in sampleFiles) f.path: f.language};
  return SampleReview(
    analysis: analysis,
    comments: _comments(builder),
    drafts: [
      DraftComment(
        id: 'draft-1',
        anchor: builder.anchor('src/server.rs', 'authorize(req)?;'),
        body:
            'Authorization now runs before the route lookup, so unknown '
            'paths answer 401 instead of 404. Intended?',
        blockId: _route,
        createdAt: DateTime.utc(2026, 12, 10, 9, 12),
      ),
    ],
    baseHighlights: {
      for (final MapEntry(:key, :value) in build.texts.entries)
        key: ?highlightSample(value.base, languages[key]),
    },
    headHighlights: {
      for (final MapEntry(:key, :value) in build.texts.entries)
        key: ?highlightSample(value.head, languages[key]),
    },
  );
}

List<ReviewComment> _comments(SampleBuilder b) {
  DateTime at(int day, int hour, int minute) =>
      DateTime.utc(2026, 12, day, hour, minute);
  final headers = b.anchor('src/parse.rs', 'let headers = parse_headers(');
  return [
    ReviewComment(
      id: 140,
      path: 'src/server.rs',
      author: _mara,
      createdAt: at(8, 11, 30),
      body: 'Outdated: the line this was on is gone.',
    ),
    ReviewComment(
      id: 101,
      path: 'src/parse.rs',
      anchor: headers,
      author: _jlee,
      createdAt: at(9, 14, 3),
      body:
          'Should we cap the number of headers? A client can keep sending '
          '`X-Foo: bar` lines forever and we buffer **all** of them.',
    ),
    ReviewComment(
      id: 110,
      path: 'src/server.rs',
      anchor: b.anchor(
        'src/server.rs',
        'let resp = self.route(&req)?;',
        endText: 'return Err(HttpError::Timeout',
      ),
      author: _mara,
      createdAt: at(9, 15, 40),
      body:
          'This only fires after the handler has finished, so a slow '
          'handler still holds the worker. Maybe also bound the write:\n\n'
          '```suggestion\n'
          'stream.set_write_timeout(Some(self.timeout))?;\n'
          'let resp = self.route(&req)?;\n'
          '```',
    ),
    ReviewComment(
      id: 102,
      inReplyToId: 101,
      path: 'src/parse.rs',
      anchor: headers,
      author: _author,
      createdAt: at(9, 16, 21),
      body:
          "Good catch. I'd rather do that in a follow-up — `MAX_HEADERS = "
          '100` like hyper?',
    ),
    ReviewComment(
      id: 120,
      path: 'Cargo.toml',
      anchor: b.anchor('Cargo.toml', 'log = "0.4"'),
      author: _mara,
      createdAt: at(9, 17, 2),
      body: 'Can we use `tracing` instead? The rest of the workspace does.',
    ),
    ReviewComment(
      id: 103,
      inReplyToId: 101,
      path: 'src/parse.rs',
      anchor: headers,
      author: _jlee,
      createdAt: at(10, 8, 45),
      body: 'Works for me — please open an issue and link it here.',
    ),
    ReviewComment(
      id: 130,
      path: 'src/parse.rs',
      anchor: b.anchor(
        'src/parse.rs',
        'let method = parts.next().unwrap()',
        side: DiffSide.base,
      ),
      author: _jlee,
      createdAt: at(10, 9, 1),
      body: 'Nice, this was the panic from #212.',
    ),
  ];
}
