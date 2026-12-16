import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/code_font.dart';
import '../../theme/review_colors.dart';
import 'code_span.dart';
import 'comment_cards.dart';
import 'comment_composer.dart';
import 'diff_code_row.dart';
import 'diff_layout.dart';
import 'diff_model.dart';
import 'diff_parts.dart';

/// The diff of one block: line numbers, syntax-highlighted code that scrolls
/// horizontally as one, collapsed unchanged runs, call-site links, existing
/// threads, pending comments and the comment composer.
///
/// Purely presentational: every change is reported through callbacks and
/// comes back through the inputs.
class BlockDiffView extends StatefulWidget {
  const BlockDiffView({
    super.key,
    required this.block,
    required this.diff,
    this.file,
    this.headText,
    this.sideBySide = false,
    this.baseLabel = '',
    this.headLabel = '',
    this.resetContext = 0,
    this.onExpanded,
    this.graph,
    this.outgoing,
    this.headHighlights,
    this.baseHighlights,
    this.drafts = const [],
    this.comments = const [],
    this.allowCommentsOutsideHunks = false,
    this.headOnly = false,
    this.revealThread,
    this.onOpenBlock,
    this.onAddDraft,
    this.onUpdateDraft,
    this.onDeleteDraft,
    this.onReply,
    this.onTapLink,
    this.now,
  });

  final ChangeBlock block;
  final BlockDiff diff;

  /// The file and its reviewed contents provide context outside the block.
  final FileChange? file;
  final String? headText;
  final bool sideBySide;
  final String baseLabel;
  final String headLabel;
  final int resetContext;
  final VoidCallback? onExpanded;

  /// Used to name call-site link targets and, when [outgoing] is null, to
  /// find the block's outgoing edges.
  final ChangeGraph? graph;

  /// The block's outgoing call edges; defaults to `graph.outgoing(block.id)`.
  final List<CallEdge>? outgoing;

  /// Highlights of the file at head / base, by line.
  final FileHighlights? headHighlights;
  final FileHighlights? baseHighlights;

  /// Pending comments; those not anchored on this block's rows are ignored.
  final List<DraftComment> drafts;

  /// Existing review comments; grouped into threads, and those not anchored
  /// on this block's rows are ignored.
  final List<ReviewComment> comments;

  /// Allows comments on rows outside hunks (local reviews).
  final bool allowCommentsOutsideHunks;
  final bool headOnly;

  /// An explicit jump from the thread list, including repeated jumps to
  /// the same finding. Normal rebuilds leave the user's scroll offset alone.
  final ({int id, int request})? revealThread;

  /// Called with the target block id when a call-site link is activated.
  final ValueChanged<String>? onOpenBlock;

  /// Called when a comment is added. Commenting is disabled when null.
  final void Function(CommentAnchor anchor, String body)? onAddDraft;
  final void Function(String id, String body)? onUpdateDraft;
  final ValueChanged<String>? onDeleteDraft;

  /// Posts a reply to the thread whose root comment is [rootId]. Replying is
  /// disabled when null. A failed future is shown inline.
  final Future<void> Function(int rootId, String body)? onReply;

  /// Called with the destination of links in comment bodies.
  final ValueChanged<String>? onTapLink;

  /// The time relative timestamps are computed against; defaults to now.
  final DateTime? now;

  @override
  State<BlockDiffView> createState() => _BlockDiffViewState();
}

class _BlockDiffViewState extends State<BlockDiffView> {
  final ScrollController _vertical = ScrollController();
  final ScrollController _horizontal = ScrollController(
    keepScrollOffset: false,
  );
  final ValueNotifier<double> _hOffset = ValueNotifier(0);

  /// Used instead of [_hOffset] while everything fits, so a stale offset
  /// from a narrower window cannot leave the code shifted.
  static const _noOffset = AlwaysStoppedAnimation<double>(0);
  bool _scrollsHorizontally = false;
  final ValueNotifier<int?> _hovered = ValueNotifier(null);
  final TextEditingController _composerText = TextEditingController();
  final TextEditingController _editText = TextEditingController();
  final Map<int, ReplyState> _replies = {};
  final Map<int, BuildContext> _rowContexts = {};
  final _expandedRuns = <(int, int)>[];
  DiffContext? _contextRows;
  Map<int, CollapsedItem> _gaps = const {};
  int? _keepRow;

  late DiffModel _model;

  /// Inclusive row range of the open composer, and the row it grows from.
  (int, int)? _range;
  bool _pendingReveal = false;
  int? _rangeOrigin;
  bool _dragging = false;
  String? _editingDraft;

