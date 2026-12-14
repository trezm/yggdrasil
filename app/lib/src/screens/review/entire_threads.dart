import 'package:material_ui/material_ui.dart';

import '../../session/review_session.dart';
import '../../widgets/diff/comment_cards.dart';
import '../../widgets/diff/diff_layout.dart';

/// Includes file and change findings, outdated anchors, and comments outside
/// the displayed functions. Only jump when the line belongs to a current block.
class EntireThreads extends StatefulWidget {
  const EntireThreads({
    super.key,
    required this.session,
    required this.onTapLink,
  });
  final ReviewSession session;
  final ValueChanged<String> onTapLink;

  @override
  State<EntireThreads> createState() => _EntireThreadsState();
}

class _EntireThreadsState extends State<EntireThreads> {
  final _replies = <int, ReplyState>{};
  bool _agentsOnly = false;

  @override
  void dispose() {
    for (final r in _replies.values) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _reply(int id, String body) async {
    final state = _replies[id]!;
    state.update(sending: true, clearError: true);
    try {
      await widget.session.reply(id, body);
      if (!mounted) return;
      state.text.clear();
      state.update(sending: false, open: false);
    } on Object catch (e) {
      state.update(sending: false, error: 'Could not reply. $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final session = widget.session;
        final threads = groupThreads(session.comments);
        final agents = threads.where((t) => t.root.agentName != null).toList();
        final visible = _agentsOnly ? agents : threads;
        return AlertDialog(
          title: const Text('Entire review threads'),
          content: SizedBox(
            width: 700,
            height: 500,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text('All (${threads.length})'),
                      selected: !_agentsOnly,
                      onSelected: (_) => setState(() => _agentsOnly = false),
                    ),
                    ChoiceChip(
                      label: Text('Agent findings (${agents.length})'),
                      selected: _agentsOnly,
                      onSelected: (_) => setState(() => _agentsOnly = true),
                    ),
                  ],
                ),
                if (session.commentsLoading)
                  const LinearProgressIndicator(minHeight: 2),
                if (session.commentsError case final error?)
                  Text(error.message),
                if (visible.isEmpty && !session.commentsLoading)
                  Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Text(
                      _agentsOnly
                          ? 'No agent findings.'
                          : 'No review comments yet.',
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, i) {
                      final t = visible[i];
                      final root = t.root;
                      final block = session.blockFor(root);
                      final anchor = root.anchor;
                      final label = root.path.isEmpty
                          ? 'Whole Change'
                          : '${root.path}${anchor == null ? "" : ":${anchor.line}"}';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelMedium,
                                  ),
                                ),
                                if (block != null)
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, root),
                                    child: const Text('Show in tree'),
                                  ),
                              ],
                            ),
                            ThreadCard(
                              key: ValueKey(root.id),
                              thread: t,
                              reply: _replies.putIfAbsent(
                                root.id,
                                ReplyState.new,
                              ),
                              now: DateTime.now(),
                              onTapLink: widget.onTapLink,
                              onSubmitReply: root.canReply
                                  ? (body) => _reply(root.id, body)
                                  : null,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}
