import 'package:flutter/gestures.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../theme/code_font.dart';

const _blockTags = {
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre', 'ul', 'ol', 'li', //
  'blockquote', 'hr', 'table', 'thead', 'tbody', 'tr', 'div', 'section',
};

/// Visual parameters of a [MarkdownRenderer].
@immutable
final class MarkdownStyle {
  const MarkdownStyle({
    required this.body,
    required this.code,
    required this.codeBackground,
    required this.link,
    required this.quoteBorder,
    required this.quoteText,
    required this.headings,
    required this.divider,
    required this.suggestionLabel,
  });

  /// Derives the style from the ambient theme.
  factory MarkdownStyle.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = theme.textTheme.bodyMedium!.copyWith(
      color: scheme.onSurface,
      height: 1.45,
    );
    return MarkdownStyle(
      body: body,
      code: codeTextStyle(color: scheme.onSurface, fontSize: 12),
      codeBackground: scheme.surfaceContainerHigh,
      link: TextStyle(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary.withValues(alpha: 0.5),
      ),
      quoteBorder: scheme.outlineVariant,
      quoteText: scheme.onSurfaceVariant,
      headings: [
        for (final size in [18.0, 16.0, 14.5, 13.5, 13.0, 12.5])
          body.copyWith(fontSize: size, fontWeight: FontWeight.w600),
      ],
      divider: scheme.outlineVariant,
      suggestionLabel: scheme.primary,
    );
  }

  final TextStyle body;
  final TextStyle code;
  final Color codeBackground;
  final TextStyle link;
  final Color quoteBorder;
  final Color quoteText;

  /// `h1` … `h6`.
  final List<TextStyle> headings;
  final Color divider;
  final Color suggestionLabel;
}

/// Turns a `package:markdown` AST into widgets.
///
/// Tap recognizers for links are collected in [recognizers]; the owner must
/// dispose them.
final class MarkdownRenderer {
  MarkdownRenderer({required this.style, this.onTapLink});

  final MarkdownStyle style;
  final ValueChanged<String>? onTapLink;
  final List<GestureRecognizer> recognizers = [];

  /// Renders a list of block-level nodes.
  List<Widget> blocks(List<md.Node> nodes) {
    final out = <Widget>[];
    final pendingInline = <md.Node>[];
    void flush() {
      if (pendingInline.isEmpty) return;
      out.add(_paragraph([...pendingInline], style.body));
      pendingInline.clear();
    }

    for (final node in nodes) {
      if (node is md.Element && _blockTags.contains(node.tag)) {
        flush();
        out.add(_block(node));
      } else {
        pendingInline.add(node);
      }
    }
    flush();
    return out;
  }

