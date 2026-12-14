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
  final ScrollController _horizontal = ScrollController();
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
  final Set<int> _expandedRuns = {};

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
    if (old.block.id != widget.block.id || old.diff != widget.diff) {
      _range = null;
      _rangeOrigin = null;
      _editingDraft = null;
      _expandedRuns.clear();
      _hovered.value = null;
      if (_vertical.hasClients) _vertical.jumpTo(0);
      if (_horizontal.hasClients) _horizontal.jumpTo(0);
    }
    // Always rebuilt (linear in the rows): callers may mutate their comment
    // lists in place, so identity checks could miss changes.
    _model = _buildModel();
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
    final items = layoutDiff(
      rows,
      pinned: {...attached, ...rangeRows},
      attached: attached,
      expandedRuns: _expandedRuns,
    );
    if (_pendingReveal) {
      _pendingReveal = false;
      final target = widget.revealThread;
      for (final entry in _model.threadsByRow.entries) {
        if (entry.value.any((thread) => thread.root.id == target?.id)) {
          _revealRow(items, entry.key);
          break;
        }
      }
    }
    final digits = _model.maxLineNumber.toString().length.clamp(3, 7);
    final metrics = GutterMetrics(
      lineNumberWidth: digits * _charWidth(codeTextStyle(fontSize: 11.5)) + 14,
    );
    final contentWidth = _model.maxColumns * _charWidth(codeTextStyle()) + 40;

    return LayoutBuilder(
      builder: (context, constraints) {
        final codeViewport = constraints.maxWidth - metrics.width;
        final scrollsHorizontally = contentWidth > codeViewport;
        _scrollsHorizontally = scrollsHorizontally;
        return Column(
          children: [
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
                contentWidth: contentWidth,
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
    final positions = <int, int>{
      for (final (i, item) in items.indexed)
        if (item is RowItem) item.row: i,
    };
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

  Widget _item(DiffItem item, GutterMetrics metrics, Set<int> rangeRows) {
    switch (item) {
      case CollapsedItem(:final start, :final count):
        return DiffCollapsedRow(
          count: count,
          onExpand: () => setState(() => _expandedRuns.add(start)),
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
        final r = widget.diff.rows[row];
        if (r.kind == DiffRowKind.gap) {
          return DiffGapRow(hiddenLines: r.hiddenLines);
        }
        return RowSlot(
          index: row,
          registry: _rowContexts,
          child: _codeRow(row, r, metrics, rangeRows),
        );
    }
  }

  Widget _codeRow(
    int index,
    DiffRow row,
    GutterMetrics metrics,
    Set<int> rangeRows,
  ) {
    final colors = ReviewColors.of(context);
    final commentingEnabled = widget.onAddDraft != null;
    final canComment = commentingEnabled && _model.commentable[index];
    final span = buildCodeSpan(
      text: row.text,
      tokens: _model.tokensFor(
        row,
        widget.baseHighlights,
        widget.headHighlights,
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