  @override
  void initState() {
    super.initState();
    _loadContext();
    _gaps = _contextRows?.gaps(widget.diff.rows) ?? const {};
    _model = _buildModel();
    _pendingReveal = widget.revealThread != null;
    _horizontal.addListener(() => _hOffset.value = _horizontal.offset);
  }

  @override
  void didUpdateWidget(BlockDiffView old) {
    super.didUpdateWidget(old);
    if (widget.revealThread != old.revealThread) {
      _pendingReveal = widget.revealThread != null;
    }
    final fileChanged =
        old.file != widget.file || old.headText != widget.headText;
    if (fileChanged) _loadContext();
    final blockChanged =
        fileChanged ||
        old.block.id != widget.block.id ||
        old.diff != widget.diff;
    if (blockChanged) {
      _gaps = _contextRows?.gaps(widget.diff.rows) ?? const {};
      _range = null;
      _rangeOrigin = null;
      _editingDraft = null;
      _hovered.value = null;
    }
    if (blockChanged || old.resetContext != widget.resetContext) {
      _keepRow = null;
      _expandedRuns.clear();
      if (_vertical.hasClients) _vertical.jumpTo(0);
      _resetHorizontal();
    } else if (old.sideBySide != widget.sideBySide) {
      _keepRow = _visibleRow();
      _resetHorizontal();
    }
    // Always rebuilt (linear in the rows): callers may mutate their comment
    // lists in place, so identity checks could miss changes.
    _model = _buildModel();
  }

  void _resetHorizontal() {
    if (_horizontal.hasClients) _horizontal.jumpTo(0);
    _hOffset.value = 0;
  }

  void _loadContext() {
    final file = widget.file;
    _contextRows =
        file == null || file.isBinary || file.path != widget.block.path
        ? null
        : DiffContext(file, widget.headText);
  }

  DiffRow _rowAt(int index) {
    final rows = widget.diff.rows;
    return index < rows.length
        ? rows[index]
        : _contextRows!.rowAt(index - rows.length);
  }

