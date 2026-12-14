import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../theme/review_colors.dart';
import '../common/user_avatar.dart';
import '../markdown/comment_markdown.dart';
import 'comment_composer.dart';
import 'diff_layout.dart';

/// The state of the reply box of one thread. Owned by the diff view so it
/// survives rows scrolling out of the virtualised list.
class ReplyState extends ChangeNotifier {
  final TextEditingController text = TextEditingController();
  bool _open = false;
  bool _sending = false;
  String? _error;
  bool _disposed = false;

  bool get open => _open;
  bool get sending => _sending;
  String? get error => _error;

  void update({
    bool? open,
    bool? sending,
    String? error,
    bool clearError = false,
  }) {
    if (_disposed) return;
    _open = open ?? _open;
    _sending = sending ?? _sending;
    _error = clearError ? null : (error ?? _error);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    text.dispose();
    super.dispose();
  }
}

/// The frame shared by threads, drafts and the composer.
class CommentFrame extends StatelessWidget {
  const CommentFrame({
    super.key,
    required this.color,
    required this.borderColor,
    required this.child,
  });

  final Color color;
  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 780),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(padding: const EdgeInsets.all(10), child: child),
      ),
    ),
  );
}

/// A pending comment: "Pending" label, body, Edit and Delete. While
/// [editing], an inline editor replaces the body.
class DraftCard extends StatelessWidget {
  const DraftCard({
    super.key,
    required this.draft,
    required this.editing,
    required this.editController,
    required this.onEdit,
    required this.onCancelEdit,
    required this.onSave,
    required this.onDelete,
    this.onTapLink,
  });

  final DraftComment draft;
  final bool editing;
  final TextEditingController editController;
  final VoidCallback? onEdit;
  final VoidCallback onCancelEdit;
  final ValueChanged<String> onSave;
  final VoidCallback? onDelete;
  final ValueChanged<String>? onTapLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final range = rangeLabel(draft.anchor);
    return CommentFrame(
      color: colors.draftSurface,
      borderColor: colors.draftBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.draftBorder),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Pending',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.modifiedAccent,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Your comment',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (range != null) ...[
                const SizedBox(width: 8),
                Text(
                  range,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.dimmedText,
                  ),
                ),
              ],
              const Spacer(),
              if (!editing) ...[
                IconButton(
                  tooltip: 'Edit comment',
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  onPressed: onEdit,
                ),
                IconButton(
                  tooltip: 'Delete comment',
                  icon: const Icon(Icons.delete_outline, size: 16),
                  onPressed: onDelete,
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (editing)
            CommentComposer(
              controller: editController,
              submitLabel: 'Update comment',
              onSubmit: onSave,
              onCancel: onCancelEdit,
            )
          else
            CommentMarkdown(draft.body, onTapLink: onTapLink),
        ],
      ),
    );
  }
}

/// An existing review thread: the root comment, its replies and a reply box.
class ThreadCard extends StatelessWidget {
  const ThreadCard({
    super.key,
    required this.thread,
    required this.reply,
    required this.now,
    this.onSubmitReply,
    this.onTapLink,
  });

  final ReviewThread thread;
  final ReplyState reply;
  final DateTime now;

  /// Null when replying is not possible; the reply box is hidden then.
  final ValueChanged<String>? onSubmitReply;
  final ValueChanged<String>? onTapLink;

  @override
  Widget build(BuildContext context) {
    final colors = ReviewColors.of(context);
    final comments = thread.comments;
    return CommentFrame(
      color: colors.commentSurface,
      borderColor: colors.commentBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < comments.length; i++) ...[
            if (i > 0) const Divider(height: 17),
            _CommentEntry(
              comment: comments[i],
              now: now,
              range: i == 0 && comments[i].anchor != null
                  ? rangeLabel(comments[i].anchor!)
                  : null,
              onTapLink: onTapLink,
            ),
          ],
          if (onSubmitReply != null) ...[
            const SizedBox(height: 10),
            ListenableBuilder(
              listenable: reply,
              builder: (context, _) =>
                  _ReplyBox(reply: reply, onSubmit: onSubmitReply!),
            ),
          ],
        ],
      ),
    );
  }
}

class _CommentEntry extends StatelessWidget {
  const _CommentEntry({
    required this.comment,
    required this.now,
    required this.range,
    required this.onTapLink,
  });

  final ReviewComment comment;
  final DateTime now;
  final String? range;
  final ValueChanged<String>? onTapLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ReviewColors.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.dimmedText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            UserAvatar(user: comment.author, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                comment.author.login,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: comment.createdAt.toLocal().toString(),
              child: Text(
                formatRelativeTime(comment.createdAt, now),
                style: small,
              ),
            ),
            if (range != null) ...[
              const SizedBox(width: 8),
              Text('·  $range', style: small),
            ],
          ],
        ),
        if (comment.status != null || comment.agentName != null)
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 4),
            child: Text(
              [
                if (comment.agentName != null) 'Agent finding',
                if (comment.severity case final level?) '$level severity',
                ?comment.status,
              ].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(left: 28, top: 4),
          child: CommentMarkdown(comment.body, onTapLink: onTapLink),
        ),
      ],
    );
  }
}

class _ReplyBox extends StatelessWidget {
  const _ReplyBox({required this.reply, required this.onSubmit});

  final ReplyState reply;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!reply.open) {
      return Semantics(
        button: true,
        label: 'Reply',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => reply.update(open: true),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'Reply…',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }
    return CommentComposer(
      controller: reply.text,
      submitLabel: 'Reply',
      hintText: 'Write a reply',
      busy: reply.sending,
      error: reply.error,
      onSubmit: onSubmit,
      onCancel: () => reply.update(open: false, clearError: true),
    );
  }
}
