import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../session/review_session.dart';
import '../../widgets/diff/block_diff_view.dart';
import '../../widgets/diff/block_header.dart';

/// The right pane: the selected block's header and diff, wired to the
/// session.
class BlockPane extends StatelessWidget {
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
  Widget build(BuildContext context) {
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
          onOpenBlock: onOpenBlock,
          onTapLocation: () =>
              onTapLocation(line == null ? block.path : '${block.path}:$line'),
        ),
        const Divider(),
        Expanded(
          child: BlockDiffView(
            block: block,
            diff: diff,
            graph: analysis.graph,
            headHighlights: session.highlightsFor(block, DiffSide.head),
            baseHighlights: session.highlightsFor(block, DiffSide.base),
            drafts: session.drafts,
            comments: session.comments,
            headOnly: session.isEntire,
            revealThread: revealThread,
            allowCommentsOutsideHunks: session.allowCommentsOutsideHunks,
            onOpenBlock: onOpenBlock,
            onAddDraft: (anchor, body) =>
                session.addDraft(anchor, body, blockId: blockId),
            onUpdateDraft: session.updateDraft,
            onDeleteDraft: session.deleteDraft,
            onReply: session.hasBackend ? session.reply : null,
            onTapLink: onTapLink,
          ),
        ),
      ],
    );
  }
}
