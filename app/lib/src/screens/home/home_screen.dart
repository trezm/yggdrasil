import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../auth/auth_controller.dart';
import '../../session/review_spec.dart';
import '../../session/session_store.dart';
import '../../widgets/common/section_card.dart';
import '../../widgets/common/theme_toggle_button.dart';
import '../review/review_screen.dart';
import 'account_section.dart';
import 'entire_card.dart';
import 'open_local_card.dart';
import 'open_pull_request_card.dart';
import 'recent_card.dart';
import 'review_requests_card.dart';

/// The start screen: account, open a pull request or a local range, review
/// requests, recent reviews and the sample.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.now});

  /// The time relative timestamps are computed against; defaults to now.
  final DateTime? now;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<RecentReview> _recent = const [];
  bool _loadedRecent = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedRecent) {
      _loadedRecent = true;
      _refreshRecent();
    }
  }

  Future<void> _refreshRecent() async {
    final recent = await AppScope.of(context).store.recentReviews();
    if (mounted) setState(() => _recent = recent);
  }

  Future<void> _open(ReviewSpec spec) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ReviewScreen(spec: spec)));
    await _refreshRecent();
  }

  Future<void> _removeRecent(ReviewSpec spec) async {
    await AppScope.of(context).store.removeRecentReview(spec);
    await _refreshRecent();
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final theme = Theme.of(context);
    final left = [
      OpenPullRequestCard(onOpen: _open),
      OpenLocalCard(onOpen: _open),
      _SampleCard(onOpen: () => _open(const SampleSpec())),
    ];
    final right = [
      ReviewRequestsCard(onOpen: _open, now: widget.now),
      if (services.entire case final entire?)
        EntireCard(access: entire, onOpen: _open),
      RecentCard(
        recent: _recent,
        onOpen: _open,
        onRemove: _removeRecent,
        now: widget.now,
      ),
    ];
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            color: theme.colorScheme.surfaceContainerLow,
            child: Row(
              children: [
                Icon(Icons.account_tree, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Text(
                  'Yggdrasil',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Review changes as call trees',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                ThemeToggleButton(mode: services.themeMode),
                const SizedBox(width: 8),
                const AccountSection(),
              ],
            ),
          ),
          const Divider(),
          _AuthNotices(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      Widget column(List<Widget> cards) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: cards,
                      );
                      if (constraints.maxWidth < 860) {
                        return column([
                          left.first,
                          ...right.take(right.length - 1),
                          ...left.skip(1),
                          right.last,
                        ]);
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: column(left)),
                          const SizedBox(width: 16),
                          Expanded(child: column(right)),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthNotices extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final auth = AppScope.of(context).auth;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: auth,
      builder: (context, _) {
        final notices = [
          ?auth.notice,
          if (auth.keyringUnavailable &&
              auth.isSignedIn &&
              auth.source != TokenSource.githubCli)
            'The system keyring is not available, so your sign-in is kept '
                'only until Yggdrasil closes.',
        ];
        if (notices.isEmpty) return const SizedBox.shrink();
        return Container(
          color: theme.colorScheme.secondaryContainer,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  notices.join(' '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Try it',
    icon: Icons.play_circle_outline,
    trailing: OutlinedButton(
      onPressed: onOpen,
      child: const Text('Open sample'),
    ),
    child: Text(
      'A demo review of a small Rust and TypeScript change. Nothing is sent '
      'anywhere.',
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
