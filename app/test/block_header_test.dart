import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/widgets/diff/block_header.dart';

import 'support/harness.dart';

void main() {
  final sample = buildSampleReview();

  Future<(List<String>, List<bool>, List<int>)> pump(
    WidgetTester tester,
    String id,
  ) async {
    useDesktopWindow(tester);
    final opened = <String>[];
    final viewed = <bool>[];
    final located = <int>[];
    await tester.pumpWidget(
      harness(
        BlockHeader(
          block: sample.block(id),
          graph: sample.graph,
          onOpenBlock: opened.add,
          onViewedChanged: viewed.add,
          onTapLocation: () => located.add(1),
        ),
      ),
    );
    return (opened, viewed, located);
  }

  testWidgets('shows kind, name, location and callers / callees', (
    tester,
  ) async {
    final (opened, viewed, located) = await pump(
      tester,
      'src/server.rs#Server::route',
    );
    expect(find.text('Modified method'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.text('Server::route', findRichText: true), findsOneWidget);
    expect(find.text('src/server.rs:81'), findsOneWidget);
    expect(find.text('Called by'), findsOneWidget);
    expect(find.text('Calls'), findsOneWidget);

    Finder chip(String name) => find.ancestor(
      of: find.textContaining(name, findRichText: true),
      matching: find.byType(ActionChip),
    );
    await tester.tap(chip('handle_request'));
    await tester.tap(chip('authorize'));
    expect(opened, [
      'src/server.rs#Server::handle_request',
      'src/auth.rs#authorize',
    ]);

    final ambiguous = find.byTooltip(
      'StaticFiles::handle — name-only match, may be a different definition',
    );
    expect(ambiguous, findsOneWidget);

    await tester.tap(find.text('Viewed'));
    await tester.tap(find.text('src/server.rs:81'));
    expect(viewed, [true]);
    expect(located, [1]);
  });

  testWidgets(
    'changing the selected name never updates a read-only text field',
    (tester) async {
      for (final id in ['src/main.rs#main', 'src/server.rs#Server::route']) {
        await pump(tester, id);
        await tester.pump();
        expect(find.byType(EditableText), findsNothing);
        expect(
          find.descendant(
            of: find.byType(SelectionArea),
            matching: find.text(
              sample.block(id).qualifiedName,
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets('hides empty edge rows', (tester) async {
    await pump(tester, 'src/main.rs#main');
    expect(find.text('Called by'), findsNothing);
    expect(find.text('Calls'), findsOneWidget);
    await pump(tester, 'Cargo.toml');
    expect(find.text('Called by'), findsNothing);
    expect(find.text('Calls'), findsNothing);
    expect(find.text('Modified file'), findsOneWidget);
  });

  testWidgets('removed blocks are labelled and located on the base side', (
    tester,
  ) async {
    await pump(tester, 'src/server.rs#legacy_dispatch');
    expect(find.text('Removed function'), findsOneWidget);
    final line = sample.block('src/server.rs#legacy_dispatch').baseSpan!.start;
    expect(find.text('src/server.rs:$line'), findsOneWidget);
  });

  testWidgets('long call lists are capped, resolved edges first', (
    tester,
  ) async {
    ChangeBlock fn(String name) => ChangeBlock(
      id: 'a.rs#$name',
      kind: BlockKind.callable,
      changeType: ChangeType.modified,
      path: 'a.rs',
      name: name,
      qualifiedName: name,
    );
    final callers = [for (var i = 0; i < 11; i++) fn('caller$i')];
    final target = fn('get');
    final graph = ChangeGraph(
      blocks: {
        for (final b in [target, ...callers]) b.id: b,
      },
      edges: [
        for (final (i, c) in callers.indexed)
          CallEdge(
            from: c.id,
            to: target.id,
            // Only the last caller is resolved; it must still be shown.
            confidence: i == 10
                ? EdgeConfidence.resolved
                : EdgeConfidence.ambiguous,
            sites: const [],
          ),
      ],
    );
    useDesktopWindow(tester);
    await tester.pumpWidget(harness(BlockHeader(block: target, graph: graph)));
    expect(find.byType(ActionChip), findsNWidgets(8));
    expect(find.textContaining('caller10', findRichText: true), findsOneWidget);
    await tester.tap(find.text('3 more…'));
    await tester.pump();
    expect(find.byType(ActionChip), findsNWidgets(11));
    await tester.tap(find.text('Show fewer'));
    await tester.pump();
    expect(find.byType(ActionChip), findsNWidgets(8));
  });
}
