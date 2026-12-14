import 'package:material_ui/material_ui.dart';

import '../../session/review_session.dart';
import '../../theme/code_font.dart';
import '../../widgets/common/theme_toggle_button.dart';

/// The review's top bar: back, what is reviewed, links and actions.
class ReviewTopBar extends StatelessWidget {
  const ReviewTopBar({
    super.key,
    required this.session,
    required this.themeMode,
    required this.onOpenUrl,
    required this.onShowWarnings,
    required this.onShowThreads,
    required this.onFinish,
  });

  final ReviewSession session;
  final ValueNotifier<ThemeMode> themeMode;
  final ValueChanged<String> onOpenUrl;
  final VoidCallback onShowWarnings;
  final VoidCallback onShowThreads;

  /// "Finish review" (pull requests) or "Export" (local reviews).
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = session.analysis?.info;
    final warnings = session.warnings.length;
    final drafts = session.drafts.length;
    final count = session.comments.where((c) => c.inReplyToId == null).length;
    final orphaned = session.orphanedDrafts.length;
    // Pull requests accept comments on changed lines only; local reviews on
    // any line still in the diff.
    final orphanedLabel = session.hasBackend
        ? 'not on a changed line'
        : 'no longer in the diff';
    final range = info == null ? '' : '${info.baseLabel} ← ${info.headLabel}';
    final loading = session.phase == LoadPhase.loading;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Container(
      height: 52,
      padding: const EdgeInsets.only(left: 4, right: 12),
      color: scheme.surfaceContainerLow,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 4),
          Flexible(
            fit: FlexFit.loose,
            child: Text(
              session.spec.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info?.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                // A local range is titled with its range; do not repeat it.
                if (info != null &&
                    (info.baseLabel.isNotEmpty || info.headLabel.isNotEmpty) &&
                    range != info.title.trim())
                  Text(
                    range,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: codeTextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          if (session.isEntire && info != null)
            IconButton(
              tooltip: 'Entire comments and agent findings',
              icon: session.commentsLoading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Badge(
                      isLabelVisible: count > 0,
                      label: Text('$count'),
                      child: const Icon(Icons.forum_outlined),
                    ),
              onPressed: onShowThreads,
            ),
          if (info?.url case final url?)
            IconButton(
              tooltip: session.isEntire ? 'Open on Entire' : 'Open on GitHub',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => onOpenUrl(url),
            ),
          if (warnings > 0)
            IconButton(
              tooltip: '$warnings warning${warnings == 1 ? '' : 's'}',
              icon: Badge(
                label: Text('$warnings'),
                backgroundColor: scheme.tertiary,
                textColor: scheme.onTertiary,
                child: const Icon(Icons.warning_amber_rounded),
              ),
              onPressed: onShowWarnings,
            ),
          IconButton(
            tooltip: 'Reload (r)',
            icon: const Icon(Icons.refresh),
            onPressed: loading ? null : session.reload,
          ),
          ThemeToggleButton(mode: themeMode),
          const SizedBox(width: 8),
          Text(
            '$drafts draft${drafts == 1 ? '' : 's'}'
            '${orphaned == 0 ? '' : ' · $orphaned $orphanedLabel'}',
            style: muted,
          ),
          const SizedBox(width: 12),
          FilledButton(
            onPressed:
                session.analysis == null ||
                    session.submitState is SubmitInProgress
                ? null
                : onFinish,
            child: Text(session.hasBackend ? 'Finish review' : 'Export'),
          ),
        ],
      ),
    );
  }
}
