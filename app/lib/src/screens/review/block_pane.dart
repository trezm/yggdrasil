import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../session/review_session.dart';
import '../../widgets/diff/block_diff_view.dart';
import '../../widgets/diff/block_header.dart';

/// The right pane: the selected block's header and diff, wired to the
/// session.
class BlockPane extends StatefulWidget {
  const BlockPane({
    super.key,
    required this.session,
    required this.blockId,
    this.revealThread,
    required this.onOpenBlock,
    required this.onTapLocation,
    required this.onTapLink,
  });

  final ReviewSession session;
  final String blockId;
  final ({int id, int request})? revealThread;
  final ValueChanged<String> onOpenBlock;
  final ValueChanged<String> onTapLocation;
  final ValueChanged<String> onTapLink;

  @override
  State<BlockPane> createState() => _BlockPaneState();
}

class _BlockPaneState extends State<BlockPane> {
  bool _sideBySide = false;
  int _reset = 0;
  BlockDiff? _expanded;

  @override
  void didUpdateWidget(BlockPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.blockId != oldWidget.blockId) _expanded = null;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final blockId = widget.blockId;
    final analysis = session.analysis!;
    final block = analysis.graph.blocks[blockId];
    final diff = analysis.diffs[blockId];
    if (block == null || diff == null) return const SizedBox.shrink();
    final line = block.headSpan?.start ?? block.baseSpan?.start;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlockHeader(
          block: block,
          graph: analysis.graph,
          viewed: session.isViewed(blockId),
          onViewedChanged: (v) => session.setViewed(blockId, v),
          onOpenBlock: widget.onOpenBlock,
          sideBySide: _sideBySide,
          onLayoutChanged: diff.rows.isEmpty
              ? null
              : (value) => setState(() => _sideBySide = value),
          onReset: _expanded != diff
              ? null
              : () => setState(() {
                  _expanded = null;
                  _reset++;
                }),
          onTapLocation: () => widget.onTapLocation(
            line == null ? block.path : '${block.path}:$line',
          ),
        ),
        const Divider(),
        Expanded(
          child: BlockDiffView(
            block: block,
            diff: diff,
            file: session.fileOf(block),
            headText: analysis.texts[block.path]?.head,
            sideBySide: _sideBySide,
            baseLabel: analysis.info.baseLabel,
            headLabel: analysis.info.headLabel,
            resetContext: _reset,
            onExpanded: () {
              if (_expanded != diff) setState(() => _expanded = diff);
            },
            graph: analysis.graph,
            headHighlights: session.highlightsFor(block, DiffSide.head),
            baseHighlights: session.highlightsFor(block, DiffSide.base),
            drafts: session.drafts,
            comments: session.comments,
            headOnly: session.isEntire,
            revealThread: widget.revealThread,
            allowCommentsOutsideHunks: session.allowCommentsOutsideHunks,
            onOpenBlock: widget.onOpenBlock,
            onAddDraft: (anchor, body) =>
                session.addDraft(anchor, body, blockId: blockId),
            onUpdateDraft: session.updateDraft,
            onDeleteDraft: session.deleteDraft,
            onReply: session.hasBackend ? session.reply : null,
            onTapLink: widget.onTapLink,
          ),
        ),
      ],
    );
  }
}
