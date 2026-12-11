import 'package:material_ui/material_ui.dart';

/// Two panes side by side with a draggable divider. The left pane's width
/// survives rebuilds and is clamped to [minLeft] and half the window.
class SplitView extends StatefulWidget {
  const SplitView({
    super.key,
    required this.left,
    required this.right,
    this.initialLeft = 360,
    this.minLeft = 220,
    this.minRight = 360,
  });

  final Widget left;
  final Widget right;
  final double initialLeft;
  final double minLeft;
  final double minRight;

  @override
  State<SplitView> createState() => _SplitViewState();
}

class _SplitViewState extends State<SplitView> {
  late double _left = widget.initialLeft;

  static const _handleWidth = 7.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final max = (constraints.maxWidth - widget.minRight).clamp(
          widget.minLeft,
          double.infinity,
        );
        final left = _left.clamp(widget.minLeft, max);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: left, child: widget.left),
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                key: const ValueKey('split-handle'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => setState(
                  () => _left = (left + d.delta.dx).clamp(widget.minLeft, max),
                ),
                child: SizedBox(
                  width: _handleWidth,
                  child: Center(
                    child: VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: scheme.outlineVariant,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: widget.right),
          ],
        );
      },
    );
  }
}
