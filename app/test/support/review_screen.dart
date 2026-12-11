import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/sample/sample_analysis.dart';
import 'package:yggdrasil/src/widgets/diff/block_diff_view.dart';
import 'package:yggdrasil/src/widgets/diff/block_header.dart';
import 'package:yggdrasil/src/widgets/forest/forest_controller.dart';
import 'package:yggdrasil/src/widgets/forest/forest_view.dart';
import 'package:yggdrasil/src/widgets/review/submit_review_dialog.dart';

/// A test-only review screen composing the widgets the way the app will:
/// forest on the left, header and diff on the right, state kept locally.
class SampleReviewScreen extends StatefulWidget {
  const SampleReviewScreen({
    super.key,
    required this.sample,
    required this.selected,
    this.viewed = const {},
    this.filter = '',
    this.now,
  });

  final SampleReview sample;
  final String selected;
  final Set<String> viewed;
  final String filter;
  final DateTime? now;

  @override
  State<SampleReviewScreen> createState() => SampleReviewScreenState();
}

class SampleReviewScreenState extends State<SampleReviewScreen> {
  late final ForestController forest = ForestController(
    forest: widget.sample.analysis.forest,
    graph: widget.sample.graph,
  )..filter = widget.filter;
  late String selected = widget.selected;
  late final Set<String> viewed = {...widget.viewed};
  late final List<DraftComment> drafts = [...widget.sample.drafts];

  @override
  void dispose() {
    forest.dispose();
    super.dispose();
  }

  void select(String id) {
    setState(() => selected = id);
    forest.reveal(id);
  }

  Map<String, int> _countBy(Iterable<String?> ids) {
    final out = <String, int>{};
    for (final id in ids.whereType<String>()) {
      out[id] = (out[id] ?? 0) + 1;
    }
    return out;
  }

  String? _blockOfAnchor(CommentAnchor a) {
    for (final MapEntry(:key, :value) in widget.sample.analysis.diffs.entries) {
      final block = widget.sample.block(key);
      if (block.path != a.path) continue;
      if (value.rows.any(
        (r) =>
            r.kind != DiffRowKind.gap && r.side == a.side && r.line == a.line,
      )) {
        return key;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sample = widget.sample;
    final block = sample.block(selected);
    final theme = Theme.of(context);
    final roots = sample.comments.where(
      (c) => c.inReplyToId == null && c.anchor != null,
    );
    return Scaffold(
      body: Column(
        children: [
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            color: theme.colorScheme.surfaceContainerLow,
            child: Row(
              children: [
                Text(
                  'example/tinyhttp #231',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    sample.analysis.info.title,
                    style: theme.textTheme.bodyMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${drafts.length} pending',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: () => showSubmitReviewDialog(
                    context,
                    pendingCount: drafts.length,
                  ),
                  child: const Text('Finish review'),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 360,
                  child: ColoredBox(
                    color: theme.colorScheme.surfaceContainerLow,
                    child: ForestView(
                      controller: forest,
                      selectedBlockId: selected,
                      viewed: viewed,
                      draftCounts: _countBy(drafts.map((d) => d.blockId)),
                      threadCounts: _countBy(
                        roots.map((c) => _blockOfAnchor(c.anchor!)),
                      ),
                      onSelect: (id) => setState(() => selected = id),
                      onViewedChanged: (id, v) => setState(
                        () => v ? viewed.add(id) : viewed.remove(id),
                      ),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      BlockHeader(
                        block: block,
                        graph: sample.graph,
                        viewed: viewed.contains(selected),
                        onViewedChanged: (v) => setState(
                          () => v
                              ? viewed.add(selected)
                              : viewed.remove(selected),
                        ),
                        onOpenBlock: select,
                        onTapLocation: () {},
                      ),
                      const Divider(),
                      Expanded(
                        child: BlockDiffView(
                          block: block,
                          diff: sample.diff(selected),
                          graph: sample.graph,
                          headHighlights: sample.headHighlights[block.path],
                          baseHighlights: sample.baseHighlights[block.path],
                          drafts: drafts,
                          comments: sample.comments,
                          now: widget.now,
                          onOpenBlock: select,
                          onAddDraft: (anchor, body) => setState(
                            () => drafts.add(
                              DraftComment(
                                id: 'd${drafts.length + 1}',
                                anchor: anchor,
                                body: body,
                                blockId: selected,
                                createdAt: DateTime.utc(2026, 12, 11),
                              ),
                            ),
                          ),
                          onUpdateDraft: (id, body) => setState(() {
                            final i = drafts.indexWhere((d) => d.id == id);
                            drafts[i] = drafts[i].copyWith(body: body);
                          }),
                          onDeleteDraft: (id) => setState(
                            () => drafts.removeWhere((d) => d.id == id),
                          ),
                          onReply: (id, body) async {},
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
