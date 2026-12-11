import 'package:ygg_core/model.dart';

const syntheticPath = 'src/a.rs';

/// A small callable block with exact, hand-checked rows:
///
/// | row | kind    | base | head | inHunk | text         |
/// |-----|---------|------|------|--------|--------------|
/// | 0   | context | 10   | 10   | no     | fn a() {     |
/// | 1   | context | 11   | 11   | yes    | one();       |
/// | 2   | removed | 12   |      | yes    | two();       |
/// | 3   | added   |      | 12   | yes    | three();     |
/// | 4   | added   |      | 13   | yes    | four();      |
/// | 5   | context | 13   | 14   | yes    | five();      |
/// | 6   | context | 14   | 15   | no     | }            |
/// | 7   | gap (20 lines)                                |
/// | 8   | context | 35   | 36   | yes    | tail();      |
const syntheticBlock = ChangeBlock(
  id: '$syntheticPath#a',
  kind: BlockKind.callable,
  changeType: ChangeType.modified,
  path: syntheticPath,
  name: 'a',
  qualifiedName: 'a',
  symbolKind: SymbolKind.function,
  headSpan: LineSpan(10, 15),
  baseSpan: LineSpan(10, 14),
  additions: 2,
  deletions: 1,
);

const syntheticDiff = BlockDiff(
  blockId: '$syntheticPath#a',
  fingerprint: 'x',
  rows: [
    DiffRow(
      kind: DiffRowKind.context,
      text: 'fn a() {',
      baseLine: 10,
      headLine: 10,
    ),
    DiffRow(
      kind: DiffRowKind.context,
      text: '    one();',
      baseLine: 11,
      headLine: 11,
      inHunk: true,
    ),
    DiffRow(
      kind: DiffRowKind.removed,
      text: '    two();',
      baseLine: 12,
      inHunk: true,
    ),
    DiffRow(
      kind: DiffRowKind.added,
      text: '    three();',
      headLine: 12,
      inHunk: true,
    ),
    DiffRow(
      kind: DiffRowKind.added,
      text: '    four();',
      headLine: 13,
      inHunk: true,
    ),
    DiffRow(
      kind: DiffRowKind.context,
      text: '    five();',
      baseLine: 13,
      headLine: 14,
      inHunk: true,
    ),
    DiffRow(kind: DiffRowKind.context, text: '}', baseLine: 14, headLine: 15),
    DiffRow(kind: DiffRowKind.gap, hiddenLines: 20),
    DiffRow(
      kind: DiffRowKind.context,
      text: 'tail();',
      baseLine: 35,
      headLine: 36,
      inHunk: true,
    ),
  ],
);

ReviewComment comment(
  int id,
  String body, {
  int? replyTo,
  CommentAnchor? anchor,
  int minute = 0,
  String login = 'jlee',
}) => ReviewComment(
  id: id,
  inReplyToId: replyTo,
  path: syntheticPath,
  anchor: anchor,
  author: ReviewUser(login: login),
  body: body,
  createdAt: DateTime.utc(2026, 12, 10, 9, minute),
);

CommentAnchor headAnchor(int line, {int? start, DiffSide? startSide}) =>
    CommentAnchor(
      path: syntheticPath,
      side: DiffSide.head,
      line: line,
      startLine: start,
      startSide: start == null ? null : (startSide ?? DiffSide.head),
    );
