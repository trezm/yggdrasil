import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/review_colors.dart';

/// A human-readable noun for a block, e.g. "method", "interface", "file".
String blockKindNoun(ChangeBlock block) => switch (block.kind) {
  BlockKind.fileScope => 'top-level code',
  BlockKind.file => 'file',
  _ => switch (block.symbolKind) {
    SymbolKind.function => 'function',
    SymbolKind.method => 'method',
    SymbolKind.constructor => 'constructor',
    SymbolKind.macro => 'macro',
    SymbolKind.type => 'type',
    SymbolKind.interface => 'interface',
    SymbolKind.impl => 'impl',
    SymbolKind.module => 'module',
    SymbolKind.constant => 'constant',
    SymbolKind.variable => 'variable',
    SymbolKind.field => 'field',
    SymbolKind.typeAlias => 'type alias',
    SymbolKind.other ||
    null => block.kind == BlockKind.callable ? 'function' : 'declaration',
  },
};

/// The short keyword shown before a declaration's name in the tree, so that
/// `struct Server` and `impl Server` do not both read "Server": `type`,
/// `impl`, `impl Display for` (Rust trait implementations), `const`, …
/// Null for blocks that are not declarations.
String? declarationKeyword(ChangeBlock block) {
  if (block.kind != BlockKind.container) return null;
  return switch (block.symbolKind) {
    SymbolKind.type => 'type',
    SymbolKind.interface => 'interface',
    SymbolKind.impl => switch (block.qualifier) {
      final trait? when trait.isNotEmpty => 'impl $trait for',
      _ => 'impl',
    },
    SymbolKind.module => 'mod',
    SymbolKind.constant => 'const',
    SymbolKind.variable => 'var',
    SymbolKind.typeAlias => 'alias',
    SymbolKind.field => 'field',
    _ => null,
  };
}

/// "Added", "Modified" or "Removed".
String changeTypeLabel(ChangeType type) => switch (type) {
  ChangeType.added => 'Added',
  ChangeType.modified => 'Modified',
  ChangeType.removed => 'Removed',
};

/// The accent colour for a change type.
Color changeTypeColor(ReviewColors colors, ChangeType type) => switch (type) {
  ChangeType.added => colors.addedAccent,
  ChangeType.modified => colors.modifiedAccent,
  ChangeType.removed => colors.removedAccent,
};

/// The last path segment of [path].
String baseName(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}

/// The icon of a block kind, coloured by change type, with a tooltip and
/// semantics label such as "Added method" so colour is not the only cue.
class BlockKindIcon extends StatelessWidget {
  const BlockKindIcon({super.key, required this.block, this.size = 16});

  final ChangeBlock block;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final color = changeTypeColor(colors, block.changeType);
    final label =
        '${changeTypeLabel(block.changeType)} ${blockKindNoun(block)}';
    final Widget glyph = switch (block.kind) {
      // The conventional function glyph reads better than any icon font one.
      BlockKind.callable => Text(
        '\u0192',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: size * 1.1,
          height: 1,
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
      BlockKind.container => Icon(Icons.data_object, size: size, color: color),
      BlockKind.fileScope => Icon(Icons.segment, size: size, color: color),
      BlockKind.file => Icon(
        Icons.insert_drive_file_outlined,
        size: size,
        color: color,
      ),
    };
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: glyph),
        ),
      ),
    );
  }
}

/// `+a −d` in the accent colours. Zero parts are omitted.
class ChangeCounts extends StatelessWidget {
  const ChangeCounts({
    super.key,
    required this.additions,
    required this.deletions,
    this.fontSize = 11.5,
  });

  final int additions;
  final int deletions;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      label: '$additions additions, $deletions deletions',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            if (additions > 0)
              TextSpan(
                text: '+$additions',
                style: TextStyle(color: colors.addedAccent),
              ),
            if (additions > 0 && deletions > 0) const TextSpan(text: ' '),
            if (deletions > 0)
              TextSpan(
                text: '−$deletions',
                style: TextStyle(color: colors.removedAccent),
              ),
          ],
        ),
        maxLines: 1,
      ),
    );
  }
}

/// The scope part of a qualified name (`Server::`), or '' when the name has
/// no scope prefix.
String scopePrefix(ChangeBlock block) {
  final q = block.qualifiedName;
  if (block.kind == BlockKind.fileScope || block.kind == BlockKind.file) {
    return '';
  }
  return q.endsWith(block.name)
      ? q.substring(0, q.length - block.name.length)
      : '';
}

/// Builds the qualified name as spans: the scope de-emphasised, the name in
/// [style]. Removed blocks are struck through.
TextSpan qualifiedNameSpan(
  BuildContext context,
  ChangeBlock block, {
  TextStyle? style,
  Color? dimColor,
}) {
  final colors = ReviewColors.of(context);
  final strike = block.changeType == ChangeType.removed
      ? const TextStyle(decoration: TextDecoration.lineThrough)
      : const TextStyle();
  final prefix = scopePrefix(block);
  return TextSpan(
    style: style?.merge(strike) ?? strike,
    children: [
      if (prefix.isNotEmpty)
        TextSpan(
          text: prefix,
          style: TextStyle(color: dimColor ?? colors.dimmedText),
        ),
      TextSpan(
        text: block.kind == BlockKind.fileScope
            ? '${block.name} (top level)'
            : block.name,
      ),
    ],
  );
}