  Widget _block(md.Element e) {
    final children = e.children ?? const <md.Node>[];
    switch (e.tag) {
      case 'p':
        return _paragraph(children, style.body);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(e.tag.substring(1));
        return Padding(
          padding: const EdgeInsets.only(top: 2),
          child: _paragraph(children, style.headings[level - 1]),
        );
      case 'pre':
        return _codeBlock(e);
      case 'ul' || 'ol':
        return _list(e);
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: style.quoteBorder, width: 3),
            ),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: style.quoteText),
            child: _column(blocks(children)),
          ),
        );
      case 'hr':
        return Divider(height: 12, color: style.divider);
      case 'table':
        return _table(e);
      default:
        return children.any(
              (c) => c is md.Element && _blockTags.contains(c.tag),
            )
            ? _column(blocks(children))
            : _paragraph(children, style.body);
    }
  }

  Widget _column(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: children,
  );

  Widget _paragraph(List<md.Node> nodes, TextStyle textStyle) => Text.rich(
    TextSpan(style: textStyle, children: [for (final n in nodes) _inline(n)]),
  );

  InlineSpan _inline(md.Node node) {
    if (node is md.Text) return TextSpan(text: node.text);
    if (node is! md.Element) return TextSpan(text: node.textContent);
    final children = node.children ?? const <md.Node>[];
    List<InlineSpan> inner() => [for (final c in children) _inline(c)];
    switch (node.tag) {
      case 'strong':
        return TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w700),
          children: inner(),
        );
      case 'em':
        return TextSpan(
          style: const TextStyle(fontStyle: FontStyle.italic),
          children: inner(),
        );
      case 'del':
        return TextSpan(
          style: const TextStyle(decoration: TextDecoration.lineThrough),
          children: inner(),
        );
      case 'code':
        return TextSpan(
          text: node.textContent,
          style: style.code.copyWith(backgroundColor: style.codeBackground),
        );
      case 'br':
        return const TextSpan(text: '\n');
      case 'a':
        return _link(node.attributes['href'], inner());
      case 'img':
        final alt = node.attributes['alt'] ?? '';
        return _link(node.attributes['src'], [
          TextSpan(text: '[image${alt.isEmpty ? '' : ': $alt'}]'),
        ]);
      case 'input':
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: _checkbox(node.attributes['checked'] != null),
          ),
        );
      default:
        return children.isEmpty
            ? TextSpan(text: node.textContent)
            : TextSpan(children: inner());
    }
  }

  InlineSpan _link(String? href, List<InlineSpan> children) {
    final tap = onTapLink;
    TapGestureRecognizer? recognizer;
    if (href != null && tap != null) {
      recognizer = TapGestureRecognizer()..onTap = () => tap(href);
      recognizers.add(recognizer);
    }
    return TextSpan(
      style: style.link,
      children: [for (final c in children) _withRecognizer(c, recognizer)],
    );
  }

  /// A recognizer only applies to a span's own text, so it is copied onto
  /// every leaf of a link's content.
  InlineSpan _withRecognizer(InlineSpan span, GestureRecognizer? recognizer) {
    if (recognizer == null || span is! TextSpan) return span;
    return TextSpan(
      text: span.text,
      style: span.style,
      recognizer: span.text == null ? null : recognizer,
      mouseCursor: SystemMouseCursors.click,
      children: span.children
          ?.map((c) => _withRecognizer(c, recognizer))
          .toList(),
    );
  }

  Widget _codeBlock(md.Element pre) {
    final code = pre.children?.whereType<md.Element>().firstOrNull;
    final language = (code?.attributes['class'] ?? '').replaceFirst(
      'language-',
      '',
    );
    var text = (code ?? pre).textContent;
    if (text.endsWith('\n')) text = text.substring(0, text.length - 1);
    final block = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: style.codeBackground,
        borderRadius: language == 'suggestion'
            ? const BorderRadius.vertical(bottom: Radius.circular(6))
            : BorderRadius.circular(6),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(text, style: style.code, softWrap: false),
      ),
    );
    if (language != 'suggestion') return block;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: style.suggestionLabel.withValues(alpha: 0.12),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
          ),
          child: Text(
            'Suggested change',
            style: style.body.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: style.suggestionLabel,
            ),
          ),
        ),
        block,
      ],
    );
  }

  Widget _list(md.Element list) {
    final ordered = list.tag == 'ol';
    var number = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = <Widget>[];
    for (final li
        in (list.children ?? const <md.Node>[]).whereType<md.Element>()) {
      final children = [...?li.children];
      final checkbox = _takeCheckbox(children);
      final Widget marker = checkbox != null
          ? _checkbox(checkbox)
          : Text(ordered ? '${number++}.' : '\u2022', style: style.body);
      final hasBlocks = children.any(
        (c) => c is md.Element && _blockTags.contains(c.tag),
      );
      items.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: ordered || checkbox != null ? 22 : 16,
              child: Padding(
                padding: EdgeInsets.only(top: checkbox != null ? 2 : 0),
                child: marker,
              ),
            ),
            Expanded(
              child: hasBlocks
                  ? _column(blocks(children))
                  : _paragraph(children, style.body),
            ),
          ],
        ),
      );
    }
    return _column(items);
  }

  Widget _checkbox(bool checked) => Icon(
    checked ? Icons.check_box : Icons.check_box_outline_blank,
    size: 15,
    color: checked ? style.link.color : style.quoteText,
    semanticLabel: checked ? 'Done' : 'Not done',
  );

  /// Removes a task-list checkbox from the start of an item's content and
  /// returns whether it was checked; null when there is none.
  bool? _takeCheckbox(List<md.Node> children) {
    if (children.isEmpty) return null;
    var first = children.first;
    var container = children;
    if (first is md.Element &&
        first.tag == 'p' &&
        (first.children?.isNotEmpty ?? false)) {
      container = first.children!;
      first = container.first;
    }
    if (first is md.Element && first.tag == 'input') {
      container.removeAt(0);
      return first.attributes['checked'] != null;
    }
    return null;
  }

  Widget _table(md.Element table) {
    final rows = <List<String>>[];
    void collect(md.Node n) {
      if (n is! md.Element) return;
      if (n.tag == 'tr') {
        rows.add([
          for (final cell
              in (n.children ?? const <md.Node>[]).whereType<md.Element>())
            cell.textContent.trim(),
        ]);
      } else {
        n.children?.forEach(collect);
      }
    }

    collect(table);
    return Text(rows.map((r) => r.join('  |  ')).join('\n'), style: style.body);
  }
}
