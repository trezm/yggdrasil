import 'package:material_ui/material_ui.dart';

import '../../session/review_spec.dart';
import '../../session/session_store.dart';
import '../../widgets/common/section_card.dart';
import '../../widgets/common/user_avatar.dart';

/// "Recent": reviews opened before, most recent first.
class RecentCard extends StatelessWidget {
  const RecentCard({
    super.key,
    required this.recent,
    required this.onOpen,
    required this.onRemove,
    this.now,
  });

  final List<RecentReview> recent;
  final ValueChanged<ReviewSpec> onOpen;
  final ValueChanged<ReviewSpec> onRemove;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      title: 'Recent',
      icon: Icons.history,
      child: recent.isEmpty
          ? Text(
              'Reviews you open appear here.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : Column(
              children: [
                for (final r in recent)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 4),
                    leading: Icon(switch (r.spec) {
                      PullRequestSpec() => Icons.merge_type,
                      EntireSpec() => Icons.account_tree_outlined,
                      _ => Icons.folder_outlined,
                    }, size: 18),
                    title: Text(
                      r.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${_where(r.spec)} · '
                      '${formatRelativeTime(r.openedAt, now ?? DateTime.now())}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove from recent',
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () => onRemove(r.spec),
                    ),
                    onTap: () => onOpen(r.spec),
                  ),
              ],
            ),
    );
  }

  static String _where(ReviewSpec spec) => switch (spec) {
    PullRequestSpec(:final clonePath) =>
      clonePath == null ? spec.label : '${spec.label} (local clone)',
    LocalRangeSpec(:final base, :final head) => '${spec.label} · $base..$head',
    EntireSpec(:final change) =>
      '${spec.label} · ${change.project} · Trail #${change.trail}',
    SampleSpec() => spec.label,
  };
}
