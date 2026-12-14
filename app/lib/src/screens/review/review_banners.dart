import 'package:material_ui/material_ui.dart';

import '../../session/error_text.dart';
import '../../session/review_session.dart';

/// Strips under the top bar: a failed reload (the previous analysis is
/// still shown) and drafts that are no longer on the diff.
class ReviewBanners extends StatelessWidget {
  const ReviewBanners({
    super.key,
    required this.session,
    required this.onRetry,
    required this.onSignIn,
    required this.onShowOrphaned,
  });

  final ReviewSession session;
  final VoidCallback onRetry;
  final VoidCallback onSignIn;
  final VoidCallback onShowOrphaned;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final error = session.analysis == null ? null : session.loadError;
    final orphaned = session.orphanedDrafts.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          _Banner(
            icon: Icons.error_outline,
            background: scheme.errorContainer,
            foreground: scheme.onErrorContainer,
            text:
                'Reload failed: ${error.message} Showing the previous '
                'version.',
            action: error.remedy == ErrorRemedy.signIn
                ? TextButton(onPressed: onSignIn, child: const Text('Sign in'))
                : TextButton(onPressed: onRetry, child: const Text('Retry')),
          )
        else if (session.commentsError?.remedy == ErrorRemedy.signIn)
          _Banner(
            icon: Icons.lock_outline,
            background: scheme.errorContainer,
            foreground: scheme.onErrorContainer,
            text: 'Sign in again to load the review comments.',
            action: TextButton(
              onPressed: onSignIn,
              child: const Text('Sign in'),
            ),
          ),
        if (orphaned > 0)
          _Banner(
            icon: Icons.comments_disabled_outlined,
            background: scheme.tertiaryContainer,
            foreground: scheme.onTertiaryContainer,
            text: orphaned == 1
                ? '1 pending comment is no longer on the diff and will not '
                      'be ${session.hasBackend ? 'submitted' : 'exported'}.'
                : '$orphaned pending comments are no longer on the diff and '
                      'will not be '
                      '${session.hasBackend ? 'submitted' : 'exported'}.',
            action: TextButton(
              onPressed: onShowOrphaned,
              child: const Text('Review them'),
            ),
          ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.background,
    required this.foreground,
    required this.text,
    required this.action,
  });

  final IconData icon;
  final Color background;
  final Color foreground;
  final String text;
  final Widget action;

  @override
  Widget build(BuildContext context) => Container(
    color: background,
    padding: const EdgeInsets.only(left: 16, right: 8),
    constraints: const BoxConstraints(minHeight: 36),
    child: Row(
      children: [
        Icon(icon, size: 16, color: foreground),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: foreground),
          ),
        ),
        action,
      ],
    ),
  );
}
