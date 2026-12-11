import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/review_colors.dart';
import '../common/block_labels.dart';

/// The header of the diff pane: what the block is, where it lives, its size,
/// the "Viewed" toggle, and navigation to its callers and callees.
class BlockHeader extends StatelessWidget {
  const BlockHeader({
    super.key,
    required this.block,
    this.graph,
    this.viewed = false,
    this.onViewedChanged,
    this.onOpenBlock,
    this.onTapLocation,
  });

  final ChangeBlock block;

  /// Source of the "Called by" / "Calls" rows; both are hidden when null.
  final ChangeGraph? graph;
  final bool viewed;
  final ValueChanged<bool>? onViewedChanged;

  /// Called with a caller's / callee's block id when its chip is activated.
  final ValueChanged<String>? onOpenBlock;

  /// Called when the `path:line` location is activated (copy / open).
  final VoidCallback? onTapLocation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final line = block.headSpan?.start ?? block.baseSpan?.start;
    final location = line == null ? block.path : '${block.path}:$line';
    final incoming = graph?.incoming(block.id) ?? const <CallEdge>[];
    final outgoing = graph?.outgoing(block.id) ?? const <CallEdge>[];
    final accent = changeTypeColor(colors, block.changeType);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            children: [
              BlockKindIcon(block: block, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: SelectableText.rich(
                  qualifiedNameSpan(
                    context,
                    block,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  maxLines: 1,
                ),
              ),
              const SizedBox(width: 10),
              _Pill(
                label:
                    '${changeTypeLabel(block.changeType)} ${blockKindNoun(block)}',
                color: accent,
              ),
              const Spacer(),
              ChangeCounts(
                additions: block.additions,
                deletions: block.deletions,
                fontSize: 13,
              ),
              const SizedBox(width: 12),
              FilterChip(
                label: Text('Viewed', style: theme.textTheme.labelMedium),
                selected: viewed,
                showCheckmark: true,
                visualDensity: const VisualDensity(
                  horizontal: -2,
                  vertical: -4,
                ),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                tooltip: viewed ? 'Mark as not viewed' : 'Mark as viewed',
                onSelected: onViewedChanged,
              ),
            ],
          ),
          Tooltip(
            message: 'Copy location',
            child: InkWell(
              onTap: onTapLocation,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                child: Text(
                  location,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.dimmedText,
                    decoration: onTapLocation == null
                        ? null
                        : TextDecoration.underline,
                    decorationColor: colors.dimmedText.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
          ),
          if (incoming.isNotEmpty)
            _EdgeRow(
              label: 'Called by',
              edges: incoming,
              targetOf: (e) => e.from,
              graph: graph!,
              onOpenBlock: onOpenBlock,
            ),
          if (outgoing.isNotEmpty)
            _EdgeRow(
              label: 'Calls',
              edges: outgoing,
              targetOf: (e) => e.to,
              graph: graph!,
              onOpenBlock: onOpenBlock,
            ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      border: Border.all(color: color.withValues(alpha: 0.5)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
    ),
  );
}

class _EdgeRow extends StatelessWidget {
  const _EdgeRow({
    required this.label,
    required this.edges,
    required this.targetOf,
    required this.graph,
    required this.onOpenBlock,
  });

  final String label;
  final List<CallEdge> edges;
  final String Function(CallEdge) targetOf;
  final ChangeGraph graph;
  final ValueChanged<String>? onOpenBlock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.dimmedText,
              ),
            ),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final e in edges)
                if (graph.blocks[targetOf(e)] case final target?)
                  _EdgeChip(
                    target: target,
                    ambiguous: e.confidence == EdgeConfidence.ambiguous,
                    onPressed: onOpenBlock == null
                        ? null
                        : () => onOpenBlock!(target.id),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EdgeChip extends StatelessWidget {
  const _EdgeChip({
    required this.target,
    required this.ambiguous,
    required this.onPressed,
  });

  final ChangeBlock target;
  final bool ambiguous;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final chip = ActionChip(
      avatar: BlockKindIcon(block: target, size: 14),
      label: Text.rich(
        TextSpan(
          children: [
            qualifiedNameSpan(
              context,
              target,
              style: theme.textTheme.bodySmall?.copyWith(
                color: ambiguous
                    ? colors.dimmedText
                    : theme.colorScheme.onSurface,
                fontStyle: ambiguous ? FontStyle.italic : null,
              ),
            ),
            if (ambiguous) const TextSpan(text: ' ?'),
          ],
        ),
      ),
      side: ambiguous
          ? BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            )
          : null,
      onPressed: onPressed,
      visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.only(left: 2, right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 4),
    );
    return Tooltip(
      message: ambiguous
          ? '${target.qualifiedName} — name-only match, may be a different definition'
          : '${target.qualifiedName} (${target.path})',
      child: chip,
    );
  }
}
