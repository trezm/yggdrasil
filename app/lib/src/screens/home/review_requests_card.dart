import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../../app/app_services.dart';
import '../../auth/auth_controller.dart';
import '../../session/error_text.dart';
import '../../session/review_spec.dart';
import '../../widgets/common/section_card.dart';
import '../../widgets/common/user_avatar.dart';

/// "Review requests": open pull requests that wait for the user's review.
class ReviewRequestsCard extends StatefulWidget {
  const ReviewRequestsCard({super.key, required this.onOpen, this.now});

  final ValueChanged<ReviewSpec> onOpen;

  /// The time relative timestamps are computed against; defaults to now.
  final DateTime? now;

  @override
  State<ReviewRequestsCard> createState() => _ReviewRequestsCardState();
}

class _ReviewRequestsCardState extends State<ReviewRequestsCard> {
  AuthController? _auth;
  String? _loadedFor;
  List<ReviewRequest>? _requests;
  String? _error;
  bool _loading = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = AppScope.of(context).auth;
    if (!identical(auth, _auth)) {
      _auth?.removeListener(_onAuth);
      _auth = auth..addListener(_onAuth);
      _onAuth();
    }
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuth);
    super.dispose();
  }

  void _onAuth() {
    final token = _auth!.token;
    if (token == _loadedFor) {
      setState(() {});
      return;
    }
    _loadedFor = token;
    if (token == null) {
      setState(() {
        _generation++;
        _requests = null;
        _error = null;
        _loading = false;
      });
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final token = _auth?.token;
    if (token == null) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final requests = await AppScope.of(context).github.reviewRequests(token);
      if (!mounted || generation != _generation) return;
      setState(() => _requests = requests);
    } on Object catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = describeError(e, secret: token).message);
    }
    if (mounted && generation == _generation) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final signedIn = _auth?.isSignedIn ?? false;
    final requests = _requests;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SectionCard(
      title: 'Review requests',
      icon: Icons.rate_review_outlined,
      trailing: signedIn
          ? IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            )
          : null,
      child: !signedIn
          ? Text(
              'Sign in to see pull requests that wait for you.',
              style: muted,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_loading) const LinearProgressIndicator(minHeight: 2),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Could not load review requests. $error',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  )
                else if (requests != null && requests.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Nothing is waiting for your review.',
                      style: muted,
                    ),
                  )
                else if (requests != null)
                  for (final r in requests)
                    _RequestTile(
                      request: r,
                      now: widget.now ?? DateTime.now(),
                      onTap: () =>
                          widget.onOpen(PullRequestSpec(r.pullRequest)),
                    ),
              ],
            ),
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({
    required this.request,
    required this.now,
    required this.onTap,
  });

  final ReviewRequest request;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ref = request.pullRequest;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: UserAvatar(user: ReviewUser(login: request.author ?? '?')),
      title: Text(request.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${ref.slug} #${ref.number}'
        '${request.author == null ? '' : ' · ${request.author}'}'
        ' · updated ${formatRelativeTime(request.updatedAt, now)}'
        '${request.isDraft ? ' · draft' : ''}',
        style: theme.textTheme.bodySmall,
      ),
      onTap: onTap,
    );
  }
}
