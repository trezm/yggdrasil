import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../session/error_text.dart';
import '../../session/review_export.dart';
import '../../session/review_session.dart';

/// Lists the analysis warnings.
Future<void> showWarningsDialog(BuildContext context, List<String> warnings) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '${warnings.length} warning${warnings.length == 1 ? '' : 's'}',
        ),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: SelectableText(
              warnings.map((w) => '• $w').join('\n'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );

/// Shows GitHub's error. Returns true when the user asks to sign in again.
Future<bool?> showSubmitFailedDialog(
  BuildContext context,
  ErrorText error, {
  bool partial = false,
}) => showDialog<bool>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        partial
            ? 'Comments published, decision unconfirmed'
            : 'The review was not submitted',
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(error.message),
            if (error.details.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final d in error.details)
                SelectableText(
                  '• $d',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Text(
              partial
                  ? 'Your summary is saved. Published comments have been removed from drafts.'
                  : error.remedy == ErrorRemedy.signIn
                  ? 'Your drafts are kept. Sign in again, then submit when ready.'
                  : 'Your comments and summary are kept. Check the details above and try again.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        if (error.remedy == ErrorRemedy.signIn)
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign in'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    );
  },
);

/// Lists drafts that are no longer on the diff, to copy or delete them.
Future<void> showOrphanedDraftsDialog(
  BuildContext context,
  ReviewSession session,
) => showDialog<void>(
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final theme = Theme.of(context);
      final orphaned = session.orphanedDrafts;
      return AlertDialog(
        title: const Text('Comments no longer on the diff'),
        content: SizedBox(
          width: 620,
          child: orphaned.isEmpty
              ? const Text('None left.')
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        session.hasBackend
                            ? 'The code changed since these were written. '
                                  'They will be left out of the submission.'
                            : 'The code changed since these were written. '
                                  'They are not exported.',
                        style: theme.textTheme.bodySmall,
                      ),
                      for (final d in orphaned)
                        Card(
                          margin: const EdgeInsets.only(top: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        location(d.anchor),
                                        style: theme.textTheme.labelMedium,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Copy comment',
                                      icon: const Icon(Icons.copy, size: 16),
                                      onPressed: () => Clipboard.setData(
                                        ClipboardData(text: d.body),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete comment',
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 16,
                                      ),
                                      onPressed: () =>
                                          session.deleteDraft(d.id),
                                    ),
                                  ],
                                ),
                                SelectableText(d.body),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  ),
);
