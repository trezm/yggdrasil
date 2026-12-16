import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/code_font.dart';
import '../../theme/review_colors.dart';
import '../common/block_labels.dart';

/// A quiet separator for a gap row: "⋯ 120 lines not shown".
class DiffGapRow extends StatelessWidget {
  const DiffGapRow({super.key, required this.hiddenLines});

  final int hiddenLines;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final label = hiddenLines > 0
        ? '$hiddenLines line${hiddenLines == 1 ? '' : 's'} not shown'
        : 'Lines not shown';
    return SelectionContainer.disabled(
      child: Container(
        height: kCodeRowHeight + 4,
        color: colors.gapRow,
        padding: const EdgeInsets.only(left: 12),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Icon(Icons.more_horiz, size: 15, color: colors.gapText),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: colors.gapText),
            ),
          ],
        ),
      ),
    );
  }
}

/// Directional controls reveal the lines nearest the neighbouring code.
/// The count in the middle still opens the whole gap in one click.
class DiffCollapsedRow extends StatelessWidget {
  static const height = 30.0;

  const DiffCollapsedRow({
    super.key,
    required this.count,
    required this.onExpand,
    this.onExpandUp,
    this.onExpandDown,
    this.surrounding = false,
  });

  final int count;
  final VoidCallback onExpand;
  final VoidCallback? onExpandUp;
  final VoidCallback? onExpandDown;
  final bool surrounding;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final noun = count == 1 ? 'line' : 'lines';
    final label = surrounding
        ? '$count surrounding $noun'
        : '$count unchanged $noun';
    return SelectionContainer.disabled(
      child: Material(
        color: colors.gapRow,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 490;
            Widget action(String title, IconData icon, VoidCallback callback) =>
                Tooltip(
                  message: title,
                  child: InkWell(
                    onTap: callback,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 16, color: scheme.primary),
                          if (!compact) ...[
                            const SizedBox(width: 5),
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
            return SizedBox(
              height: height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (onExpandUp case final up?)
                    action('Expand up', Icons.keyboard_arrow_up, up),
                  if (onExpandDown case final down?)
                    action('Expand down', Icons.keyboard_arrow_down, down),
                  VerticalDivider(
                    width: 1,
                    indent: 6,
                    endIndent: 6,
                    color: scheme.outlineVariant,
                  ),
                  Expanded(
                    child: Tooltip(
                      message: 'Show all $count $noun',
                      child: InkWell(
                        onTap: onExpand,
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            Icon(
                              Icons.unfold_more,
                              size: 15,
                              color: colors.gapText,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.gapText,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Shown instead of rows for blocks without a textual diff.
class EmptyDiffPlaceholder extends StatelessWidget {
  const EmptyDiffPlaceholder({super.key, required this.block});

  final ChangeBlock block;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final previous = block.previousPath;
    final message = previous != null && previous != block.path
        ? 'Renamed from $previous without content changes.'
        : block.kind == BlockKind.file
        ? 'No textual diff for ${baseName(block.path)} '
              '(binary file or metadata-only change).'
        : 'No lines to show for this block.';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.insert_drive_file_outlined,
            size: 28,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// A call-site link inside a code line.
class CallSiteLink extends StatelessWidget {
  const CallSiteLink({
    super.key,
    required this.text,
    required this.style,
    required this.tooltip,
    required this.onTap,
  });

  final String text;
  final TextStyle style;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Semantics(
          link: true,
          label: tooltip,
          child: Text(text, style: style, softWrap: false, maxLines: 1),
        ),
      ),
    ),
  );
}

/// Registers its context under [index] while mounted, so a drag can find the
/// row under the pointer.
class RowSlot extends StatefulWidget {
  const RowSlot({
    super.key,
    required this.index,
    required this.registry,
    required this.child,
  });

  final int index;
  final Map<int, BuildContext> registry;
  final Widget child;

  @override
  State<RowSlot> createState() => _RowSlotState();
}

class _RowSlotState extends State<RowSlot> {
  @override
  void initState() {
    super.initState();
    widget.registry[widget.index] = context;
  }

  @override
  void didUpdateWidget(RowSlot old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index &&
        identical(old.registry[old.index], context)) {
      old.registry.remove(old.index);
    }
    widget.registry[widget.index] = context;
  }

  @override
  void dispose() {
    if (identical(widget.registry[widget.index], context)) {
      widget.registry.remove(widget.index);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The horizontal scrollbar of the code area, offset past the gutter.
class HorizontalCodeScrollbar extends StatelessWidget {
  const HorizontalCodeScrollbar({
    super.key,
    required this.controller,
    required this.leading,
    required this.contentWidth,
  });

  final ScrollController controller;
  final double leading;
  final double contentWidth;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 12,
    child: Row(
      children: [
        SizedBox(width: leading),
        Expanded(
          child: Scrollbar(
            controller: controller,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: contentWidth, height: 12),
            ),
          ),
        ),
      ],
    ),
  );
}