  int? _visibleRow() {
    if (!_vertical.hasClients || _vertical.offset == 0) return null;
    final position = _vertical.position;
    final pivot = position.pixels + position.viewportDimension * 0.18;
    var distance = double.infinity;
    int? nearest;
    for (final entry in _rowContexts.entries) {
      final box = entry.value.findRenderObject();
      if (box == null || !box.attached) continue;
      final top = RenderAbstractViewport.of(
        box,
      ).getOffsetToReveal(box, 0).offset;
      if ((top - pivot).abs() < distance) {
        distance = (top - pivot).abs();
        nearest = entry.key;
      }
    }
    return nearest;
  }

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    _hOffset.dispose();
    _hovered.dispose();
    _composerText.dispose();
    _editText.dispose();
    for (final r in _replies.values) {
      r.dispose();
    }
    super.dispose();
  }

  DiffModel _buildModel() => DiffModel(
    block: widget.block,
    rows: widget.diff.rows,
    outgoing:
        widget.outgoing ?? widget.graph?.outgoing(widget.block.id) ?? const [],
    graph: widget.graph,
    drafts: widget.drafts,
    comments: widget.comments,
    allowCommentsOutsideHunks: widget.allowCommentsOutsideHunks,
    headOnly: widget.headOnly,
  );

  void _openComposer(int row) {
    final range = _range;
    if (range != null && HardwareKeyboard.instance.isShiftPressed) {
      setState(() => _range = _model.clampRange(_rangeOrigin ?? range.$1, row));
      return;
    }
    setState(() {
      _range = (row, row);
      _rangeOrigin = row;
    });
  }

  void _dragTo(Offset global) {
    final origin = _rangeOrigin;
    if (!_dragging || origin == null) return;
    for (final MapEntry(key: index, value: ctx) in _rowContexts.entries) {
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final local = box.globalToLocal(global);
      if (local.dy >= 0 && local.dy < box.size.height) {
        if (widget.sideBySide &&
            _rowAt(index).kind != DiffRowKind.context &&
            !box.size.contains(local)) {
          continue;
        }
        if (index >= widget.diff.rows.length) continue;
        final range = _model.clampRange(origin, index);
        if (range != _range) setState(() => _range = range);
        return;
      }
    }
  }

  void _closeComposer() => setState(() {
    _range = null;
    _rangeOrigin = null;
  });

  void _submitComposer(String body) {
    final range = _range;
    if (range == null) return;
    widget.onAddDraft?.call(_model.anchorFor(range.$1, range.$2), body);
    _composerText.clear();
    _closeComposer();
  }

  ReplyState _reply(int rootId) => _replies[rootId] ??= ReplyState();

  Future<void> _sendReply(int rootId, String body) async {
    final reply = _reply(rootId);
    reply.update(sending: true, clearError: true);
    try {
      await widget.onReply!(rootId, body);
      if (!mounted) return;
      reply.text.clear();
      reply.update(open: false, sending: false);
    } on Object catch (e) {
      reply.update(sending: false, error: 'Could not post the reply: $e');
    }
  }

  double _charWidth(TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: '0000000000', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width / 10;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.diff.rows.isEmpty) {
      return EmptyDiffPlaceholder(block: widget.block);
    }
    final rows = widget.diff.rows;
    final range = _range;
    final rangeRows = range == null
        ? const <int>{}
        : {for (var i = range.$1; i <= range.$2; i++) i};
    final attached = {
      ..._model.threadsByRow.keys,
      ..._model.draftsByRow.keys,
      if (range != null) range.$2,
    };
    final unified = layoutDiff(
      rows,
      pinned: {...attached, ...rangeRows},
      attached: attached,
      expandedRuns: _expandedRuns,
      gaps: _gaps,
    );
    for (final item in unified) {
      if (item is RowItem && item.row >= rows.length) {
        _model.measure(_rowAt(item.row));
      }
    }
    final items = widget.sideBySide ? splitDiff(unified, _rowAt) : unified;
    final keepRow = _keepRow;
    _keepRow = null;
    if (_pendingReveal) {
      _pendingReveal = false;
      final target = widget.revealThread;
      for (final entry in _model.threadsByRow.entries) {
        if (entry.value.any((thread) => thread.root.id == target?.id)) {
          _revealRow(items, entry.key);
          break;
        }
      }
    } else if (keepRow != null) {
      _revealRow(items, keepRow);
    }
    final digits = _model.maxLineNumber.toString().length.clamp(3, 7);
    final metrics = GutterMetrics(
      split: widget.sideBySide,
      lineNumberWidth: digits * _charWidth(codeTextStyle(fontSize: 11.5)) + 14,
    );
    final contentWidth = _model.maxColumns * _charWidth(codeTextStyle()) + 40;

    return LayoutBuilder(
      builder: (context, constraints) {
        final extraWidth = widget.sideBySide
            ? (constraints.maxWidth + 1) / 2
            : 0.0;
        final codeViewport = constraints.maxWidth - extraWidth - metrics.width;
        final scrollsHorizontally = contentWidth > codeViewport;
        _scrollsHorizontally = scrollsHorizontally;
        return Column(
          children: [
            if (widget.sideBySide) _columnLabels(),
            Expanded(
              child: Listener(
                onPointerSignal: _onPointerSignal,
                onPointerPanZoomUpdate: (e) =>
                    _scrollHorizontally(-e.panDelta.dx),
                child: SelectionArea(
                  child: ListView.builder(
                    controller: _vertical,
                    itemCount: items.length,
                    padding: const EdgeInsets.only(bottom: 24),
                    itemBuilder: (context, i) =>
                        _item(items[i], metrics, rangeRows),
                  ),
                ),
              ),
            ),
            if (scrollsHorizontally)
              HorizontalCodeScrollbar(
                controller: _horizontal,
                leading: metrics.width,
                contentWidth: contentWidth + extraWidth,
              ),
          ],
        );
      },
    );
  }

  // A distant row is not built yet. Jump by visible row count (collapsed
  // runs are a single item), then align the actual mounted row. Other
  // threads have variable height, so refine from the nearest mounted row.
  void _revealRow(List<DiffItem> items, int row) {
    final request = widget.revealThread;
    final diff = widget.diff;
    final positions = <int, int>{};
    for (final (i, item) in items.indexed) {
      if (item is RowItem) positions[item.row] = i;
      if (item is SplitItem) {
        if (item.before case final left?) positions[left] = i;
        if (item.after case final right?) positions[right] = i;
      }
    }
    final target = positions[row];
    if (target == null) return;
    void align(int attempts) {
      if (!mounted ||
          !_vertical.hasClients ||
          request != widget.revealThread ||
          diff != widget.diff) {
        return;
      }
      final offset = _vertical.position;
      final box = _rowContexts[row]?.findRenderObject();
      if (box != null && box.attached) {
        unawaited(offset.ensureVisible(box, alignment: 0.18));
        return;
      }
      if (attempts == 0) return;
      var estimate = target * kCodeRowHeight;
      var distance = items.length;
      for (final entry in _rowContexts.entries) {
        final index = positions[entry.key];
        if (index == null || (index - target).abs() >= distance) continue;
        final object = entry.value.findRenderObject();
        if (object == null || !object.attached) continue;
        distance = (index - target).abs();
        final viewport = RenderAbstractViewport.of(object);
        estimate =
            viewport.getOffsetToReveal(object, 0).offset +
            (target - index) * kCodeRowHeight;
      }
      final next = (estimate - offset.viewportDimension * 0.18).clamp(
        0.0,
        offset.maxScrollExtent,
      );
      if ((offset.pixels - next).abs() < 0.5) return;
      offset.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback((_) => align(attempts - 1));
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => align(6));
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    var dx = event.scrollDelta.dx;
    if (dx == 0 && HardwareKeyboard.instance.isShiftPressed) {
      dx = event.scrollDelta.dy;
    }
    if (dx != 0) _scrollHorizontally(dx);
  }

  void _scrollHorizontally(double dx) {
    if (!_horizontal.hasClients || dx == 0) return;
    final p = _horizontal.position;
    _horizontal.jumpTo(
      (p.pixels + dx).clamp(p.minScrollExtent, p.maxScrollExtent),
    );
  }

  void _expand(CollapsedItem item, {bool? up}) {
    widget.onExpanded?.call();
    final partial = up != null && item.count > kExpandLines;
    final start = partial && up ? item.end - kExpandLines : item.start;
    final end = partial && !up ? item.start + kExpandLines : item.end;
    setState(() {
      _expandedRuns
        ..add((start, end))
        ..sort((a, b) => a.$1.compareTo(b.$1));
    });
    // A click at the bottom of the viewport can otherwise reveal code
    // entirely below the fold. Scroll only as far as needed to show it.
    final last = start + (end - start).clamp(1, kExpandLines) - 1;
    final diff = widget.diff;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_vertical.hasClients || widget.diff != diff) return;
      final box = _rowContexts[last]?.findRenderObject();
      if (box == null || !box.attached) return;
      final position = _vertical.position;
      final bottom = RenderAbstractViewport.of(box).getOffsetToReveal(box, 1);
      // Keep the down arrow available for another click.
      final margin = end < item.end ? DiffCollapsedRow.height : 0.0;
      if (bottom.offset + margin > position.pixels) {
        position.jumpTo(
          (bottom.offset + margin).clamp(0.0, position.maxScrollExtent),
        );
      }
    });
  }

  Widget _pair(Widget before, Widget after) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: before),
      VerticalDivider(
        width: 1,
        thickness: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
      Expanded(child: after),
    ],
  );

  Widget _columnLabels() {
    final theme = Theme.of(context);
    Widget label(String title, String ref) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          ref.isEmpty ? title : '$title  ·  $ref',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerLow,
      child: SizedBox(
        height: 26,
        child: _pair(
          label('Before', widget.baseLabel),
          label('After', widget.headLabel),
        ),
      ),
    );
  }

  Widget _cell(
    int? index,
    GutterMetrics metrics,
    Set<int> rangeRows, [
    DiffSide? side,
  ]) {
    if (index == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
      );
    }
    final row = _rowAt(index);
    final code = _codeRow(index, row, metrics, rangeRows, side);
    // Both cells of an unchanged pair represent a single comment anchor.
    if (side == DiffSide.base && row.kind == DiffRowKind.context) return code;
    return RowSlot(index: index, registry: _rowContexts, child: code);
  }

  Widget _item(DiffItem item, GutterMetrics metrics, Set<int> rangeRows) {
    switch (item) {
      case CollapsedItem():
        return DiffCollapsedRow(
          count: item.count,
          surrounding: item.surrounding,
          onExpand: () => _expand(item),
          onExpandUp: item.canExpandUp ? () => _expand(item, up: true) : null,
          onExpandDown: item.canExpandDown
              ? () => _expand(item, up: false)
              : null,
        );
      case SplitItem(:final before, :final after):
        return SizedBox(
          height: kCodeRowHeight,
          child: _pair(
            _cell(before, metrics, rangeRows, DiffSide.base),
            _cell(after, metrics, rangeRows, DiffSide.head),
          ),
        );
      case AttachmentItem(:final row):
        return Padding(
          // Aligned with the first character of the code (its 4 px inset).
          padding: EdgeInsets.fromLTRB(metrics.width + 4, 6, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: _attachments(row),
          ),
        );
      case RowItem(:final row):
        final r = _rowAt(row);
        if (r.kind == DiffRowKind.gap) {
          return DiffGapRow(hiddenLines: r.hiddenLines);
        }
        return _cell(row, metrics, rangeRows);
    }
  }

  Widget _codeRow(
    int index,
    DiffRow row,
    GutterMetrics metrics,
    Set<int> rangeRows,
    DiffSide? column,
  ) {
    final colors = ReviewColors.of(context);
    final commentingEnabled = widget.onAddDraft != null;
    final surrounding = index >= widget.diff.rows.length;
    final oldContext =
        column == DiffSide.base && row.kind == DiffRowKind.context;
    final canComment =
        commentingEnabled &&
        !surrounding &&
        !oldContext &&
        _model.commentable[index];
    final span = buildCodeSpan(
      text: row.text,
      tokens: _model.tokensFor(
        row,
        widget.baseHighlights,
        widget.headHighlights,
        column: column,
      ),
      links: _model.linksByRow[index] ?? const [],
      colors: colors,
      linkBuilder: (text, style, link) => CallSiteLink(
        text: text,
        style: codeTextStyle(
          color: Theme.of(context).colorScheme.onSurface,
        ).merge(style),
        tooltip: link.tooltip,
        onTap: widget.onOpenBlock == null
            ? null
            : () => widget.onOpenBlock!(link.edge.to),
      ),
    );
    return DiffCodeRow(
      row: row,
      column: column,
      index: index,
      code: span,
      metrics: metrics,
      horizontal: _scrollsHorizontally ? _hOffset : _noOffset,
      hoveredRow: _hovered,
      selected: rangeRows.contains(index),
      coveredBy: _model.draftCoveredRows.contains(index)
          ? colors.draftBorder
          : _model.threadCoveredRows.contains(index)
          ? Theme.of(context).colorScheme.outline
          : null,
      notCommentableReason: !commentingEnabled
          ? null
          : surrounding
          ? 'Surrounding code outside the selected block is read-only'
          : oldContext && _model.commentable[index]
          ? 'Comment on unchanged code in the After column'
          : widget.headOnly && row.side == DiffSide.base
          ? 'Entire comments must be on the new side of the diff'
          : kNotCommentableMessage,
      actions: !canComment
          ? null
          : RowCommentActions(
              onTap: () => _openComposer(index),
              onDragStart: () => setState(() {
                _dragging = true;
                _range = (index, index);
                _rangeOrigin = index;
              }),
              onDragUpdate: _dragTo,
              onDragEnd: () => _dragging = false,
            ),
    );
  }

  List<Widget> _attachments(int row) {
    final colors = ReviewColors.of(context);
    final now = widget.now ?? DateTime.now();
    final range = _range;
    return [
      for (final t in _model.threadsByRow[row] ?? const <ReviewThread>[])
        ThreadCard(
          key: ValueKey('thread-${t.root.id}'),
          thread: t,
          reply: _reply(t.root.id),
          now: now,
          onTapLink: widget.onTapLink,
          onSubmitReply: widget.onReply == null || !t.root.canReply
              ? null
              : (body) => _sendReply(t.root.id, body),
        ),
      for (final d in _model.draftsByRow[row] ?? const <DraftComment>[])
        DraftCard(
          key: ValueKey('draft-${d.id}'),
          draft: d,
          editing: _editingDraft == d.id,
          editController: _editText,
          onTapLink: widget.onTapLink,
          onEdit: widget.onUpdateDraft == null
              ? null
              : () => setState(() {
                  _editingDraft = d.id;
                  _editText.text = d.body;
                }),
          onCancelEdit: () => setState(() => _editingDraft = null),
          onSave: (body) {
            widget.onUpdateDraft?.call(d.id, body);
            setState(() => _editingDraft = null);
          },
          onDelete: widget.onDeleteDraft == null
              ? null
              : () => widget.onDeleteDraft!(d.id),
        ),
      if (range != null && range.$2 == row)
        CommentFrame(
          key: const ValueKey('composer'),
          color: colors.commentSurface,
          borderColor: Theme.of(context).colorScheme.primary,
          child: CommentComposer(
            controller: _composerText,
            title: _composerTitle(range),
            submitLabel: 'Add review comment',
            onSubmit: _submitComposer,
            onCancel: _closeComposer,
          ),
        ),
    ];
  }

  String _composerTitle((int, int) range) {
    final anchor = _model.anchorFor(range.$1, range.$2);
    return rangeLabel(anchor) == null
        ? 'Commenting on line ${anchor.line}${anchor.side == DiffSide.base ? ' (old)' : ''}'
        : 'Commenting on ${rangeLabel(anchor)!.toLowerCase()}';
  }
}
