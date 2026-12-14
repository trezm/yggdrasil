import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../auth/auth_controller.dart';
import '../../auth/sign_in_dialog.dart';
import '../../session/review_session.dart';
import '../../session/review_spec.dart';
import 'review_view.dart';
import 'status_views.dart';

/// Opens [spec]: waits for the sign-in a pull request needs, then creates
/// the session (and disposes it when the screen goes away).
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.spec});

  final ReviewSpec spec;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  AuthController? _auth;
  ReviewSession? _session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_auth != null) return;
    _auth = AppScope.of(context).auth..addListener(_onAuth);
    _onAuth();
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuth);
    _session?.dispose();
    super.dispose();
  }

  bool get _needsSignIn => widget.spec is PullRequestSpec;

  void _onAuth() {
    final auth = _auth!;
    if (_needsSignIn && !auth.isSignedIn) {
      _session?.dispose();
      setState(() => _session = null);
      return;
    }
    if (_session case final session?) {
      if (_needsSignIn) session.updateToken(auth.token!);
      return;
    }
    final session = AppScope.of(
      context,
    ).createSession(widget.spec, _needsSignIn ? auth.token : null);
    setState(() => _session = session..start());
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) return ReviewView(session: session);
    final services = AppScope.of(context);
    final resolving = _auth?.status == AuthStatus.resolving;
    return Scaffold(
      appBar: AppBar(title: Text(widget.spec.label), toolbarHeight: 48),
      body: resolving
          ? const LoadingView(label: 'Checking your GitHub sign-in…')
          : MessageView(
              icon: Icons.lock_outline,
              title: 'Sign in to open this pull request',
              message:
                  '${widget.spec.label} is read through the GitHub API, '
                  'which needs you to be signed in.',
              actions: [
                FilledButton(
                  onPressed: () => showSignInDialog(
                    context,
                    auth: services.auth,
                    openUrl: services.openUrl,
                  ),
                  child: const Text('Sign in'),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Back'),
                ),
              ],
            ),
    );
  }
}
