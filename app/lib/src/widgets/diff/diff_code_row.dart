import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/code_font.dart';
import '../../theme/review_colors.dart';

/// Tooltip on the gutter of rows that cannot be commented on.
const String kNotCommentableMessage =
    'Comments can only be added on lines inside the diff’s hunks';

/// Fixed column widths of the diff gutter.
@immutable
final class GutterMetrics {
  const GutterMetrics({required this.lineNumberWidth, this.split = false});

  final bool split;

  /// Width of one line-number column.
  final double lineNumberWidth;

  /// Width of the "+" comment button slot.
  static const double buttonWidth = 22;

  /// Width of the `+`/`−` marker column.
  static const double markerWidth = 16;

  /// Total gutter width; code starts here.
  double get width =>
      (split ? 1 : 2) * lineNumberWidth + buttonWidth + markerWidth;
}

/// Interaction hooks of a commentable row.
@immutable
final class RowCommentActions {
  const RowCommentActions({
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  /// Opens the composer on this row (or extends the range with Shift).
  final VoidCallback onTap;

  /// Starts a range selection on this row.
  final VoidCallback onDragStart;

  /// The pointer moved to [globalPosition] while selecting a range.
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
}

/// One line of the diff: line numbers, comment button, marker and code.
///
/// The code is painted shifted left by [horizontal]'s offset and clipped, so
/// every row scrolls horizontally in lockstep while the gutter stays fixed.
class DiffCodeRow extends StatelessWidget {
  const DiffCodeRow({
    super.key,
    required this.row,
    required this.code,
    required this.metrics,
    required this.horizontal,
    required this.index,
    required this.hoveredRow,
    required this.selected,
    this.column,
    this.actions,
    this.notCommentableReason,
    this.coveredBy,
  });

  final DiffRow row;
  final DiffSide? column;
  final InlineSpan code;
  final GutterMetrics metrics;

  /// Shared horizontal offset of the code area.
  final ValueListenable<double> horizontal;

  /// Index of this row in the block's rows.
  final int index;

  /// The index of the row under the pointer; this row sets and clears it.
  final ValueNotifier<int?> hoveredRow;

  /// Whether the row is part of the comment range being composed.
  final bool selected;

  /// Null when the row cannot be commented on.
  final RowCommentActions? actions;

  /// Shown as the gutter's tooltip when [actions] is null.
  final String? notCommentableReason;

  /// The accent of the multi-line comment or draft that spans this row, if
  /// any; drawn as a bar at the start of the code.
  final Color? coveredBy;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final (rowColor, gutterColor, marker, markerColor) = switch (row.kind) {
      DiffRowKind.added => (
        colors.addedRow,
        colors.addedGutter,
        '+',
        colors.addedAccent,
      ),
      DiffRowKind.removed => (
        colors.removedRow,
        colors.removedGutter,
        '−',
        colors.removedAccent,
      ),
      _ => (null, null, '', colors.gutterText),
    };
    final numberStyle = codeTextStyle(color: colors.gutterText, fontSize: 11.5);
    Widget number(int? n) => SizedBox(
      width: metrics.lineNumberWidth,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(
          n?.toString() ?? '',
          textAlign: TextAlign.right,
          style: numberStyle,
          maxLines: 1,
        ),
      ),
    );

    Widget gutter = ColoredBox(
      color: selected ? Colors.transparent : gutterColor ?? Colors.transparent,
      child: Row(
        children: [
          if (column != DiffSide.head) number(row.baseLine),
          if (column != DiffSide.base) number(row.headLine),
          SizedBox(
            width: GutterMetrics.buttonWidth,
            child: actions == null
                ? null
                : _AddCommentButton(
                    actions: actions!,
                    hoveredRow: hoveredRow,
                    index: index,
                    line: row.kind == DiffRowKind.removed
                        ? '${row.line} (old)'
                        : '${row.line}',
                  ),
          ),
        ],
      ),
    );
    if (actions == null && notCommentableReason != null) {
      gutter = Tooltip(message: notCommentableReason, child: gutter);
    }
    return MouseRegion(
      onEnter: (_) => hoveredRow.value = index,
      onExit: (_) {
        if (hoveredRow.value == index) hoveredRow.value = null;
      },
      child: SizedBox(
        height: kCodeRowHeight,
        child: ValueListenableBuilder<int?>(
          valueListenable: hoveredRow,
          builder: (context, hovered, child) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color: hovered == index && !selected ? colors.hoverRow : null,
              border: selected
                  ? Border(
                      left: BorderSide(
                        color: Theme.of(context).colorScheme.primary,
                        width: 3,
                      ),
                    )
                  : null,
            ),
            child: child,
          ),
          child: ColoredBox(
            // The comment range is painted under the text so it stays legible.
            color: selected
                ? Color.alphaBlend(
                    colors.selectedRow.withValues(alpha: 0.85),
                    rowColor ?? Colors.transparent,
                  )
                : rowColor ?? Colors.transparent,
            child: Row(
              children: [
                SelectionContainer.disabled(
                  child: Row(
                    children: [
                      gutter,
                      SizedBox(
                        width: GutterMetrics.markerWidth,
                        child: Text(
                          marker,
                          textAlign: TextAlign.center,
                          style: codeTextStyle(
                            color: markerColor,
                          ).copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: coveredBy == null
                          ? null
                          : Border(
                              left: BorderSide(color: coveredBy!, width: 3),
                            ),
                    ),
                    child: _ScrolledCode(code: code, horizontal: horizontal),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrolledCode extends StatelessWidget {
  const _ScrolledCode({required this.code, required this.horizontal});

  final InlineSpan code;
  final ValueListenable<double> horizontal;

  @override
  Widget build(BuildContext context) {
    final style = codeTextStyle(color: Theme.of(context).colorScheme.onSurface);
    return ClipRect(
      child: ValueListenableBuilder<double>(
        valueListenable: horizontal,
        builder: (context, dx, child) =>
            Transform.translate(offset: Offset(-dx, 0), child: child),
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 24),
            child: Text.rich(
              TextSpan(style: style, children: [code]),
              softWrap: false,
              maxLines: 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _AddCommentButton extends StatelessWidget {
  const _AddCommentButton({
    required this.actions,
    required this.hoveredRow,
    required this.index,
    required this.line,
  });

  final RowCommentActions actions;
  final ValueListenable<int?> hoveredRow;
  final int index;

  /// The line as shown to the user, e.g. `42` or `17 (old)`.
  final String line;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onPanStart: (_) => actions.onDragStart(),
      onPanUpdate: (d) => actions.onDragUpdate(d.globalPosition),
      onPanEnd: (_) => actions.onDragEnd(),
      onPanCancel: actions.onDragEnd,
      child: Tooltip(
        message:
            'Add a comment on line $line (drag or Shift+click to select lines)',
        child: _RevealOnHoverOrFocus(
          hoveredRow: hoveredRow,
          index: index,
          child: Material(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(4),
            child: InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: actions.onTap,
              child: SizedBox(
                width: 18,
                height: 18,
                child: Icon(
                  Icons.add,
                  size: 14,
                  color: scheme.onPrimary,
                  semanticLabel: 'Add a comment on line $line',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows [child] only while the row is hovered or the child has focus; it
/// stays hit-testable and focusable so keyboard users can reach it.
class _RevealOnHoverOrFocus extends StatefulWidget {
  const _RevealOnHoverOrFocus({
    required this.hoveredRow,
    required this.index,
    required this.child,
  });

  final ValueListenable<int?> hoveredRow;
  final int index;
  final Widget child;

  @override
  State<_RevealOnHoverOrFocus> createState() => _RevealOnHoverOrFocusState();
}

class _RevealOnHoverOrFocusState extends State<_RevealOnHoverOrFocus> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (f) => setState(() => _focused = f),
    child: Center(
      child: ValueListenableBuilder<int?>(
        valueListenable: widget.hoveredRow,
        builder: (context, hovered, child) => Opacity(
          opacity: hovered == widget.index || _focused ? 1 : 0,
          child: child,
        ),
        child: widget.child,
      ),
    ),
  );
}
