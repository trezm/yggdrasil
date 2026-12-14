import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

/// Shows the "Finish your review" dialog. Resolves to the chosen event and
/// the (trimmed) review body, or null when cancelled.
Future<(ReviewEvent, String)?> showSubmitReviewDialog(
  BuildContext context, {
  required int pendingCount,
  bool canApprove = true,
  bool entire = false,
  String? account,
  String? restriction,
  String? requestChangesRestriction,
  String initialBody = '',
}) => showDialog<(ReviewEvent, String)>(
  context: context,
  builder: (context) => SubmitReviewDialog(
    pendingCount: pendingCount,
    canApprove: canApprove,
    entire: entire,
    account: account,
    restriction: restriction,
    requestChangesRestriction: requestChangesRestriction,
    initialBody: initialBody,
  ),
);

/// Why [event] cannot be submitted with [body] and [pendingCount] pending
/// comments, following GitHub's rules; null when it can.
String? submitReviewProblem(ReviewEvent event, String body, int pendingCount) {
  final hasBody = body.trim().isNotEmpty;
  return switch (event) {
    ReviewEvent.requestChanges when !hasBody =>
      'Requesting changes needs a summary comment.',
    ReviewEvent.comment when !hasBody && pendingCount == 0 =>
      'Write a summary or add at least one comment.',
    _ => null,
  };
}

/// The review submission form. A pure form: it returns the choice via
/// [Navigator.pop] and leaves submitting and error handling to the caller.
class SubmitReviewDialog extends StatefulWidget {
  const SubmitReviewDialog({
    super.key,
    required this.pendingCount,
    this.canApprove = true,
    this.entire = false,
    this.account,
    this.restriction,
    this.requestChangesRestriction,
    this.initialBody = '',
  });

  /// Number of pending comments that will be submitted with the review.
  final int pendingCount;

  /// False e.g. for the author's own pull request.
  final bool canApprove;
  final bool entire;
  final String? account;
  final String? restriction;
  final String? requestChangesRestriction;
  final String initialBody;

  @override
  State<SubmitReviewDialog> createState() => _SubmitReviewDialogState();
}

class _SubmitReviewDialogState extends State<SubmitReviewDialog> {
  late final TextEditingController _body = TextEditingController(
    text: widget.initialBody,
  );
  ReviewEvent _event = ReviewEvent.comment;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _submit() {
    if (submitReviewProblem(_event, _body.text, widget.pendingCount) != null) {
      return;
    }
    Navigator.of(context).pop((_event, _body.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = widget.pendingCount;
    final summary = n == 0
        ? 'No pending comments'
        : '$n pending comment${n == 1 ? '' : 's'} will be submitted';
    return AlertDialog(
      scrollable: true,
      title: Text(widget.entire ? 'Review on Entire' : 'Finish your review'),
      content: SizedBox(
        width: 480,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _submit,
            const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                _submit,
          },
          child: ListenableBuilder(
            listenable: _body,
            builder: (context, _) {
              final problem = submitReviewProblem(_event, _body.text, n);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.entire) ...[
                    Text(
                      'Entire CLI · ${widget.account ?? "active account"}',
                      style: theme.textTheme.labelLarge,
                    ),
                    if (n > 0)
                      const Text(
                        'Entire publishes inline comments before recording a decision.',
                      ),
                    const SizedBox(height: 8),
                  ],
                  Text(summary, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _body,
                    autofocus: true,
                    style: theme.textTheme.bodyMedium,
                    minLines: 4,
                    maxLines: 10,
                    decoration: const InputDecoration(
                      hintText:
                          'Leave a summary comment (optional for approvals)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  RadioGroup<ReviewEvent>(
                    groupValue: _event,
                    onChanged: (e) => setState(() => _event = e ?? _event),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _option(
                          ReviewEvent.comment,
                          'Comment',
                          'Submit general feedback without explicit approval.',
                        ),
                        _option(
                          ReviewEvent.approve,
                          'Approve',
                          widget.canApprove
                              ? 'Give your approval to merge these changes.'
                              : widget.entire
                              ? 'Unavailable · ${widget.restriction}'
                              : 'You cannot approve this pull request.',
                          enabled: widget.canApprove,
                        ),
                        _option(
                          ReviewEvent.requestChanges,
                          'Request changes',
                          widget.requestChangesRestriction == null
                              ? 'Submit feedback that must be addressed before merging.'
                              : 'Unavailable · ${widget.requestChangesRestriction}',
                          enabled: widget.requestChangesRestriction == null,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 20,
                    child: problem == null
                        ? null
                        : Text(
                            problem,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ListenableBuilder(
          listenable: _body,
          builder: (context, _) => FilledButton(
            onPressed: submitReviewProblem(_event, _body.text, n) == null
                ? _submit
                : null,
            child: const Text('Submit review'),
          ),
        ),
      ],
    );
  }

  Widget _option(
    ReviewEvent event,
    String title,
    String subtitle, {
    bool enabled = true,
  }) => RadioListTile<ReviewEvent>(
    value: event,
    enabled: enabled,
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(subtitle),
  );
}
