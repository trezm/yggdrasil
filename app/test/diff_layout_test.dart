import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/theme/review_colors.dart';
import 'package:yggdrasil/src/widgets/diff/code_span.dart';
import 'package:yggdrasil/src/widgets/diff/diff_layout.dart';

DiffRow _ctx(int line) => DiffRow(
  kind: DiffRowKind.context,
  text: 'c$line',
  baseLine: line,
  headLine: line,
);
DiffRow _add(int line) => DiffRow(
  kind: DiffRowKind.added,
  text: 'a$line',
  headLine: line,
  inHunk: true,
);

ReviewComment _comment(
  int id,
  int minute, {
  int? replyTo,
  CommentAnchor? anchor,
}) => ReviewComment(
  id: id,
  inReplyToId: replyTo,
  path: 'a.rs',
  anchor:
      anchor ?? const CommentAnchor(path: 'a.rs', side: DiffSide.head, line: 1),
  author: const ReviewUser(login: 'u'),
  body: '$id',
  createdAt: DateTime.utc(2026, 1, 1, 0, minute),
);

void main() {
  group('collapsibleRuns', () {
    test('keeps 3 rows around changes and the block head', () {
      final rows = [
        for (var i = 1; i <= 20; i++) _ctx(i),
        _add(21),
        for (var i = 22; i <= 40; i++) _ctx(i),
      ];
      // Run 0..19 (20 rows): keep 0..2 (head) and 17..19 (before the change).
      // Run 21..39 ends the block: keep 21..23, hide the rest.
      expect(collapsibleRuns(rows, const {}), [(3, 17), (24, 40)]);
    });

    test('runs of at most 12 context rows stay expanded', () {
      final rows = [_add(1), for (var i = 2; i <= 13; i++) _ctx(i), _add(14)];
      expect(collapsibleRuns(rows, const {}), isEmpty);
    });

    test('pinned rows (comments) keep their neighbours', () {
      final rows = [_add(1), for (var i = 2; i <= 40; i++) _ctx(i), _add(41)];
      expect(collapsibleRuns(rows, const {20}), [(4, 17), (24, 37)]);
    });
  });

  test('layoutDiff emits collapsed items unless expanded, and attachments', () {
    final rows = [_add(1), for (var i = 2; i <= 30; i++) _ctx(i)];
    final items = layoutDiff(
      rows,
      pinned: const {},
      attached: const {0},
      expandedRuns: const [],
    );
    expect(items[0], isA<RowItem>());
    expect(items[1], isA<AttachmentItem>());
    final collapsed = items.whereType<CollapsedItem>().single;
    expect((collapsed.start, collapsed.end), (4, 30));
    final expanded = layoutDiff(
      rows,
      pinned: const {},
      attached: const {},
      expandedRuns: const [(4, 30)],
    );
    expect(expanded.whereType<CollapsedItem>(), isEmpty);
    expect(expanded, hasLength(30));
  });

  test('a new comment in expanded code leaves both halves visible', () {
    final rows = [for (var i = 1; i <= 60; i++) _ctx(i)];
    final items = layoutDiff(
      rows,
      pinned: const {30},
      attached: const {30},
      expandedRuns: const [(3, 13), (13, 60)],
    );
    expect(items.whereType<CollapsedItem>(), isEmpty);
    expect(
      items.whereType<RowItem>().map((r) => r.row),
      List.generate(60, (i) => i),
    );
    expect((items[31] as AttachmentItem).row, 30);
  });

  test(
    'groupThreads orders roots and replies oldest first and drops orphans',
    () {
      final threads = groupThreads([
        _comment(5, 9, replyTo: 1),
        _comment(2, 5),
        _comment(1, 1),
        _comment(3, 3, replyTo: 1),
        _comment(9, 2, replyTo: 77),
      ]);
      expect(threads.map((t) => t.root.id), [1, 2]);
      expect(threads.first.replies.map((c) => c.id), [3, 5]);
    },
  );

  test('RowLocator maps context rows on both sides', () {
    final locator = RowLocator(const [
      DiffRow(kind: DiffRowKind.context, baseLine: 10, headLine: 12),
      DiffRow(kind: DiffRowKind.removed, baseLine: 11),
      DiffRow(kind: DiffRowKind.gap),
      DiffRow(kind: DiffRowKind.added, headLine: 13),
    ]);
    expect(locator.rowOf(DiffSide.base, 10), 0);
    expect(locator.rowOf(DiffSide.head, 12), 0);
    expect(locator.rowOf(DiffSide.base, 11), 1);
    expect(locator.rowOf(DiffSide.head, 13), 3);
    expect(locator.rowOf(DiffSide.head, 11), isNull);
  });

  test('rangeLabel', () {
    expect(
      rangeLabel(const CommentAnchor(path: 'p', side: DiffSide.head, line: 3)),
      isNull,
    );
    expect(
      rangeLabel(
        const CommentAnchor(
          path: 'p',
          side: DiffSide.head,
          line: 5,
          startLine: 2,
          startSide: DiffSide.head,
        ),
      ),
      'Lines 2–5',
    );
  });

  group('buildCodeSpan', () {
    String flatten(InlineSpan s) => s.toPlainText(includePlaceholders: false);

    test('tolerates out-of-range and overlapping tokens', () {
      final span = buildCodeSpan(
        text: 'let x = 1;',
        tokens: const [
          HighlightToken(0, 3, 'keyword'),
          HighlightToken(2, 5, 'type'),
          HighlightToken(8, 40, 'number'),
          HighlightToken(-4, -1, 'comment'),
          HighlightToken(6, 6, 'operator'),
        ],
        links: const [],
        colors: ReviewColors.light,
        linkBuilder: (_, _, _) => const SizedBox(),
      );
      expect(flatten(span), 'let x = 1;');
      // Where tokens overlap the earlier one wins.
      final children = (span as TextSpan).children!.cast<TextSpan>();
      final keywordText = children
          .where((c) => c.style == ReviewColors.light.styleFor('keyword'))
          .map((c) => c.text)
          .join();
      expect(keywordText, 'let');
    });

    test('expands tabs and keeps token columns aligned', () {
      final span = buildCodeSpan(
        text: '\tfoo',
        tokens: const [HighlightToken(1, 4, 'function')],
        links: const [],
        colors: ReviewColors.light,
        linkBuilder: (_, _, _) => const SizedBox(),
      );
      final children = (span as TextSpan).children!.cast<TextSpan>();
      expect(children.map((c) => c.text), ['    ', 'foo']);
      expect(children.last.style, ReviewColors.light.styleFor('function'));
    });
  });

  test('ReviewColors.styleFor matches the longest dotted prefix', () {
    const c = ReviewColors.light;
    expect(c.styleFor('function.method.builtin'), c.syntax['function']);
    expect(c.styleFor('function.macro'), c.syntax['function.macro']);
    expect(c.styleFor('variable.parameter'), c.syntax['variable.parameter']);
    expect(c.styleFor('variable'), isNull);
    expect(c.styleFor('nonsense.thing'), isNull);
    for (final scope in [
      'keyword',
      'string',
      'comment',
      'number',
      'constant',
      'type',
      'function', //
      'variable.parameter',
      'property',
      'operator',
      'punctuation',
      'tag',
      'attribute',
      'escape',
    ]) {
      expect(ReviewColors.light.styleFor(scope), isNotNull, reason: scope);
      expect(ReviewColors.dark.styleFor(scope), isNotNull, reason: scope);
    }
  });
}
