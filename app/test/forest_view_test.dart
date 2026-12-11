import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/widgets/forest/forest_controller.dart';
import 'package:yggdrasil/src/widgets/forest/forest_row_tile.dart';
import 'package:yggdrasil/src/widgets/forest/forest_view.dart';

import 'support/harness.dart';

const _main = 'src/main.rs#main';
const _handle = 'src/server.rs#Server::handle_request';
const _validate = 'src/auth.rs#validate_header';
const _value = 'src/config.rs#parse_value';

/// Holds selection and viewed state like the screen will.
class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.controller,
    this.onSelect,
    this.onViewed,
  });

  final ForestController controller;
  final ValueChanged<String>? onSelect;
  final void Function(String, bool)? onViewed;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String? selected;
  final Set<String> viewed = {};

  @override
  Widget build(BuildContext context) => ForestView(
    controller: widget.controller,
    selectedBlockId: selected,
    viewed: viewed,
    draftCounts: const {'src/server.rs#Server::route': 2},
    threadCounts: const {_handle: 1},
    onSelect: (id) {
      widget.onSelect?.call(id);
      setState(() => selected = id);
    },
    onViewedChanged: (id, v) {
      widget.onViewed?.call(id, v);
      setState(() => v ? viewed.add(id) : viewed.remove(id));
    },
  );
}

Finder _row(String name) => find.ancestor(
  of: find.textContaining(name, findRichText: true),
  matching: find.byType(ForestNodeTile),
);

ForestController _controller() {
  final s = buildSampleReview();
  return ForestController(forest: s.analysis.forest, graph: s.graph);
}

Future<(ForestController, GlobalKey<_HostState>)> _pump(
  WidgetTester tester, {
  ValueChanged<String>? onSelect,
  void Function(String, bool)? onViewed,
}) async {
  useDesktopWindow(tester, size: const Size(420, 1400));
  final c = _controller();
  addTearDown(c.dispose);
  final key = GlobalKey<_HostState>();
  await tester.pumpWidget(
    harness(
      _Host(key: key, controller: c, onSelect: onSelect, onViewed: onViewed),
    ),
  );
  return (c, key);
}

