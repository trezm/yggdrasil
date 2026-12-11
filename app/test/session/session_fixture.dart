import 'package:ygg_core/ygg_core.dart';

import '../support/fakes.dart';

const _main = 'fn main\n  helper()\n  log()\nend\n';
String _helper(String last) =>
    'fn helper\n  one\n  a1\n  a2\n  a3\n  a4\n  a5\n  $last\nend\n';
String _log(String body) => 'fn log\n  $body\nend\n';

/// `a.toy` at base.
final baseA = '$_main\n${_helper('two')}\n${_log('x')}';

/// Version 1: `helper` (`two` → `three`, head line 13) and `log` (`x` → `y`,
/// head line 17) changed; `b.toy#util` changed.
final headA1 = '$_main\n${_helper('three')}\n${_log('y')}';

/// Version 2 (after a push): `helper` changed differently (`four`), `log`
/// reverted.
final headA2 = '$_main\n${_helper('four')}\n${_log('x')}';

const baseB = 'fn util\n  a\nend\n';
const headB = 'fn util\n  b\nend\n';

const helperId = 'a.toy#helper';
const logId = 'a.toy#log';
const utilId = 'b.toy#util';

/// Head line of `three`/`four` in `helper`; lines 7..9 are outside hunks.
const helperChangedLine = 13;
const helperOutsideHunkLine = 7;
const logChangedLine = 17;

Future<ReviewAnalysis> version1({
  PullRequestRef? pr,
  String title = 'Fake change',
}) => toyAnalysis(
  FakeSource(
    {'a.toy': (baseA, headA1), 'b.toy': (baseB, headB)},
    pullRequest: pr,
    title: title,
  ),
);

Future<ReviewAnalysis> version2({PullRequestRef? pr}) => toyAnalysis(
  FakeSource(
    {'a.toy': (baseA, headA2), 'b.toy': (baseB, headB)},
    headSha: 'c' * 40,
    pullRequest: pr,
  ),
);

CommentAnchor headAnchor(int line, {int? start, String path = 'a.toy'}) =>
    CommentAnchor(
      path: path,
      side: DiffSide.head,
      line: line,
      startLine: start,
      startSide: start == null ? null : DiffSide.head,
    );
