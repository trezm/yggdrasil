import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/widgets/markdown/comment_markdown.dart';

import 'support/harness.dart';

Future<void> _pump(
  WidgetTester tester,
  String data, {
  ValueChanged<String>? onTapLink,
}) => tester.pumpWidget(
  harness(
    SingleChildScrollView(child: CommentMarkdown(data, onTapLink: onTapLink)),
  ),
);

/// The style of the leaf span with exactly [text].
TextStyle? _styleOf(WidgetTester tester, String text) {
  TextStyle? found;
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    bool visit(InlineSpan span, TextStyle? parent) {
      final merged = parent?.merge(span.style) ?? span.style;
      if (span is TextSpan) {
        if (span.text == text) {
          found = merged;
          return true;
        }
        for (final c in span.children ?? const <InlineSpan>[]) {
          if (visit(c, merged)) return true;
        }
      }
      return false;
    }

    if (visit(rich.text, null)) break;
  }
  return found;
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('paragraphs, headings and emphasis', (tester) async {
    await _pump(
      tester,
      '# Title\n\nSome **bold**, *italic* and ~~gone~~ text.\n\nSecond paragraph',
    );
    expect(_rich('Title'), findsOneWidget);
    expect(_styleOf(tester, 'Title')!.fontWeight, FontWeight.w600);
    expect(_styleOf(tester, 'bold')!.fontWeight, FontWeight.w700);
    expect(_styleOf(tester, 'italic')!.fontStyle, FontStyle.italic);
    expect(_styleOf(tester, 'gone')!.decoration, TextDecoration.lineThrough);
    expect(_rich('Second paragraph'), findsOneWidget);
  });

  testWidgets('inline code and fenced code blocks use the code font', (
    tester,
  ) async {
    await _pump(tester, 'Use `foo()` here.\n\n```rust\nfn main() {}\n```');
    expect(_styleOf(tester, 'foo()')!.fontFamily, 'JetBrains Mono');
    expect(_styleOf(tester, 'foo()')!.backgroundColor, isNotNull);
    final block = tester.widget<Text>(find.text('fn main() {}'));
    expect(block.style!.fontFamily, 'JetBrains Mono');
    expect(find.text('Suggested change'), findsNothing);
  });

  testWidgets('suggestion fences are labelled', (tester) async {
    await _pump(tester, '```suggestion\nlet x = 1;\n```');
    expect(find.text('Suggested change'), findsOneWidget);
    expect(find.text('let x = 1;'), findsOneWidget);
  });

  testWidgets('links and images call onTapLink', (tester) async {
    final taps = <String>[];
    await _pump(
      tester,
      'See [the docs](https://example.com/docs) and ![diagram](https://example.com/d.png).',
      onTapLink: taps.add,
    );
    expect(_rich('the docs'), findsOneWidget);
    expect(_rich('[image: diagram]'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('the docs'));
    await tester.tapOnText(find.textRange.ofSubstring('[image: diagram]'));
    expect(taps, ['https://example.com/docs', 'https://example.com/d.png']);
  });

  testWidgets('lists, task lists, quotes, rules and line breaks', (
    tester,
  ) async {
    await _pump(
      tester,
      '- one\n- two\n\n3. three\n4. four\n\n- [x] done\n- [ ] todo\n\n'
      '> quoted\n\n---\n\nline one  \nline two',
    );
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('3.'), findsOneWidget);
    expect(find.text('4.'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(_rich('todo'), findsOneWidget);
    expect(_rich('quoted'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    expect(_rich('line one\nline two'), findsOneWidget);
  });

  testWidgets('unknown nodes fall back to their text', (tester) async {
    await _pump(
      tester,
      '| a | b |\n|---|---|\n| 1 | 2 |\n\n<details>raw html</details>',
    );
    expect(find.textContaining('1  |  2'), findsOneWidget);
    expect(_rich('raw html'), findsOneWidget);
  });

  testWidgets('never throws on garbage input', (tester) async {
    final random = Random(7);
    const alphabet = '*_`~[]()!#>-+|\\<>&\n\t x1.:';
    final inputs = [
      '',
      '```',
      '[unclosed](',
      '![',
      '- [ ]',
      '> > > >',
      '<<<>>>&&&;',
      '***bold italic***~~',
      for (var i = 0; i < 40; i++)
        String.fromCharCodes([
          for (var j = 0; j < random.nextInt(200); j++)
            alphabet.codeUnitAt(random.nextInt(alphabet.length)),
        ]),
    ];
    for (final input in inputs) {
      await _pump(tester, input);
      expect(tester.takeException(), isNull, reason: input);
    }
  });

  testWidgets('is selectable on its own', (tester) async {
    await _pump(tester, 'text');
    expect(find.byType(SelectionArea), findsOneWidget);
  });
}