void main() {
  testWidgets('shows the four sections with counts', (tester) async {
    await _pump(tester);
    expect(find.text('CALL TREES'), findsOneWidget);
    expect(find.text('TESTS & EXAMPLES'), findsOneWidget);
    expect(find.text('TYPES & DECLARATIONS'), findsOneWidget);
    expect(find.text('OTHER CHANGES'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(find.text('0 / 29 viewed'), findsOneWidget);
  });

  testWidgets('hides empty sections', (tester) async {
    final s = buildSampleReview();
    final c = ForestController(
      forest: ChangeForest(callTrees: s.analysis.forest.callTrees),
      graph: s.graph,
    );
    addTearDown(c.dispose);
    useDesktopWindow(tester);
    await tester.pumpWidget(harness(_Host(controller: c)));
    expect(find.text('CALL TREES'), findsOneWidget);
    expect(find.text('TYPES & DECLARATIONS'), findsNothing);
    expect(find.text('OTHER CHANGES'), findsNothing);
  });

  testWidgets('declaration rows name their kind', (tester) async {
    ChangeBlock decl(
      String id,
      String name,
      SymbolKind kind, {
      String? qualifier,
    }) => ChangeBlock(
      id: id,
      kind: BlockKind.container,
      changeType: ChangeType.modified,
      path: 'src/server.rs',
      name: name,
      qualifiedName: name,
      symbolKind: kind,
      qualifier: qualifier,
    );
    final blocks = [
      decl('a', 'Server', SymbolKind.type),
      decl('b', 'Server', SymbolKind.impl),
      decl('c', 'Server', SymbolKind.impl, qualifier: 'Display'),
      decl('d', 'MAX', SymbolKind.constant),
    ];
    final c = ForestController(
      forest: ChangeForest(
        declarations: [for (final b in blocks) TreeNode(blockId: b.id)],
      ),
      graph: ChangeGraph(
        blocks: {for (final b in blocks) b.id: b},
        edges: const [],
      ),
    );
    addTearDown(c.dispose);
    useDesktopWindow(tester);
    await tester.pumpWidget(harness(_Host(controller: c)));
    for (final text in [
      'type Server  server.rs',
      'impl Server  server.rs',
      'impl Display for Server  server.rs',
      'const MAX  server.rs',
    ]) {
      expect(find.text(text, findRichText: true), findsOneWidget, reason: text);
    }
  });

  testWidgets('collapses and expands with the chevron', (tester) async {
    await _pump(tester);
    expect(_row('parse_headers'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: _row('handle_request').first,
        matching: find.byTooltip('Collapse'),
      ),
    );
    await tester.pump();
    expect(_row('parse_headers'), findsNothing);
    await tester.tap(
      find.descendant(
        of: _row('handle_request').first,
        matching: find.byTooltip('Expand'),
      ),
    );
    await tester.pump();
    expect(_row('parse_headers'), findsOneWidget);
  });

  testWidgets('filter keeps ancestors of matches and shows an empty state', (
    tester,
  ) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField), 'HEADERS');
    await tester.pump();
    expect(_row('parse_headers'), findsOneWidget);
    expect(_row('parse_request'), findsOneWidget);
    expect(_row('main'), findsOneWidget);
    expect(_row('retry'), findsNothing);
    expect(_row('validate_header'), findsNothing);
    expect(find.text('OTHER CHANGES'), findsNothing);

    await tester.enterText(find.byType(TextField), 'web/src/api');
    await tester.pump();
    expect(_row('fetchJson'), findsOneWidget);
    expect(_row('RequestOptions'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No blocks match “zzz”'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear filter'));
    await tester.pump();
    expect(_row('retry'), findsOneWidget);
  });

  testWidgets('selecting rows, including a repeat row', (tester) async {
    final selected = <String>[];
    await _pump(tester, onSelect: selected.add);
    await tester.tap(_row('parse_request'));
    await tester.tap(find.text('shown above').first);
    expect(selected, ['src/parse.rs#parse_request', _validate]);
  });

  testWidgets('marks repeat, cycle and ambiguous rows', (tester) async {
    await _pump(tester);
    expect(find.text('shown above'), findsNWidgets(2));
    expect(find.text('recursive'), findsOneWidget);
    expect(
      find.byTooltip(
        'Name-only match: this call may resolve to a different definition with the same name.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('2 pending comments'), findsOneWidget);
    expect(find.byTooltip('1 review thread'), findsWidgets);
  });

  testWidgets('viewed checkbox updates progress over distinct blocks', (
    tester,
  ) async {
    final changes = <(String, bool)>[];
    await _pump(tester, onViewed: (id, v) => changes.add((id, v)));
    final validateRows = find.descendant(
      of: _row('validate_header'),
      matching: find.byType(Checkbox),
    );
    expect(validateRows, findsNWidgets(2));
    await tester.tap(validateRows.first);
    await tester.pump();
    expect(changes, [(_validate, true)]);
    expect(find.text('1 / 29 viewed'), findsOneWidget);
    final boxes = tester.widgetList<Checkbox>(validateRows);
    expect(boxes.every((b) => b.value!), isTrue);
  });

  testWidgets('keyboard navigation', (tester) async {
    final (c, host) = await _pump(tester);
    await tester.tap(_row('main'));
    await tester.pump();
    expect(host.currentState!.selected, _main);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(host.currentState!.selected, 'src/config.rs#load');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(c.isExpanded('src/config.rs#load'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(host.currentState!.selected, _main);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(c.isExpanded('src/config.rs#load'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(host.currentState!.selected, _value);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(host.currentState!.viewed, {_value});
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(host.currentState!.selected, 'src/config.rs#load');
  });

  testWidgets('virtualises large forests', (tester) async {
    final blocks = {
      for (var i = 0; i < 3000; i++)
        'f$i': ChangeBlock(
          id: 'f$i',
          kind: BlockKind.callable,
          changeType: ChangeType.modified,
          path: 'src/f$i.rs',
          name: 'f$i',
          qualifiedName: 'f$i',
        ),
    };
    final c = ForestController(
      forest: ChangeForest(
        callTrees: [for (final id in blocks.keys) TreeNode(blockId: id)],
      ),
      graph: ChangeGraph(blocks: blocks, edges: const []),
    );
    addTearDown(c.dispose);
    useDesktopWindow(tester);
    await tester.pumpWidget(harness(_Host(controller: c)));
    expect(find.byType(ForestNodeTile).evaluate().length, lessThan(60));
    c.reveal('f2500');
    await tester.pumpAndSettle();
    expect(find.textContaining('f2500', findRichText: true), findsOneWidget);
  });
}
