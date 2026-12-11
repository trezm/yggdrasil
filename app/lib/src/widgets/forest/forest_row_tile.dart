import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/review_colors.dart';
import '../common/block_labels.dart';
import 'forest_controller.dart';

/// Horizontal space per nesting level.
const double kForestIndent = 14;

/// A section header row: "CALL TREES  12".
class ForestSectionHeader extends StatelessWidget {
  const ForestSectionHeader({super.key, required this.row});

  final ForestRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.8,
    );
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Row(
          children: [
            Text(row.section.title.toUpperCase(), style: style),
            const SizedBox(width: 6),
            Text(
              '${row.count}',
              style: style?.copyWith(fontWeight: FontWeight.w400),
            ),
          ],
        ),
      ),
    );
  }
}

/// One node row of the tree pane.
class ForestNodeTile extends StatelessWidget {
  const ForestNodeTile({
    super.key,
    required this.row,
    required this.block,
    required this.selected,
    required this.viewed,
    required this.draftCount,
    required this.threadCount,
    required this.onTap,
    required this.onToggleExpanded,
    required this.onViewedChanged,
  });

  final ForestRow row;
  final ChangeBlock block;
  final bool selected;
  final bool viewed;
  final int draftCount;
  final int threadCount;
  final VoidCallback onTap;
  final VoidCallback onToggleExpanded;
  final ValueChanged<bool> onViewedChanged;

  bool get _ambiguous => row.node?.via?.confidence == EdgeConfidence.ambiguous;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final kind = row.node!.kind;
    final secondary = kind != TreeNodeKind.block;
    final dim = viewed || secondary || _ambiguous || !row.isMatch;
    final nameColor = dim ? colors.dimmedText : theme.colorScheme.onSurface;
    return Material(
      color: selected ? colors.selectedRow : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.hoverRow,
        child: Stack(
          children: [
            if (selected)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 2,
                child: ColoredBox(color: theme.colorScheme.primary),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 6, right: 4),
              child: Row(
                children: [
                  _IndentGuides(depth: row.depth, color: colors.treeGuide),
                  _Chevron(row: row, onPressed: onToggleExpanded),
                  BlockKindIcon(block: block, size: 15),
                  const SizedBox(width: 5),
                  Expanded(child: _name(context, nameColor, kind)),
                  ..._trailing(context, colors),
                  SizedBox(
                    width: 24,
                    child: Transform.scale(
                      scale: 0.75,
                      child: Checkbox(
                        value: viewed,
                        onChanged: (v) => onViewedChanged(v ?? false),
                        semanticLabel: 'Viewed ${block.qualifiedName}',
                        visualDensity: const VisualDensity(
                          horizontal: VisualDensity.minimumDensity,
                          vertical: VisualDensity.minimumDensity,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _name(BuildContext context, Color color, TreeNodeKind kind) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final style = theme.textTheme.bodyMedium!.copyWith(
      color: color,
      fontStyle: kind == TreeNodeKind.block ? null : FontStyle.italic,
      decoration: _ambiguous ? TextDecoration.underline : null,
      decorationStyle: TextDecorationStyle.dashed,
      decorationColor: colors.dimmedText,
    );
    final isDefinition =
        block.kind == BlockKind.callable || block.kind == BlockKind.container;
    final location = isDefinition
        ? baseName(block.path)
        : block.kind == BlockKind.file
        ? _directory(block.path)
        : '';
    // One paragraph so that the dimmed location is truncated before the name.
    return Tooltip(
      message: '${block.qualifiedName}\n${block.path}',
      waitDuration: const Duration(milliseconds: 900),
      child: Text.rich(
        TextSpan(
          children: [
            if (declarationKeyword(block) case final keyword?)
              TextSpan(
                text: '$keyword ',
                style: style.copyWith(
                  color: colors.dimmedText,
                  decoration: TextDecoration.none,
                ),
              ),
            qualifiedNameSpan(context, block, style: style),
            if (location.isNotEmpty)
              TextSpan(
                text: '  $location',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.dimmedText,
                ),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }

  static String _directory(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }

  List<Widget> _trailing(BuildContext context, ReviewColors colors) {
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.dimmedText);
    final kind = row.node!.kind;
    return [
      if (_ambiguous)
        Tooltip(
          message:
              'Name-only match: this call may resolve to a different '
              'definition with the same name.',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Icon(Icons.help_outline, size: 13, color: colors.dimmedText),
          ),
        ),
      if (kind == TreeNodeKind.repeat)
        _Marker(
          icon: Icons.north_east,
          label: 'shown above',
          tooltip: 'Already shown above; select to go to it',
          style: small,
        ),
      if (kind == TreeNodeKind.cycle)
        _Marker(
          icon: Icons.replay,
          label: 'recursive',
          tooltip: 'Recursive call: this block is one of its own callers',
          style: small,
        ),
      if (draftCount > 0)
        _Badge(
          icon: Icons.edit_note,
          count: draftCount,
          tooltip: '$draftCount pending comment${draftCount == 1 ? '' : 's'}',
          color: colors.modifiedAccent,
        ),
      if (threadCount > 0)
        _Badge(
          icon: Icons.chat_bubble_outline,
          count: threadCount,
          tooltip: '$threadCount review thread${threadCount == 1 ? '' : 's'}',
          color: colors.dimmedText,
        ),
      if (kind == TreeNodeKind.block) ...[
        const SizedBox(width: 6),
        ChangeCounts(additions: block.additions, deletions: block.deletions),
      ],
      const SizedBox(width: 2),
    ];
  }
}

class _Marker extends StatelessWidget {
  const _Marker({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.style,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: style?.color),
          const SizedBox(width: 3),
          Text(label, style: style),
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.icon,
    required this.count,
    required this.tooltip,
    required this.color,
  });

  final IconData icon;
  final int count;
  final String tooltip;
  final Color color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      label: tooltip,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 2),
            Text(
              '$count',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Chevron extends StatelessWidget {
  const _Chevron({required this.row, required this.onPressed});

  final ForestRow row;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (!row.hasChildren) return const SizedBox(width: 18);
    return SizedBox(
      width: 18,
      height: 18,
      child: IconButton(
        padding: EdgeInsets.zero,
        iconSize: 16,
        tooltip: row.expanded ? 'Collapse' : 'Expand',
        onPressed: onPressed,
        icon: Icon(row.expanded ? Icons.expand_more : Icons.chevron_right),
      ),
    );
  }
}

/// Vertical indent guides, one per ancestor level.
class _IndentGuides extends StatelessWidget {
  const _IndentGuides({required this.depth, required this.color});

  final int depth;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: depth * kForestIndent,
    height: double.infinity,
    child: depth == 0
        ? null
        : CustomPaint(painter: _GuidePainter(depth, color)),
  );
}

class _GuidePainter extends CustomPainter {
  _GuidePainter(this.depth, this.color);

  final int depth;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var i = 0; i < depth; i++) {
      final x = i * kForestIndent + 9.5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_GuidePainter old) =>
      old.depth != depth || old.color != color;
}
