import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/review_colors.dart';
import 'forest_controller.dart';
import 'forest_row_tile.dart';

/// The tree pane: a filter field, review progress and the virtualised forest
/// of changed blocks in three sections.
///
/// Keyboard (when focused): ↑/↓ move the selection through visible rows,
/// ←/→ collapse/expand (← on a collapsed row selects its parent), Space
/// toggles "viewed".
class ForestView extends StatefulWidget {
  const ForestView({
    super.key,
    required this.controller,
    required this.onSelect,
    required this.onViewedChanged,
    this.selectedBlockId,
    this.viewed = const {},
    this.draftCounts = const {},
    this.threadCounts = const {},
    this.focusNode,
    this.filterFocusNode,
  });

  /// Holds the forest, the graph and the view state.
  final ForestController controller;

  /// The block shown in the diff pane.
  final String? selectedBlockId;

  /// Ids of blocks marked as viewed.
  final Set<String> viewed;

  /// Pending comments / existing threads per block id.
  final Map<String, int> draftCounts;
  final Map<String, int> threadCounts;

  /// Called with the block id when a row is activated. Repeat rows select
  /// the block they repeat.
  final ValueChanged<String> onSelect;

  /// Called when the "viewed" checkbox of a block is toggled.
  final void Function(String blockId, bool viewed) onViewedChanged;

  /// Focus node of the tree list. Created internally when null.
  final FocusNode? focusNode;

  /// Focus node of the filter field, so a shortcut can focus it.
  final FocusNode? filterFocusNode;

  @override
  State<ForestView> createState() => _ForestViewState();
}

class _ForestViewState extends State<ForestView> {
  FocusNode? _ownFocusNode;
  final TextEditingController _filter = TextEditingController();

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode(debugLabel: 'forest'));

  ForestController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _filter.text = _c.filter;
    _c.addListener(_onController);
  }

  @override
  void didUpdateWidget(ForestView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _filter.text = widget.controller.filter;
    }
  }

  @override
  void dispose() {
    _c.removeListener(_onController);
    _filter.dispose();
    _ownFocusNode?.dispose();
    super.dispose();
  }

  void _onController() {
    if (_filter.text != _c.filter) _filter.text = _c.filter;
    setState(() {});
  }

  void _select(ForestRow row) {
    _c.cursorKey = row.key;
    widget.onSelect(row.blockId!);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _c.scrollToKey(row.key),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final rows = _c.rows;
    final at = widget.selectedBlockId == null
        ? -1
        : _c.indexOfBlock(widget.selectedBlockId!);
    final current = at >= 0 ? rows[at] : null;
    final key = event.logicalKey;
    int? move(int from, int step) {
      for (var i = from + step; i >= 0 && i < rows.length; i += step) {
        if (!rows[i].isHeader) return i;
      }
      return null;
    }

    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final target = move(at < 0 && step < 0 ? rows.length : at, step);
      if (target != null) _select(rows[target]);
      return KeyEventResult.handled;
    }
    if (current == null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (current.hasChildren && !current.expanded) {
        _c.setExpanded(current.blockId!, true);
      } else if (current.hasChildren) {
        final child = move(at, 1);
        if (child != null) _select(rows[child]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (current.hasChildren && current.expanded && !_c.isFiltering) {
        _c.setExpanded(current.blockId!, false);
      } else if (current.parentKey != null) {
        final parent = rows.indexWhere((r) => r.key == current.parentKey);
        if (parent >= 0) _select(rows[parent]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      final id = current.blockId!;
      widget.onViewedChanged(id, !widget.viewed.contains(id));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _c.rows;
    final selectedIndex = widget.selectedBlockId == null
        ? -1
        : _c.indexOfBlock(widget.selectedBlockId!);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ForestHeader(
            filter: _filter,
            focusNode: widget.filterFocusNode,
            onFilterChanged: (v) => _c.filter = v,
            viewed: widget.viewed.where(_c.graph.blocks.containsKey).length,
            total: _c.graph.blocks.length,
          ),
          const Divider(),
          Expanded(
            child: rows.isEmpty
                ? _EmptyState(filter: _c.filter)
                : Focus(
                    focusNode: _focusNode,
                    onKeyEvent: _onKey,
                    child: ListView.builder(
                      controller: _c.scrollController,
                      itemExtent: ForestController.rowExtent,
                      itemCount: rows.length,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemBuilder: (context, i) {
                        final row = rows[i];
                        if (row.isHeader) return ForestSectionHeader(row: row);
                        final id = row.blockId!;
                        final block = _c.graph.blocks[id];
                        if (block == null) return const SizedBox.shrink();
                        return ForestNodeTile(
                          key: ValueKey(row.key),
                          row: row,
                          block: block,
                          selected: i == selectedIndex,
                          viewed: widget.viewed.contains(id),
                          draftCount: widget.draftCounts[id] ?? 0,
                          threadCount: widget.threadCounts[id] ?? 0,
                          onTap: () {
                            _focusNode.requestFocus();
                            _select(row);
                          },
                          onToggleExpanded: () =>
                              _c.setExpanded(id, !row.expanded),
                          onViewedChanged: (v) => widget.onViewedChanged(id, v),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ForestHeader extends StatelessWidget {
  const _ForestHeader({
    required this.filter,
    required this.focusNode,
    required this.onFilterChanged,
    required this.viewed,
    required this.total,
  });

  final TextEditingController filter;
  final FocusNode? focusNode;
  final ValueChanged<String> onFilterChanged;
  final int viewed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: filter,
            focusNode: focusNode,
            onChanged: onFilterChanged,
            style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: 'Filter by name or path',
              prefixIcon: const Icon(Icons.search, size: 16),
              prefixIconConstraints: const BoxConstraints(minWidth: 30),
              suffixIcon: ListenableBuilder(
                listenable: filter,
                builder: (context, _) => filter.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear filter',
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          filter.clear();
                          onFilterChanged('');
                        },
                      ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'Review progress',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.dimmedText,
                ),
              ),
              const Spacer(),
              Text(
                '$viewed / $total viewed',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : viewed / total,
              minHeight: 3,
              color: colors.addedAccent,
              semanticsLabel: 'Review progress: $viewed of $total viewed',
              semanticsValue:
                  '${total == 0 ? 0 : (viewed * 100 / total).round()}',
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});

  final String filter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = filter.trim().isEmpty
        ? 'No changes'
        : 'No blocks match “${filter.trim()}”';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
