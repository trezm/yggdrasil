import 'package:flutter/gestures.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'markdown_renderer.dart';

/// Renders GitHub-flavoured comment markdown from `package:markdown`'s AST:
/// paragraphs, headings, emphasis, strikethrough, inline and fenced code
/// (a ```` ```suggestion ```` fence is labelled "Suggested change"), links,
/// lists including task lists, block quotes, rules and line breaks. Images
/// become links labelled with their alt text; unknown nodes fall back to
/// their text. Never throws: unparseable input is shown as plain text.
///
/// The text is selectable: inside an existing [SelectionArea] it joins that
/// area, otherwise it creates its own.
class CommentMarkdown extends StatefulWidget {
  const CommentMarkdown(this.data, {super.key, this.onTapLink});

  /// The markdown source.
  final String data;

  /// Called with the destination of a tapped link or image. Links are inert
  /// when null.
  final ValueChanged<String>? onTapLink;

  @override
  State<CommentMarkdown> createState() => _CommentMarkdownState();
}

class _CommentMarkdownState extends State<CommentMarkdown> {
  List<GestureRecognizer> _recognizers = const [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers = const [];
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final style = MarkdownStyle.of(context);
    Widget content;
    try {
      final nodes = md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      ).parse(widget.data);
      final renderer = MarkdownRenderer(
        style: style,
        onTapLink: widget.onTapLink,
      );
      final blocks = renderer.blocks(nodes);
      _recognizers = renderer.recognizers;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: blocks,
      );
    } on Object {
      content = Text(widget.data, style: style.body);
    }
    content = DefaultTextStyle.merge(style: style.body, child: content);
    if (SelectionContainer.maybeOf(context) == null) {
      content = SelectionArea(child: content);
    }
    return content;
  }
}
