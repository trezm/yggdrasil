import 'package:material_ui/material_ui.dart';

import 'auth_controller.dart';
import 'device_flow_dialog.dart';

/// Shows the sign-in options. Returns when the dialog closes; check
/// [AuthController.isSignedIn] for the outcome.
Future<void> showSignInDialog(
  BuildContext context, {
  required AuthController auth,
  required Future<bool> Function(Uri url) openUrl,
}) async {
  final useDeviceFlow = await showDialog<bool>(
    context: context,
    builder: (_) => SignInDialog(auth: auth),
  );
  if (useDeviceFlow == true && context.mounted) {
    await showDeviceFlowDialog(context, auth: auth, openUrl: openUrl);
  }
}

/// GitHub CLI, browser (device flow) or a personal access token. Pops with
/// `true` when the user chose the browser sign-in.
class SignInDialog extends StatefulWidget {
  const SignInDialog({super.key, required this.auth});

  final AuthController auth;

  @override
  State<SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends State<SignInDialog> {
  final _token = TextEditingController();
  bool _closed = false;

  AuthController get _auth => widget.auth;

  @override
  void initState() {
    super.initState();
    _auth.addListener(_onAuth);
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuth);
    _token.dispose();
    super.dispose();
  }

  void _onAuth() {
    if (_closed || !mounted) return;
    if (_auth.isSignedIn && !_auth.busy && _auth.error == null) {
      _closed = true;
      Navigator.of(context).pop(false);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _auth.busy;
    return AlertDialog(
      scrollable: true,
      title: const Text('Sign in to GitHub'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Option(
              title: 'GitHub CLI',
              subtitle: 'Use the active github.com account from gh.',
              action: OutlinedButton(
                onPressed: busy ? null : _auth.signInWithGitHubCli,
                child: const Text('Use gh login'),
              ),
            ),
            const Divider(height: 24),
            _Option(
              title: 'Browser',
              subtitle: _auth.deviceFlowAvailable
                  ? 'Enter a one-time code on github.com. Organizations may require approval for private repositories.'
                  : 'Not available in this build: it was compiled without '
                        'an OAuth client id (YGG_GITHUB_CLIENT_ID).',
              action: OutlinedButton(
                onPressed: busy || !_auth.deviceFlowAvailable
                    ? null
                    : () => Navigator.of(context).pop(true),
                child: const Text('Sign in with browser'),
              ),
            ),
            const Divider(height: 24),
            Text('Personal access token', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'A classic token with the `repo` scope, or a fine-grained token '
              'with read access to contents and write access to pull '
              'requests.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _token,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(hintText: 'ghp_…'),
                    onSubmitted: busy ? null : _auth.signInWithToken,
                  ),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: _token,
                  builder: (context, _) => FilledButton(
                    onPressed: busy || _token.text.trim().isEmpty
                        ? null
                        : () => _auth.signInWithToken(_token.text),
                    child: const Text('Sign in'),
                  ),
                ),
              ],
            ),
            if (busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_auth.error case final error?) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.title,
    required this.subtitle,
    required this.action,
  });

  final String title;
  final String subtitle;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(subtitle, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(width: 12),
        action,
      ],
    );
  }
}
